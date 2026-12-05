import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The teleprompter: the script, how it scrolls, and the floating window that shows it. The window
/// belongs to Clapless, so screen recordings leave it out along with the rest of the app.
@MainActor
final class Prompter: NSObject, ObservableObject, NSWindowDelegate {
    private static let scripts = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Scripts")
    private static let largest = 2_000_000       // bytes; far longer than anything read aloud

    @Published private(set) var shown = false
    @Published private(set) var playing = false { didSet { quieten() } }
    @Published private(set) var script: PrompterScript?
    @Published private(set) var name: String?
    @Published private(set) var source = ""
    @Published private(set) var savedScripts = UserDefaults.standard.dictionary(forKey: "prompter.savedScripts") as? [String: String] ?? [:]
    @Published private(set) var editing = false
    let audio: AudioPrompter
    private var audioChanges: AnyCancellable?
    @Published private(set) var note: String?
    @Published private(set) var hint: String?             // what the control under the pointer does
    @Published private(set) var taking = false
    @Published private(set) var unavailableKeys: [HotKeys.Key] = []
    @Published private(set) var cueCard = UserDefaults.standard.bool(forKey: "prompter.cueCard")
    @Published private(set) var speed = PrompterPace.speed(
        UserDefaults.standard.object(forKey: "prompter.speed") as? Int ?? PrompterPace.usualSpeed)
    @Published private(set) var size = PrompterPace.size(
        UserDefaults.standard.object(forKey: "prompter.size") as? Double ?? PrompterPace.usualSize)
    @Published var pointerInside = false { didSet { quieten() } }

    let text = PrompterText()
    private var panel: PrompterPanel?
    private let keys = HotKeys()
    private var watcher: Timer?
    private var file: URL?
    private var stamp: Stamp?
    private var places: [Bool: Double] = [:]       // where each of the two versions was left
    private var opening: NSOpenPanel?
    private var phase: AnyCancellable?
    private var recordingPause: AnyCancellable?
    private var resumePrompt = false
    private var restored = false

    private struct Stamp: Equatable {
        var changed: Date
        var bytes: Int
    }

    init(model: MacModel) {
        audio = AudioPrompter(model: model)
        super.init()
        migrateScripts()
        restore()
        reload()
        audio.onAutoStart = { [weak self] in
            guard let self else { return }
            self.editing = false
            self.show()
            self.text.pause()
        }
        audioChanges = audio.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        text.wordsPerMinute = speed
        text.onEnd = { [weak self] in self?.playing = false }
        keys.onPress = { [weak self] key in self?.pressed(key) }
        recordingPause = model.$recordingPaused.removeDuplicates().sink { [weak self] paused in
            guard let self else { return }
            if paused {
                resumePrompt = isPlaying
                pause()
            } else if resumePrompt {
                resumePrompt = false
                if model.phase == .recording, shown { play() }
            }
        }
        phase = model.$phase.sink { [weak self] phase in
            guard let self else { return }
            taking = phase != .idle
            // A file window would be in the recording.
            if taking { opening?.cancel(nil); editing = false }
            if phase == .stopping { resumePrompt = false; pause() }
        }
    }

    // MARK: - The window

    func toggle() { shown ? hide() : show() }

    /// Shows the window without bringing Clapless forward.
    func show() {
        restore()
        reload()
        let panel = panel ?? makePanel()
        self.panel = panel
        bringUp(panel)
        guard !shown else { return }
        shown = true
        unavailableKeys = keys.register()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    func hide() {
        pause()
        editing = false
        panel?.orderOut(nil)
        shown = false
        pointerInside = false
        hint = nil
        keys.unregister()
        watcher?.invalidate()
        watcher = nil
    }

    private func bringUp(_ panel: PrompterPanel) {
        panel.orderFrontRegardless()
        HoldStill.hold(panel)
    }

    /// The close button hides the window; it is kept for next time.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func makePanel() -> PrompterPanel {
        let panel = PrompterPanel()
        panel.delegate = self
        panel.contentView = PrompterHost(prompter: self)
        let remembered = panel.setFrameUsingName("prompter")
        let visible = NSScreen.screens.contains { screen in
            let part = screen.visibleFrame.intersection(panel.frame)
            return part.width >= 120 && part.height >= 80
        }
        if !remembered || !visible, let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            // Top centre, near a camera.
            let size = NSSize(width: min(560, screen.width - 16), height: min(260, screen.height - 16))
            panel.setFrame(NSRect(x: (screen.midX - size.width / 2).rounded(), y: screen.maxY - size.height - 8,
                                  width: size.width, height: size.height), display: false)
        }
        panel.setFrameAutosaveName("prompter")
        quieten()
        return panel
    }

    /// While the text plays and the pointer is elsewhere, the controls fade back.
    private func quieten() {
        panel?.standardWindowButton(.closeButton)?.animator().alphaValue = playing && !pointerInside ? 0.15 : 1
    }

    // MARK: - Controls

    /// The system's tooltips do not appear for an app that is not in front, so the window shows its own.
    func point(at text: String, _ inside: Bool) {
        if inside { hint = text } else if hint == text { hint = nil }
    }

    var isPlaying: Bool { audio.enabled ? audio.running : playing }

    func setAudio(_ enabled: Bool) {
        guard audio.enabled != enabled else { return }
        pause()
        audio.enabled = enabled
        if enabled { audio.setParagraphs(paragraphs) }
    }

    func playPause() { isPlaying ? pause() : play() }

    func play() {
        guard shown, script != nil, !editing else { return }
        if audio.enabled { text.pause(); audio.play(); return }
        if text.atEnd { text.toTop() }
        playing = true
        text.play()
    }

    func pause() {
        playing = false
        text.pause()
        if audio.running { audio.pause() }
    }

    func top() {
        pause()
        if audio.enabled { audio.top() } else { text.toTop() }
    }

    func change(speed step: Int) {
        if audio.enabled { audio.speed = min(1.35, max(0.65, audio.speed + Double(step) * 0.05)); return }
        setScrollSpeed(speed + step * PrompterPace.speedStep)
    }

    func setScrollSpeed(_ value: Int) {
        speed = PrompterPace.speed(value)
        text.wordsPerMinute = speed
        UserDefaults.standard.set(speed, forKey: "prompter.speed")
    }

    func change(size step: Double) {
        let new = PrompterPace.size(size + step * PrompterPace.sizeStep)
        guard new != size else { return }
        size = new
        UserDefaults.standard.set(size, forKey: "prompter.size")
        draw()
    }

    func choose(cueCard wanted: Bool) {
        guard wanted != cueCard else { return }
        pause()
        places[cueCard] = text.progress
        cueCard = wanted
        UserDefaults.standard.set(wanted, forKey: "prompter.cueCard")
        draw(from: places[wanted] ?? 0)
    }

    private func pressed(_ key: HotKeys.Key) {
        switch key {
        case .playPause: playPause()
        case .slower: change(speed: -1)
        case .faster: change(speed: 1)
        case .top: top()
        }
    }

    /// The cue card is shown only when it is asked for and the script has one.
    var showingCueCard: Bool { cueCard && script?.cueCard != nil }

    private var paragraphs: [String] { (showingCueCard ? script?.cueCard : script?.full) ?? [] }

    private func draw(from place: Double? = nil) {
        let paragraphs = self.paragraphs
        audio.setParagraphs(paragraphs)
        text.show(paragraphs, words: PrompterScript.words(in: paragraphs), size: size,
                  centred: !showingCueCard, from: place)
    }

    // MARK: - Scripts

    /// Ask for a file. This brings Clapless forward, so it is not offered during a take.
    func chooseFile() {
        guard !taking else {
            show()
            return say("Not during a take: the file window would be recorded")
        }
        if let opening { return opening.makeKeyAndOrderFront(nil) }
        let open = NSOpenPanel()
        open.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        open.allowsMultipleSelection = false
        open.message = "Choose a script"
        open.prompt = "Open"
        var folder: ObjCBool = false
        if FileManager.default.fileExists(atPath: Self.scripts.path, isDirectory: &folder), folder.boolValue {
            open.directoryURL = Self.scripts
        }
        opening = open
        panel?.orderOut(nil)                         // it would cover the file window
        NSApp.activate()
        open.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.opening = nil
                if self.shown, let panel = self.panel { self.bringUp(panel) }
                guard response == .OK, let url = open.url else { return }
                if let problem = self.load(url) { self.say(problem) } else { self.show() }
            }
        }
    }

    /// Returns what went wrong, or nil.
    @discardableResult
    func load(_ url: URL) -> String? {
        restored = true
        let url = url.standardizedFileURL
        let stamp = Self.stamp(url)
        guard let (new, raw) = Self.read(url) else {
            return "Could not read words from \(url.lastPathComponent)"
        }
        pause()
        file = url
        self.stamp = stamp
        UserDefaults.standard.set(url.path, forKey: "prompter.file")
        UserDefaults.standard.removeObject(forKey: "prompter.pasted")
        use(new, source: raw, name: url.lastPathComponent)
        return nil
    }

    func paste() {
        guard let pasted = NSPasteboard.general.string(forType: .string) else { return say("No text to paste") }
        replaceText(pasted, name: "Pasted text")
    }

    func beginEditing() {
        guard !taking else { return }
        pause()
        editing = true
        show()
        panel?.makeKey()
    }

    func finishEditing(_ raw: String) {
        guard raw.utf8.count <= Self.largest else { return say("That script is too long") }
        replaceText(raw, name: name ?? "Untitled script", allowEmpty: true)
        editing = false
    }

    func cancelEditing() { editing = false }

    private func replaceText(_ raw: String, name: String, allowEmpty: Bool = false) {
        let new = PrompterScript(raw, keepLines: true)
        guard raw.utf8.count <= Self.largest, allowEmpty || !new.isEmpty else {
            return say(raw.utf8.count > Self.largest ? "That script is too long" : "No text to paste")
        }
        restored = true
        pause()
        file = nil
        stamp = nil
        UserDefaults.standard.removeObject(forKey: "prompter.file")
        UserDefaults.standard.set(raw, forKey: "prompter.pasted")
        UserDefaults.standard.set(name, forKey: "prompter.name")
        use(new, source: raw, name: name)
    }

    func saveScript(named label: String, source raw: String? = nil) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = raw ?? source
        guard !label.isEmpty, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              raw.utf8.count <= Self.largest else { return }
        savedScripts[label] = raw
        UserDefaults.standard.set(savedScripts, forKey: "prompter.savedScripts")
    }

    func loadSaved(_ label: String) {
        guard !taking, let raw = savedScripts[label] else { return }
        replaceText(raw, name: label)
        editing = false
    }

    private func migrateScripts() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "prompter.mergedAudioScripts") else { return }
        func preserve(_ label: String, _ raw: String) {
            var key = label
            var suffix = 2
            while let existing = savedScripts[key], existing != raw {
                key = "\(label) (\(suffix))"; suffix += 1
            }
            savedScripts[key] = raw
        }
        for (label, raw) in defaults.dictionary(forKey: "audioPrompter.savedScripts") as? [String: String] ?? [:] {
            preserve(label, raw)
        }
        if let raw = defaults.string(forKey: "audioPrompter.script"), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preserve("Previous audio draft", raw)
            if defaults.string(forKey: "prompter.file") == nil,
               defaults.string(forKey: "prompter.pasted")?.isEmpty != false {
                defaults.set(raw, forKey: "prompter.pasted")
                defaults.set("Previous audio draft", forKey: "prompter.name")
            }
        }
        defaults.set(savedScripts, forKey: "prompter.savedScripts")
        defaults.set(true, forKey: "prompter.mergedAudioScripts")
    }

    private func use(_ new: PrompterScript, source raw: String, name: String) {
        script = new.isEmpty ? nil : new
        source = raw
        self.name = name
        note = nil
        places = [:]
        draw(from: 0)
    }

    /// The last script, the first time it is wanted.
    private func restore() {
        guard !restored else { return }
        restored = true
        if let path = UserDefaults.standard.string(forKey: "prompter.file") {
            let url = URL(fileURLWithPath: path)
            file = url
            name = url.lastPathComponent
            if !FileManager.default.fileExists(atPath: path) { note = "\(url.lastPathComponent) is not there now" }
        } else if let pasted = UserDefaults.standard.string(forKey: "prompter.pasted") {
            use(PrompterScript(pasted, keepLines: true), source: pasted, name: UserDefaults.standard.string(forKey: "prompter.name") ?? "Pasted text")
        }
    }

    /// Read the file again if it has changed, keeping the line being read.
    private func reload() {
        guard let file else { return }
        let gone = "\(file.lastPathComponent) is gone: showing the last copy"
        guard let now = Self.stamp(file) else {
            // Some editors replace a file by removing it first, so the words stay up.
            if script != nil { note = gone }
            return
        }
        if note == gone { note = nil }
        guard now != stamp else { return }
        // A file caught half saved reads as empty; it is tried again a second later.
        guard let (new, raw) = Self.read(file) else { return }
        let first = script == nil
        stamp = now
        script = new
        source = raw
        name = file.lastPathComponent
        note = nil
        draw(from: first ? 0 : nil)
    }

    /// A passing message under the text.
    private func say(_ message: String) {
        note = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.note == message { self?.note = nil }
        }
    }

    private static func stamp(_ url: URL) -> Stamp? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path),
              let changed = facts[.modificationDate] as? Date, let bytes = facts[.size] as? Int else { return nil }
        return Stamp(changed: changed, bytes: bytes)
    }

    private static func read(_ url: URL) -> (PrompterScript, String)? {
        guard let facts = stamp(url), facts.bytes <= largest, let data = try? Data(contentsOf: url),
              let source = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return nil }
        let markdown = ["md", "markdown"].contains(url.pathExtension.lowercased())
        let script = PrompterScript(source, keepLines: !markdown)
        return script.isEmpty ? nil : (script, source)
    }

    // MARK: - Command line

    /// Answers `scripts/clapless prompter …`.
    func command(_ argument: String?, reply: ([String: Any]) -> Void) {
        let parts = (argument ?? "status").split(separator: " ", maxSplits: 1).map(String.init)
        func ok() { reply(summary().merging(["ok": true]) { $1 }) }
        func no(_ why: String) { reply(["ok": false, "error": why]) }
        switch parts.first {
        case "status": ok()
        case "show": show(); ok()
        case "hide": hide(); ok()
        case "play":
            guard shown else { return no("Show the teleprompter first.") }
            guard script != nil else { return no("No script is loaded.") }
            play(); ok()
        case "pause": pause(); ok()
        case "top": top(); ok()
        case "audio":
            guard parts.count > 1, ["on", "off"].contains(parts[1]) else { return no("Use: prompter audio on|off") }
            setAudio(parts[1] == "on"); ok()
        case "next": if audio.enabled { audio.next() }; ok()
        case "previous": if audio.enabled { audio.previous() }; ok()
        case "repeat": if audio.enabled { audio.repeatLine() }; ok()
        case "load":
            guard parts.count > 1 else { return no("Use: prompter load PATH") }
            let path = (parts[1] as NSString).expandingTildeInPath
            guard path.hasPrefix("/") else { return no("Give the file's full path.") }
            if let problem = load(URL(fileURLWithPath: path)) { return no(problem) }
            ok()
        default: no("Use: prompter show|hide|play|pause|top|load PATH|audio on/off|next|previous|repeat")
        }
    }

    private func summary() -> [String: Any] {
        var out: [String: Any] = [
            "shown": shown, "playing": isPlaying, "audioEnabled": audio.enabled,
            "audioState": audio.state.rawValue, "audioCue": audio.index, "audioCueCount": audio.lines.count,
            "headphones": audio.route?.name ?? "", "wordsPerMinute": speed, "textSize": size,
            "script": name.map { $0 as Any } ?? NSNull(), "spokenOnly": script?.spokenOnly ?? false,
            "hasCueCard": script?.cueCard != nil, "showingCueCard": showingCueCard,
            "progress": (text.progress * 1000).rounded() / 1000, "note": note.map { $0 as Any } ?? NSNull(),
            "unavailableKeys": unavailableKeys.map(\.label),
        ]
        if let panel, shown {
            out["frame"] = [panel.frame.minX, panel.frame.minY, panel.frame.width, panel.frame.height].map { Int($0) }
            out["windowNumber"] = panel.windowNumber
            out["onThisSpace"] = panel.isOnActiveSpace
        }
        return out
    }
}

/// A window that floats over everything, full-screen apps included, and can be clicked without
/// Clapless coming forward or taking the keyboard.
final class PrompterPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 260),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Teleprompter"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        canHide = false                          // hiding Clapless leaves the script up
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        // Asks to be left out of captures. Not relied on: Clapless's own recordings leave the window
        // out by excluding the whole app, and macOS has changed what this setting does before.
        sharingType = .none
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(Brand.ink)
        contentMinSize = NSSize(width: 380, height: 180)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
