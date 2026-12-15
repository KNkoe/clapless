import Foundation

/// What the editor keeps for one take, in `<take>/edit/session.json`: the notes, the chosen style and
/// agent, the media added, the comments on the timeline and every edit run.
struct EditSession: Codable, Equatable {
    struct Comment: Codable, Equatable, Identifiable {
        var id = UUID()
        var video: String          // "source", or the path of a finished video
        var start: Double          // seconds on that video's clock
        var end: Double?           // nil: one moment
        var text: String
        var created = Date()
        var sentIn: Int?           // the run it was handed to

        var span: String {
            end.map { "\(EditClock.words(start))–\(EditClock.words($0))" } ?? EditClock.words(start)
        }
    }

    struct Run: Codable, Equatable, Identifiable {
        enum State: String, Codable {
            case running, done, failed, stopped

            /// How a run ended. A delivered video counts, even when Stop was pressed after it.
            static func ended(video: String?, stopped: Bool) -> State {
                video != nil ? .done : stopped ? .stopped : .failed
            }
        }
        var id: Int
        var started: Date
        var finished: Date?
        var state: State
        var harness: String
        var model: String
        var style: String
        var revisionOf: String?    // the finished video the comments were on
        var video: String?         // the finished video this run made
        var project: String?
        var summary: String?
        var problem: String?
        var notes: String?         // what the creator wrote for this run
        var parts: [String]?       // the recordings added to the take that this run was given
    }

    var notes = ""
    enum Background: String, Codable, CaseIterable {
        case automatic = "Style default"
        case studio = "Live Studio"
        case camera = "Original camera"
    }

    var background: Background = .automatic
    var styleID: String?
    var harness: String?
    var model: String?
    var media: [String] = []       // file names in edit/media
    var parts: [String] = []       // takes recorded afterwards to extend this video, in order
    var comments: [Comment] = []
    var runs: [Run] = []
    var queued = false             // edit as soon as the take is ready
    var project: String?           // the Reels project folder, once one was made

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        let savedBackground = try c.decodeIfPresent(String.self, forKey: .background)
        background = savedBackground == "MacBook Studio" ? .studio
            : savedBackground.flatMap(Background.init(rawValue:)) ?? .automatic
        styleID = try c.decodeIfPresent(String.self, forKey: .styleID)
        harness = try c.decodeIfPresent(String.self, forKey: .harness)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        media = try c.decodeIfPresent([String].self, forKey: .media) ?? []
        parts = try c.decodeIfPresent([String].self, forKey: .parts) ?? []
        comments = try c.decodeIfPresent([Comment].self, forKey: .comments) ?? []
        runs = try c.decodeIfPresent([Run].self, forKey: .runs) ?? []
        queued = try c.decodeIfPresent(Bool.self, forKey: .queued) ?? false
        project = try c.decodeIfPresent(String.self, forKey: .project)
    }

    /// Finished videos, oldest first.
    var videos: [String] { runs.compactMap { $0.state == .done ? $0.video : nil } }
    var running: Run? { runs.last { $0.state == .running } }
    /// Comments not yet handed to an agent.
    var open: [Comment] { comments.filter { $0.sentIn == nil } }
    /// Recordings added since the last finished video, so not in any video yet.
    var newParts: [String] {
        let used = Set(runs.filter { $0.state == .done }.flatMap { $0.parts ?? [] })
        return parts.filter { !used.contains($0) }
    }

    static func load(_ file: URL) -> EditSession {
        guard let data = try? Data(contentsOf: file) else { return EditSession() }
        return (try? Coding.decoder.decode(EditSession.self, from: data)) ?? EditSession()
    }

    func save(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try TakeRecord.encoder.encode(self).write(to: file, options: .atomic)
    }
}

enum EditClock {
    /// 75.25 -> "1:15.2"
    static func words(_ seconds: Double) -> String {
        let s = max(0, seconds)
        let whole = Int(s)
        let tenth = Int((s - Double(whole)) * 10)
        return "\(whole / 60):\(String(format: "%02d", whole % 60)).\(tenth)"
    }
}

/// What an agent wrote to its run's result.json: the video it delivered, or why it could not.
struct EditResult: Equatable {
    var video: String?             // only when the file is there
    var project: String?
    var summary: String?
    var problem: String?
    var changed: Date              // when the result or its video was last written

    /// How long an agent that has delivered gets to say its last words before it is stopped.
    static let grace: TimeInterval = 20

    func settled(at now: Date = Date()) -> Bool { now.timeIntervalSince(changed) >= Self.grace }

    /// Nil until the file is whole and names a video that exists, or a problem.
    static func read(_ file: URL) -> EditResult? {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func modified(_ path: String) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        }
        let video = (json["video"] as? String).flatMap { modified($0) == nil ? nil : $0 }
        let problem = json["problem"] as? String
        guard video != nil || problem != nil else { return nil }
        let changed = [modified(file.path), video.flatMap(modified)].compactMap { $0 }.max() ?? Date()
        return EditResult(video: video, project: json["project"] as? String, summary: json["summary"] as? String,
                          problem: problem, changed: changed)
    }
}

/// A look a video can be edited in: a skill that knows how, and anything to add to it.
struct EditStyle: Codable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var skill: String              // the skill's folder name, such as "reel"
    var instructions = ""

    /// The skills that ship a whole video workflow, best first. The first one found is the default.
    static let preferredSkills = ["reel", "panel-reel"]

    static func named(after skill: String) -> EditStyle {
        EditStyle(id: skill, name: skill.split(separator: "-").map { $0.capitalized }.joined(separator: " "),
                  skill: skill)
    }
}

/// The command-line agents that can do the editing.
enum AgentHarness: String, Codable, CaseIterable, Identifiable {
    case claude, codex, opencode
    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }

    var binary: String { rawValue }
}

struct AgentModel: Codable, Equatable, Hashable, Identifiable {
    var id: String                 // what the command line is given
    var name: String
    var local = false              // runs on this Mac (Ollama)

    /// Claude Code takes these whatever the account; the first is the default.
    static let claude = [
        AgentModel(id: "claude-sonnet-5-5", name: "Sonnet 5.5"),
        AgentModel(id: "claude-opus-5-5", name: "Opus 5.5"),
        AgentModel(id: "claude-fable-5-2", name: "Fable 5.2"),
        AgentModel(id: "claude-haiku-5-5", name: "Haiku 5.5"),
    ]
}

enum AgentCommand {
    /// The arguments after the program's name.
    static func arguments(_ harness: AgentHarness, model: AgentModel, prompt: String, folder: String) -> [String] {
        switch harness {
        case .claude:
            // Unattended: nobody is there to approve each command, so it runs with the user's own rights.
            ["-p", prompt, "--model", model.id, "--output-format", "stream-json", "--verbose",
             "--dangerously-skip-permissions", "--add-dir", folder]
        case .codex:
            ["exec", "--json", "--skip-git-repo-check", "--dangerously-bypass-approvals-and-sandbox",
             "-m", model.id] + (model.local ? ["--oss", "--local-provider", "ollama"] : []) + [prompt]
        case .opencode:
            ["run", "--format", "json", "--auto", "-m", model.id, prompt]
        }
    }
}

/// Turns one line of an agent's output into a few words for the progress list, or nothing.
enum AgentOutput {
    static func readable(_ line: String) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard trimmed.first == "{", let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [clip(trimmed)]
        }
        var found: [String] = []
        // Claude Code: {"type":"assistant","message":{"content":[{"type":"text"|"tool_use", ...}]}}
        if let message = json["message"] as? [String: Any], let parts = message["content"] as? [[String: Any]] {
            for part in parts {
                if part["type"] as? String == "text", let text = part["text"] as? String { found.append(text) }
                if part["type"] as? String == "tool_use" { found.append("→ " + tool(part["name"] as? String, part["input"])) }
            }
            return found.compactMap(tidy)
        }
        if json["type"] as? String == "result" {
            if json["is_error"] as? Bool == true { return [clip("Error: \(json["result"] as? String ?? "the agent stopped")")] }
            return []
        }
        // Codex: {"type":"item.completed","item":{"type":"agent_message","text":...}} or a command.
        if let item = json["item"] as? [String: Any] {
            if json["type"] as? String != "item.started" && json["type"] as? String != "item.completed" { return [] }
            switch item["type"] as? String {
            case "agent_message", "reasoning":
                if json["type"] as? String == "item.completed", item["type"] as? String == "agent_message" {
                    found.append(item["text"] as? String ?? "")
                }
            case "command_execution":
                if json["type"] as? String == "item.started" { found.append("→ " + tool("Bash", ["command": item["command"] ?? ""])) }
            default: break
            }
            return found.compactMap(tidy)
        }
        if json["type"] as? String == "error" || json["type"] as? String == "turn.failed" {
            let message = (json["message"] as? String) ?? ((json["error"] as? [String: Any])?["message"] as? String)
            return [clip("Error: \(message ?? "the agent stopped")")]
        }
        // OpenCode: {"type":"text","part":{"text":...}} or {"type":"tool_use","part":{"tool":..,"state":{"input":..}}}
        if let part = json["part"] as? [String: Any] {
            if json["type"] as? String == "text", let text = part["text"] as? String { found.append(text) }
            if json["type"] as? String == "tool_use" {
                found.append("→ " + tool(part["tool"] as? String, (part["state"] as? [String: Any])?["input"]))
            }
            return found.compactMap(tidy)
        }
        return []
    }

    /// What a tool call is doing, in a few words.
    static func tool(_ name: String?, _ input: Any?) -> String {
        let input = input as? [String: Any] ?? [:]
        if let description = input["description"] as? String, !description.isEmpty { return description }
        if let command = input["command"] as? String { return command }
        if let path = (input["file_path"] ?? input["filePath"] ?? input["path"]) as? String {
            return "\(name ?? "Tool") \((path as NSString).lastPathComponent)"
        }
        return name ?? "Tool"
    }

    /// What the agent is busy with, from one line of its output.
    enum Activity: Equatable {
        case doing(String, elapsed: Double?)   // running a tool; how long it has run, when the line says
        case thinking                          // between tools: reading results, deciding, writing
        case waiting(until: String?)           // turn ended while work runs in the background; wakes at "20:42"
    }

    static func activity(_ line: String) -> Activity? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let type = json["type"] as? String
        // Claude Code
        if type == "tool_progress" {
            let what = (json["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (json["tool_name"] as? String ?? "Tool")
            return .doing(clip(what), elapsed: json["elapsed_time_seconds"] as? Double)
        }
        if type == "assistant", let message = json["message"] as? [String: Any],
           let parts = message["content"] as? [[String: Any]] {
            if let use = parts.last(where: { $0["type"] as? String == "tool_use" }) {
                return .doing(clip(tool(use["name"] as? String, use["input"])), elapsed: nil)
            }
            return .thinking
        }
        if type == "user" {
            // Claude Code's ScheduleWakeup answers "Next wakeup scheduled for 20:42:00 ...".
            if let range = line.range(of: #"Next wakeup scheduled for \d{1,2}:\d{2}"#, options: .regularExpression) {
                return .waiting(until: String(line[range].split(separator: " ").last ?? ""))
            }
            return .thinking
        }
        // The turn is over, yet the agent is still running: it waits for background work or a wake-up.
        if type == "result" { return .waiting(until: nil) }
        // Codex
        if let item = json["item"] as? [String: Any] {
            if type == "item.started", item["type"] as? String == "command_execution" {
                return .doing(clip(tool("Bash", ["command": item["command"] ?? ""])), elapsed: nil)
            }
            if type == "item.completed" { return .thinking }
            return nil
        }
        // OpenCode
        if let part = json["part"] as? [String: Any] {
            if type == "tool_use" {
                return .doing(clip(tool(part["tool"] as? String, (part["state"] as? [String: Any])?["input"])), elapsed: nil)
            }
            return .thinking
        }
        return nil
    }

    private static func tidy(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? nil : clip(line)
    }

    private static func clip(_ text: String) -> String {
        text.count > 400 ? String(text.prefix(399)) + "…" : text
    }
}

/// The instructions an edit run starts with.
struct EditPrompt {
    struct Track { var name: String; var detail: String }

    struct Part { var folder: String; var tracks: [Track]; var new: Bool }

    var take: String               // the take folder
    var tracks: [Track]
    var parts: [Part] = []         // recorded afterwards, to follow the take
    var media: [String]            // absolute paths
    var notes: String
    var style: EditStyle
    var skillFile: String?         // the skill's SKILL.md, when it was found
    var comments: [EditSession.Comment]
    var revisionOf: String?        // a finished video to change
    var project: String?           // the Reels project it is in
    var result: String             // where to write the result

    var background: EditSession.Background = .automatic

    var roomFile: URL {
        URL(fileURLWithPath: result).deletingLastPathComponent().appendingPathComponent("room.json")
    }

    func prepareBackground(script: URL?) throws {
        guard background == .studio else { return }
        guard let script else { throw CocoaError(.fileNoSuchFile) }
        let folder = roomFile.deletingLastPathComponent()
        let resources = script.deletingLastPathComponent()
        let set = folder.appendingPathComponent("LiveStudio.py")
        try Data(contentsOf: script).write(to: set, options: .atomic)
        for name in ["StudioPlate.png", "StudioMotion.py", "StudioEarth.mp4"] {
            try Data(contentsOf: resources.appendingPathComponent(name))
                .write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        let room: [String: Any] = [
            "set": set.path, "animate": folder.appendingPathComponent("StudioMotion.py").path,
            "look": ["match": 0.65, "ambient": [0.46, 0.49, 0.54],
                     "windowLight": [0.84, 0.9, 1.0], "lampLight": [1.0, 0.98, 0.96]]
        ]
        try JSONSerialization.data(withJSONObject: room).write(to: roomFile, options: .atomic)
    }

    func text(slashCommand: Bool) -> String {
        var lines: [String] = []
        if slashCommand { lines.append("/\(style.skill)") ; lines.append("") }
        let how = skillFile.map { "Use the `\(style.skill)` skill: read \($0) first and follow its workflow." }
            ?? "Use the `\(style.skill)` skill and follow its workflow."
        lines.append(how)
        lines.append("")
        if let revisionOf {
            lines.append("Change the finished video \(revisionOf) as the comments below ask. Carry on in its project"
                + (project.map { " (\($0))" } ?? "") + " and deliver the change as a new version.")
        } else {
            lines.append("Edit the Clapless take in \(take) into a finished video.")
        }
        lines.append("")
        switch background {
        case .automatic: break
        case .studio:
            lines.append("Use Live Studio for every presenter shot, including revisions. Override the style's room. "
                + "Pass --room \"\(roomFile.path)\" to every panel-reel room_reel.py invocation instead of the "
                + "palette room file. Keep the graphics palette. Use the open floor version with moving screens "
                + "and steam. Re-render earlier room versions. Check headroom, eye line and the desk edge on each take. "
                + "If needed, center the presenter with one fixed crop before room rendering, preserving natural movement. "
                + "For 1080×1920 footage with excessive headroom and a desk at 87% height, start with a 900×1600 crop "
                + "at y=152 centered around the presenter, scale back to 1080×1920 and use --trim 0.08. "
                + "Check the result and adjust for the actual recording.")
            lines.append("")
        case .camera:
            lines.append("Keep the original camera background in every presenter shot. Skip room replacement and "
                + "use the cut camera footage in place of the room render, including on revisions.")
            lines.append("")
        }
        lines.append("The take holds:")
        lines += tracks.map { "- \($0.name): \($0.detail)" }
        if !parts.isEmpty {
            lines.append("")
            lines.append("More was recorded for this video afterwards. It follows the take, in this order:")
            for (index, part) in parts.enumerated() {
                lines.append("- Recording \(index + 2), in \(part.folder)"
                    + (part.new && revisionOf != nil ? " (new: add it to the video)" : "") + ":")
                lines += part.tracks.map { "  - \($0.name): \($0.detail)" }
            }
        }
        if !media.isEmpty {
            lines.append("")
            lines.append("Media added for this video (use them as the skill says to use assets):")
            lines += media.map { "- \($0)" }
        }
        if !style.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("Style \"\(style.name)\" adds:")
            lines.append(style.instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            lines.append("")
            lines.append("From the creator:")
            lines.append(notes)
        }
        if !comments.isEmpty {
            lines.append("")
            lines.append("Comments on the timeline (minutes:seconds):")
            for comment in comments.sorted(by: { $0.start < $1.start }) {
                let file = (comment.video as NSString).lastPathComponent
                let part = parts.firstIndex { comment.video.hasPrefix($0.folder + "/") }
                let on = comment.video == "source" ? "the raw take"
                    : comment.video.hasPrefix(take + "/") ? "the raw take's \(file)"
                    : part.map { "recording \($0 + 2)'s \(file)" } ?? file
                lines.append("- \(comment.span) on \(on): \(comment.text)")
            }
        }
        lines.append("")
        lines.append("""
        You were started by the Clapless editor and run unattended: nobody can answer a question. \
        Never stop to ask. Where the workflow says to ask, choose the safest sensible option, carry on, \
        and list what you would have asked in the summary. Never post or upload anything.
        """)
        lines.append("")
        lines.append("""
        When the video is delivered, write this JSON to \(result):
        {"video": "<absolute path of the finished video>", "project": "<absolute path of the project folder>", \
        "summary": "<what you did, what you chose, what you could not check, in a few short sentences>"}
        If you cannot finish, write {"problem": "<why, in one sentence>"} there instead.
        Write it as soon as your checks of the delivered video are done. Then end your turn: start no \
        more renders, background jobs or wake-ups. Clapless stops you once the result is there.
        """)
        return lines.joined(separator: "\n")
    }
}
