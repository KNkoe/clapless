import Foundation

/// Runs a short command in the user's own shell, so it sees the same PATH as their Terminal.
enum UserShell {
    /// PATH as an interactive login shell sets it. Apps opened from the Finder get a bare one.
    static let path: String = {
        let marker = "__CLAPLESS_PATH__"
        let out = run(["-ilc", "print -r -- \(marker)$PATH"], timeout: 15) ?? ""
        let found = out.split(whereSeparator: \.isNewline).last { $0.hasPrefix(marker) }
        return found.map { String($0.dropFirst(marker.count)) }
            ?? "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }()

    /// The environment for agents: the user's PATH, and nothing that tells Claude Code it is nested.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") }
        env["PATH"] = path
        return env
    }

    /// Run `program` (by name, found on the user's PATH) and return what it printed, or nil.
    static func output(_ program: String, _ arguments: [String], timeout: TimeInterval = 20) -> String? {
        guard let binary = which(program) else { return nil }
        return launch(binary, arguments, environment: environment, timeout: timeout)
    }

    static func which(_ program: String) -> String? {
        for folder in path.split(separator: ":") {
            let candidate = "\(folder)/\(program)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private static func run(_ arguments: [String], timeout: TimeInterval) -> String? {
        launch("/bin/zsh", arguments, environment: ProcessInfo.processInfo.environment, timeout: timeout)
    }

    private static func launch(_ binary: String, _ arguments: [String], environment: [String: String],
                               timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = DispatchQueue(label: "clapless.shell")
        var data = Data()
        let done = DispatchSemaphore(value: 0)
        reader.async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
        }
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

/// Which agents are installed, the models each can use, and the skills that can edit.
@MainActor
final class AgentCatalog: ObservableObject {
    static let shared = AgentCatalog()

    struct Found: Equatable {
        var binary: String
        var models: [AgentModel]
        var preferred: String?     // the model the agent itself is set to
    }

    @Published private(set) var found: [AgentHarness: Found] = [:]
    @Published private(set) var localModels: [String] = []   // in Ollama
    @Published private(set) var skills: [String] = []
    @Published private(set) var looked = false
    private var looking = false

    private init() { refresh() }

    func refresh() {
        guard !looking else { return }
        looking = true
        Task.detached(priority: .utility) {
            let result = Self.look()
            await MainActor.run {
                self.found = result.found
                self.localModels = result.local
                self.skills = result.skills
                self.looked = true
                self.looking = false
            }
        }
    }

    func models(for harness: AgentHarness) -> [AgentModel] { found[harness]?.models ?? [] }

    /// The model to start with: Sonnet 5.5 for Claude Code, otherwise what the agent is set to.
    func defaultModel(for harness: AgentHarness) -> AgentModel? {
        let models = models(for: harness)
        if let preferred = found[harness]?.preferred, let model = models.first(where: { $0.id == preferred }) { return model }
        return models.first
    }

    /// The SKILL.md of a skill, wherever an agent keeps it.
    nonisolated static func skillFile(_ skill: String) -> URL? {
        for folder in skillFolders {
            let file = folder.appendingPathComponent(skill).appendingPathComponent("SKILL.md").resolvingSymlinksInPath()
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    nonisolated static let skillFolders: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [".claude/skills", ".codex/skills", ".agents/skills", ".config/opencode/skills"]
            .map { home.appendingPathComponent($0) }
    }()

    private nonisolated static func look() -> (found: [AgentHarness: Found], local: [String], skills: [String]) {
        var found: [AgentHarness: Found] = [:]
        let local = ollamaModels()
        let localModels = local.map { AgentModel(id: $0, name: $0, local: true) }

        if let claude = UserShell.which("claude") {
            found[.claude] = Found(binary: claude, models: AgentModel.claude, preferred: AgentModel.claude[0].id)
        }
        if let codex = UserShell.which("codex") {
            let (models, preferred) = codexModels()
            found[.codex] = Found(binary: codex, models: models + localModels, preferred: preferred)
        }
        if let opencode = UserShell.which("opencode") {
            let listed = (UserShell.output("opencode", ["models"], timeout: 30) ?? "")
                .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.contains("/") && !$0.contains(" ") }
            var models = listed.map { AgentModel(id: $0, name: $0, local: $0.hasPrefix("ollama/") || $0.hasPrefix("lmstudio/")) }
            // Ollama models OpenCode has not been told about yet still need its provider set up, so
            // only the ones it lists are offered.
            models.sort { ($0.local ? 0 : 1, $0.id) < ($1.local ? 0 : 1, $1.id) }
            found[.opencode] = Found(binary: opencode, models: models, preferred: nil)
        }

        var skills = Set<String>()
        for folder in skillFolders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where
                FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).appendingPathComponent("SKILL.md").path) {
                skills.insert(name)
            }
        }
        return (found, local, skills.sorted())
    }

    private nonisolated static func ollamaModels() -> [String] {
        guard let out = UserShell.output("ollama", ["list"], timeout: 8) else { return [] }
        return out.split(whereSeparator: \.isNewline).dropFirst()
            .compactMap { $0.split(separator: " ").first.map(String.init) }
            .filter { !$0.isEmpty }
    }

    /// Codex keeps the models the account can use in a cache, and its chosen model in config.toml.
    private nonisolated static func codexModels() -> ([AgentModel], String?) {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        var models: [AgentModel] = []
        if let data = try? Data(contentsOf: home.appendingPathComponent("models_cache.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = json["models"] as? [[String: Any]] {
            for entry in list where (entry["visibility"] as? String ?? "list") == "list" {
                guard let slug = entry["slug"] as? String else { continue }
                models.append(AgentModel(id: slug, name: entry["display_name"] as? String ?? slug))
            }
        }
        var preferred: String?
        if let config = try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8) {
            for line in config.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, parts[0] == "model" {
                    preferred = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    break
                }
                if line.hasPrefix("[") { break }   // only the top-level setting
            }
        }
        if let preferred, !models.contains(where: { $0.id == preferred }) {
            models.insert(AgentModel(id: preferred, name: preferred), at: 0)
        }
        return (models, preferred)
    }
}

/// The styles to choose from before editing. Kept in Application Support, so they outlive a reinstall.
@MainActor
final class StyleStore: ObservableObject {
    static let shared = StyleStore()

    @Published private(set) var styles: [EditStyle] = []
    @Published private(set) var defaultID: String?

    private struct Saved: Codable { var styles: [EditStyle]; var defaultID: String? }

    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Clapless").appendingPathComponent("styles.json")

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data),
           !saved.styles.isEmpty {
            styles = saved.styles
            defaultID = saved.defaultID
        } else {
            // The first skill that edits whole videos becomes the default style.
            let skill = EditStyle.preferredSkills.first { AgentCatalog.skillFile($0) != nil } ?? EditStyle.preferredSkills.last!
            styles = [EditStyle.named(after: skill)]
            defaultID = styles[0].id
            save()
        }
    }

    var defaultStyle: EditStyle { styles.first { $0.id == defaultID } ?? styles[0] }

    func style(_ id: String?) -> EditStyle { styles.first { $0.id == id } ?? defaultStyle }

    func add(name: String, skill: String, instructions: String) -> EditStyle {
        var id = skill
        var n = 2
        while styles.contains(where: { $0.id == id }) { id = "\(skill)-\(n)"; n += 1 }
        let style = EditStyle(id: id, name: name, skill: skill, instructions: instructions)
        styles.append(style)
        save()
        return style
    }

    func makeDefault(_ style: EditStyle) {
        defaultID = style.id
        save()
    }

    func remove(_ style: EditStyle) {
        guard styles.count > 1 else { return }
        styles.removeAll { $0.id == style.id }
        if defaultID == style.id { defaultID = styles[0].id }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(styles: styles, defaultID: defaultID)).write(to: file, options: .atomic)
        } catch {
            NSLog("Clapless: could not save the styles: \(error)")
        }
    }
}
