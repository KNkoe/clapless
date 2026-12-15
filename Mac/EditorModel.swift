import AppKit
import Combine
import Foundation
import UserNotifications

/// One take in the editor: its files, the media added, the comments, and the agent editing it.
/// There is one for each take, kept alive while an edit runs, whether its window is open or not.
@MainActor
final class EditorModel: ObservableObject {
    enum Readiness: Equatable {
        case ready
        case waiting(String)     // will be ready on its own
        case blocked(String)
    }

    /// A video the player can show.
    struct Video: Hashable, Identifiable {
        var path: String
        var name: String
        var id: String { path }
    }

    let take: String
    let folder: URL
    @Published var session: EditSession { didSet { if session != oldValue { save() } } }
    @Published private(set) var record: TakeRecord?
    @Published private(set) var progress: Downloader.Progress?
    @Published private(set) var lines: [String] = []          // what the agent is doing, newest last
    @Published var shown: String?                              // the video in the player
    @Published private(set) var problem: String?
    @Published private(set) var parts: [TakeRecord] = []       // recorded afterwards to extend this video
    /// What the agent is busy with now ("Thinking" between tools), and since when.
    @Published private(set) var activity: String?
    @Published private(set) var activitySince = Date()
    /// When the agent last wrote anything, and whether its process is stopped (paused).
    @Published private(set) var lastHeard = Date()
    @Published private(set) var paused = false
    /// Its turn ended while work runs in the background (a render); when it said it would look again.
    @Published private(set) var waiting = false
    @Published private(set) var wakeAt: String?

    private weak var mac: MacModel?
    private var watching: AnyCancellable?
    private var timer: Timer?
    private var offset: UInt64 = 0
    private var partial = Data()
    private var tailing: Int?

    private static var open: [String: EditorModel] = [:]

    static func model(for take: String, mac: MacModel) -> EditorModel {
        if let model = open[take] { return model }
        let model = EditorModel(take: take, mac: mac)
        open[take] = model
        return model
    }

    /// The take is being deleted: stop its agent and let it go.
    static func forget(_ take: String) {
        guard let model = open.removeValue(forKey: take) else { return }
        if model.session.running != nil { model.stop() }
        model.timer?.invalidate()
        model.timer = nil
        model.watching = nil
    }

    /// After a relaunch, keep watching edits that were still running when Clapless quit.
    static func resume(mac: MacModel) {
        for record in mac.takes {
            let file = mac.takeFolder(record.take).appendingPathComponent("edit/session.json")
            guard FileManager.default.fileExists(atPath: file.path),
                  EditSession.load(file).running != nil || EditSession.load(file).queued else { continue }
            _ = model(for: record.take, mac: mac)
        }
    }

    private init(take: String, mac: MacModel) {
        self.take = take
        self.mac = mac
        folder = mac.takeFolder(take)
        session = EditSession.load(folder.appendingPathComponent("edit/session.json"))
        if session.styleID == nil { session.styleID = StyleStore.shared.defaultID }
        // A run marked stopped that had in fact delivered its video: it counts.
        for index in session.runs.indices where session.runs[index].state == .stopped {
            let run = session.runs[index]
            guard let result = EditResult.read(folder.appendingPathComponent("edit/runs/\(run.id)/result.json")),
                  let video = result.video else { continue }
            session.runs[index].state = .done
            session.runs[index].video = video
            session.runs[index].project = result.project ?? run.project
            session.runs[index].summary = result.summary ?? run.summary
            session.runs[index].problem = nil
            session.project = session.runs[index].project ?? session.project
            // Its notes had been put back into the field; they are used now.
            if session.notes.trimmingCharacters(in: .whitespacesAndNewlines) == run.notes { session.notes = "" }
        }
        // Notes from before runs kept them: if the last run's prompt already carried them, they were used.
        if let last = session.runs.indices.last, session.runs[last].notes == nil {
            let notes = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = (try? String(contentsOf: folder.appendingPathComponent("edit/runs/\(session.runs[last].id)/prompt.txt"), encoding: .utf8)) ?? ""
            if !notes.isEmpty, prompt.contains(notes) {
                session.runs[last].notes = notes
                session.notes = ""
            }
        }
        if session.harness == nil {
            session.harness = UserDefaults.standard.string(forKey: "editor.harness") ?? AgentHarness.claude.rawValue
            session.model = UserDefaults.standard.string(forKey: "editor.model") ?? AgentModel.claude[0].id
        }
        record = mac.takes.first { $0.take == take }
        parts = session.parts.compactMap { part in mac.takes.first { $0.take == part } }
        progress = mac.progress[take]
        shown = session.videos.last ?? sourceVideos.first?.path
        watching = mac.$takes.combineLatest(mac.$progress).receive(on: RunLoop.main).sink { [weak self] takes, progress in
            guard let self else { return }
            let new = takes.first { $0.take == self.take }
            let wasSource = self.shown == nil || self.sourceVideos.contains { $0.path == self.shown }
            self.record = new
            self.parts = self.session.parts.compactMap { part in takes.first { $0.take == part } }
            self.progress = progress[self.take]
            if wasSource, self.session.videos.isEmpty { self.shown = self.sourceVideos.first?.path ?? self.shown }
            if self.session.queued, self.readiness == .ready { self.edit() }
        }
        if let run = session.running { follow(run.id) }
        save()   // what init changed above; didSet does not run in init
    }

    var editFolder: URL { folder.appendingPathComponent("edit") }
    private var sessionFile: URL { editFolder.appendingPathComponent("session.json") }
    private var mediaFolder: URL { editFolder.appendingPathComponent("media") }
    private func runFolder(_ id: Int) -> URL { editFolder.appendingPathComponent("runs/\(id)") }

    private func save() {
        do { try session.save(sessionFile) } catch { problem = "Could not save the editor's notes: \(error.localizedDescription)" }
    }

    // MARK: - What the take holds

    var sourceVideos: [Video] {
        var list: [Video] = []
        for (index, record) in ([record] + parts.map(Optional.some)).enumerated() {
            guard let mac, let take = record?.take ?? (index == 0 ? self.take : nil) else { continue }
            let folder = index == 0 ? self.folder : mac.takeFolder(take)
            for (file, name) in [("camera.mov", "Camera"), ("screen.mp4", "Screen")] {
                let url = folder.appendingPathComponent(file)
                if FileManager.default.fileExists(atPath: url.path), file != "camera.mov" || record?.camera != nil {
                    list.append(Video(path: url.path, name: index == 0 ? name : "\(name) \(index + 1)"))
                }
            }
        }
        return list
    }

    /// Record more for this video: the next take is added to it.
    func addPart(_ take: String) {
        guard take != self.take, !session.parts.contains(take) else { return }
        session.parts.append(take)
        parts = session.parts.compactMap { part in mac?.takes.first { $0.take == part } }
    }

    func removePart(_ take: String) {
        session.parts.removeAll { $0 == take }
        parts.removeAll { $0.take == take }
    }

    var finishedVideos: [Video] {
        session.videos.enumerated().compactMap { index, path in
            FileManager.default.fileExists(atPath: path) ? Video(path: path, name: "v\(index + 1)") : nil
        }
    }

    var length: Double? { record?.camera?.seconds ?? record?.screen?.seconds ?? record?.mic?.seconds }

    var readiness: Readiness {
        let main = Self.readiness(of: record)
        guard main == .ready else { return main }
        for (index, part) in parts.enumerated() {
            switch Self.readiness(of: part) {
            case .ready: continue
            case .waiting(let why): return .waiting("Recording \(index + 2): \(why.prefix(1).lowercased() + why.dropFirst())")
            case .blocked(let why): return .blocked("Recording \(index + 2): \(why) Remove it to edit without it.")
            }
        }
        return .ready
    }

    private static func readiness(of record: TakeRecord?) -> Readiness {
        guard let record else { return .blocked("This take is no longer on the Mac.") }
        switch record.status {
        case .recording: return .waiting("Recording")
        case .transferring: return .waiting("The camera file is on its way from the iPhone")
        case .failed:
            if record.camera == nil { return .blocked(record.warnings.last ?? "This take did not record.") }
        case .ready: break
        }
        if record.camera == nil && record.screen == nil { return .blocked("This take has no picture.") }
        if record.mic != nil, record.camera != nil {
            guard let sync = record.sync, sync.tried == true else { return .waiting("Lining up the sound") }
            if !sync.matchedBySound {
                return .blocked("The camera and the Mac's sound did not line up. Clap once on camera, or record again.")
            }
        }
        return .ready
    }

    var tracks: [EditPrompt.Track] { Self.tracks(of: record) }

    static func tracks(of record: TakeRecord?) -> [EditPrompt.Track] {
        guard let record else { return [] }
        var list: [EditPrompt.Track] = []
        if let camera = record.camera {
            list.append(.init(name: "Camera", detail: "camera.mov, \(timecode(camera.seconds)), iPhone"))
        }
        if let screen = record.screen {
            list.append(.init(name: "Screen", detail: "screen.mp4, \(timecode(screen.seconds)), "
                + (screen.app.map { "the \($0) window" } ?? screen.display) + ", \(screen.width)×\(screen.height)"))
        }
        if let mic = record.mic {
            list.append(.init(name: "Sound", detail: "mic.m4a, \(timecode(mic.seconds)), \(mic.name)"))
        }
        return list
    }

    // MARK: - Media

    var media: [URL] { session.media.map { mediaFolder.appendingPathComponent($0) } }

    func addMedia(_ urls: [URL]) {
        do {
            try FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
            for url in urls {
                var name = url.lastPathComponent
                var n = 2
                while FileManager.default.fileExists(atPath: mediaFolder.appendingPathComponent(name).path) {
                    name = "\(url.deletingPathExtension().lastPathComponent)-\(n).\(url.pathExtension)"
                    n += 1
                }
                // A copy, so moving or deleting the original later does not break the project.
                try FileManager.default.copyItem(at: url, to: mediaFolder.appendingPathComponent(name))
                session.media.append(name)
            }
        } catch {
            problem = "Could not add that file: \(error.localizedDescription)"
        }
    }

    func chooseMedia() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Pictures, clips or sound to use in this video. They are copied into the take."
        panel.prompt = "Add"
        if panel.runModal() == .OK { addMedia(panel.urls) }
    }

    func removeMedia(_ name: String) {
        try? FileManager.default.removeItem(at: mediaFolder.appendingPathComponent(name))
        session.media.removeAll { $0 == name }
    }

    // MARK: - Comments

    func comment(_ text: String, start: Double, end: Double?) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let shown else { return }
        let range = end.map { (min(start, $0), max(start, $0)) }
        session.comments.append(.init(video: shown, start: range?.0 ?? start, end: range?.1, text: words))
    }

    func removeComment(_ id: UUID) { session.comments.removeAll { $0.id == id } }

    // MARK: - Editing

    var harness: AgentHarness { AgentHarness(rawValue: session.harness ?? "") ?? .claude }

    func choose(harness: AgentHarness, model: AgentModel?) {
        session.harness = harness.rawValue
        session.model = model?.id ?? AgentCatalog.shared.defaultModel(for: harness)?.id
        UserDefaults.standard.set(session.harness, forKey: "editor.harness")
        UserDefaults.standard.set(session.model, forKey: "editor.model")
    }

    var model: AgentModel? {
        let models = AgentCatalog.shared.models(for: harness)
        return models.first { $0.id == session.model } ?? session.model.map { AgentModel(id: $0, name: $0) }
    }

    /// A finished video the comments ask to change, when there is one.
    var revising: String? {
        guard let last = session.videos.last else { return nil }
        if let shown, session.videos.contains(shown) { return shown }
        return last
    }

    func edit() {
        guard session.running == nil else { return }
        switch readiness {
        case .blocked(let why):
            problem = why
            session.queued = false
            return
        case .waiting:
            session.queued = true
            return
        case .ready:
            session.queued = false
        }
        let catalog = AgentCatalog.shared
        guard let found = catalog.found[harness] else {
            problem = "\(harness.name) is not installed, or not on your PATH."
            return
        }
        guard let model else {
            problem = "Choose a model for \(harness.name)."
            return
        }
        let style = StyleStore.shared.style(session.styleID)
        let id = (session.runs.map(\.id).max() ?? 0) + 1
        let folder = runFolder(id)
        let comments = session.open.filter { revising == nil || $0.video == revising || isSource($0.video) }
        let notes = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let newParts = Set(session.newParts)
        let promptParts = parts.compactMap { part -> EditPrompt.Part? in
            guard let mac else { return nil }
            return .init(folder: mac.takeFolder(part.take).path, tracks: Self.tracks(of: part), new: newParts.contains(part.take))
        }
        let prompt = EditPrompt(
            take: self.folder.path, tracks: tracks, parts: promptParts, media: media.map(\.path), notes: notes, style: style,
            skillFile: AgentCatalog.skillFile(style.skill)?.path, comments: comments, revisionOf: revising,
            project: session.project, result: folder.appendingPathComponent("result.json").path,
            background: session.background)
        let text = prompt.text(slashCommand: harness == .claude)
        let reels = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Reels")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: reels, withIntermediateDirectories: true)
            try prompt.prepareBackground(script: Bundle.main.url(forResource: "LiveStudio", withExtension: "py"))
            try text.write(to: folder.appendingPathComponent("prompt.txt"), atomically: true, encoding: .utf8)
            let pid = try AgentProcess.start(binary: found.binary,
                                             arguments: AgentCommand.arguments(harness, model: model, prompt: text,
                                                                               folder: self.folder.path),
                                             in: reels, logs: folder)
            try "\(pid)".write(to: folder.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        } catch {
            problem = "Could not start \(harness.name): \(error.localizedDescription)"
            return
        }
        problem = nil
        for index in session.comments.indices where comments.contains(where: { $0.id == session.comments[index].id }) {
            session.comments[index].sentIn = id
        }
        session.runs.append(.init(id: id, started: Date(), state: .running, harness: harness.rawValue,
                                  model: model.id, style: style.name, revisionOf: revising,
                                  notes: notes.isEmpty ? nil : notes, parts: parts.map(\.take)))
        // The notes went with this run; the field is left empty for the next follow-up.
        session.notes = ""
        Notifier.ask()
        follow(id)
    }

    func stop() {
        guard let run = session.running else { session.queued = false; return }
        if let pid = pid(of: run.id) { AgentProcess.stop(pid) }
        finish(run.id, stopped: true)
    }

    private func isSource(_ path: String) -> Bool {
        path.hasPrefix(folder.path + "/") || parts.contains { part in mac.map { path.hasPrefix($0.takeFolder(part.take).path + "/") } ?? false }
    }

    /// Carry on after the agent's process was stopped (paused) from outside.
    func resume() {
        guard let run = session.running, let pid = pid(of: run.id) else { return }
        killpg(pid, SIGCONT)
        paused = false
    }

    private func pid(of run: Int) -> pid_t? {
        (try? String(contentsOf: runFolder(run).appendingPathComponent("pid"), encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    // MARK: - Following a run

    /// Shows a run's progress from its log, from the start, then as it grows.
    func follow(_ id: Int) {
        timer?.invalidate()
        tailing = id
        offset = 0
        partial = Data()
        lines = []
        activity = nil
        activitySince = Date()
        paused = false
        waiting = false
        wakeAt = nil
        read()
        heard()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        read()
        guard let id = tailing, let run = session.runs.first(where: { $0.id == id }) else { return }
        guard run.state == .running else { timer?.invalidate(); timer = nil; return }
        heard()
        if let pid = pid(of: id) {
            let stopped = AgentProcess.isPaused(pid)
            if stopped != paused { paused = stopped }
        }
        let exit = runFolder(id).appendingPathComponent("exit")
        if let result = EditResult.read(runFolder(id).appendingPathComponent("result.json")), result.settled() {
            // Delivered. Some agents carry on (waiting for jobs, waking themselves): stop it here.
            if !FileManager.default.fileExists(atPath: exit.path), let pid = pid(of: id) { AgentProcess.stop(pid) }
            finish(id, stopped: false)
        } else if FileManager.default.fileExists(atPath: exit.path) {
            finish(id, stopped: false)
        } else if let pid = pid(of: id), kill(pid, 0) != 0, errno == ESRCH {
            // Gone without saying how it ended: the Mac restarted, or it was killed.
            finish(id, stopped: false)
        }
    }

    private func read() {
        guard let id = tailing,
              let handle = try? FileHandle(forReadingFrom: runFolder(id).appendingPathComponent("log.jsonl")) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        offset += UInt64(data.count)
        partial.append(data)
        var found: [String] = []
        var latest: AgentOutput.Activity?
        while let newline = partial.firstIndex(of: 0x0A) {
            let line = String(decoding: partial[partial.startIndex..<newline], as: UTF8.self)
            partial.removeSubrange(partial.startIndex...newline)
            found += AgentOutput.readable(line)
            if let event = AgentOutput.activity(line) { latest = event }
        }
        if !found.isEmpty { lines = Array((lines + found).suffix(300)) }
        switch latest {
        case .doing(let what, let elapsed):
            waiting = false
            wakeAt = nil
            if what != activity { activity = what; activitySince = Date() }
            if let elapsed { activitySince = Date().addingTimeInterval(-elapsed) }
        case .thinking:
            waiting = false
            if activity != "Thinking" { activity = "Thinking"; activitySince = Date() }
        case .waiting(let until):
            if let until { wakeAt = until }
            if !waiting { waiting = true; activity = "Waiting for work running in the background"; activitySince = Date() }
        case nil: break
        }
    }

    /// When the log last grew.
    private func heard() {
        guard let id = tailing,
              let date = try? FileManager.default.attributesOfItem(atPath: runFolder(id).appendingPathComponent("log.jsonl").path)[.modificationDate] as? Date
        else { return }
        if date != lastHeard { lastHeard = date }
    }

    private func finish(_ id: Int, stopped: Bool) {
        timer?.invalidate()
        timer = nil
        read()
        guard let index = session.runs.firstIndex(where: { $0.id == id }), session.runs[index].state == .running else { return }
        let folder = runFolder(id)
        var run = session.runs[index]
        run.finished = Date()
        let code = (try? String(contentsOf: folder.appendingPathComponent("exit"), encoding: .utf8))
            .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let result = EditResult.read(folder.appendingPathComponent("result.json"))
        run.summary = result?.summary
        run.project = result?.project ?? projectMadeFromTake()
        var video = result?.video
        if video == nil, !stopped, let project = run.project { video = newestRender(in: project, since: run.started) }
        run.state = .ended(video: video, stopped: stopped)
        run.video = video
        if run.state == .stopped {
            run.problem = "Stopped."
        } else if run.state == .failed {
            run.problem = result?.problem
                ?? lastError(folder)
                ?? (code == nil ? "The agent stopped without saying why." : "The agent finished without delivering a video (exit \(code!)).")
        }
        session.runs[index] = run
        // Comments a run did not act on go back to waiting for the next one. The notes field stays
        // empty for a follow-up; History can bring a run's notes back.
        if run.state != .done {
            for i in session.comments.indices where session.comments[i].sentIn == id { session.comments[i].sentIn = nil }
        }
        activity = nil
        paused = false
        if let project = run.project { session.project = project }
        if run.state == .done { shown = run.video }
        if !stopped { Notifier.tell(take: take, run: run) }
    }

    private func lastError(_ folder: URL) -> String? {
        let text = (try? String(contentsOf: folder.appendingPathComponent("err.txt"), encoding: .utf8)) ?? ""
        let line = text.split(whereSeparator: \.isNewline).last.map(String.init)
        return line.flatMap { $0.isEmpty ? nil : String($0.prefix(300)) } ?? lines.last { $0.hasPrefix("Error") }
    }

    /// The Reels project whose `origin` is this take, as the reel skills record it.
    private func projectMadeFromTake() -> String? {
        let reels = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Reels")
        let projects = (try? FileManager.default.contentsOfDirectory(at: reels, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return projects.filter { project in
            guard let data = try? Data(contentsOf: project.appendingPathComponent("reel.json")),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let origin = json["origin"] as? String else { return false }
            return URL(fileURLWithPath: origin).standardizedFileURL.path == folder.standardizedFileURL.path
        }.map(\.path).sorted().last ?? session.project
    }

    private func newestRender(in project: String, since: Date) -> String? {
        let renders = URL(fileURLWithPath: project).appendingPathComponent("renders")
        let files = (try? FileManager.default.contentsOfDirectory(at: renders, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }
            .compactMap { url -> (URL, Date)? in
                guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      date > since else { return nil }
                return (url, date)
            }
            .max { $0.1 < $1.1 }?.0.path
    }
}

/// Starts an agent in its own process group, detached from Clapless, so it carries on if Clapless
/// quits and the whole group (the agent and every command it started) can be stopped together.
enum AgentProcess {
    static func start(binary: String, arguments: [String], in folder: URL, logs: URL) throws -> pid_t {
        // Writes its exit status when the agent ends, so a relaunched Clapless still knows.
        let script = #"cd "$1" || exit 1; d="$2"; shift 2; "$@" > "$d/log.jsonl" 2> "$d/err.txt" < /dev/null; echo $? > "$d/exit""#
        let argv = ["/bin/zsh", "-c", script, "clapless-edit", folder.path, logs.path, binary] + arguments
        let env = UserShell.environment.map { "\($0.key)=\($0.value)" }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)

        var cArgs = argv.map { strdup($0) } + [nil]
        var cEnv = env.map { strdup($0) } + [nil]
        defer {
            cArgs.forEach { free($0) }
            cEnv.forEach { free($0) }
        }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, "/bin/zsh", nil, &attributes, &cArgs, &cEnv)
        guard status == 0 else { throw RecorderError("posix_spawn failed (\(status))") }
        // Collect it when it ends, so it does not linger as a zombie while Clapless runs.
        Thread.detachNewThread {
            var code: Int32 = 0
            waitpid(pid, &code, 0)
        }
        return pid
    }

    /// Whether the agent (the shell's child) is stopped, as Ctrl-Z or a SIGSTOP leaves it.
    static func isPaused(_ pid: pid_t) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PGRP, pid]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 4)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        let found = procs.prefix(size / MemoryLayout<kinfo_proc>.stride)
        let shell = found.first { $0.kp_proc.p_pid == pid }
        if let shell, Int32(shell.kp_proc.p_stat) == SSTOP { return true }
        return found.contains { $0.kp_eproc.e_ppid == pid && Int32($0.kp_proc.p_stat) == SSTOP }
    }

    static func stop(_ pid: pid_t) { ProcessTree.stop(pid) }
}

/// "Your video is ready", even when Clapless is in the background.
enum Notifier {
    static func ask() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @MainActor static func tell(take: String, run: EditSession.Run) {
        let content = UNMutableNotificationContent()
        if run.state == .done {
            content.title = "Your video is ready"
            content.body = run.summary.map { String($0.prefix(180)) } ?? "Open Clapless to watch it."
        } else {
            content.title = "The edit did not finish"
            content.body = run.problem ?? "Open Clapless to see why."
        }
        content.sound = .default
        content.userInfo = ["take": take]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "edit-\(take)-\(run.id)", content: content,
                                                                     trigger: nil))
        NSApp.requestUserAttention(.informationalRequest)
    }
}
