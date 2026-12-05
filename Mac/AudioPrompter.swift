import AppKit
import AVFoundation
import Combine
import CoreAudio
import SwiftUI

@MainActor
final class AudioPrompter: ObservableObject {
    enum Mode: String, CaseIterable { case manual = "Manual", auto = "Auto" }
    enum State: String { case ready = "Ready", speaking = "Listen", waiting = "Your turn", paused = "Paused", finished = "Finished" }

    @Published private(set) var lines: [String] = []
    @Published var enabled = UserDefaults.standard.bool(forKey: "prompter.audioEnabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "prompter.audioEnabled")
            if !enabled { stop(reset: false) }
        }
    }
    // Explicit opt-in for each app session; enabling audio alone does not start a take.
    @Published var autoStart = false
    var onAutoStart: (() -> Void)?
    @Published var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "audioPrompter.mode") ?? "") ?? .manual {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "audioPrompter.mode")
            if state == .waiting { scheduleNext() }
        }
    }
    @Published var speed = UserDefaults.standard.object(forKey: "audioPrompter.speed") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(speed, forKey: "audioPrompter.speed") }
    }
    @Published var gap = UserDefaults.standard.object(forKey: "audioPrompter.gap") as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(gap, forKey: "audioPrompter.gap")
            if state == .waiting { scheduleNext() }
        }
    }
    @Published var voice = UserDefaults.standard.string(forKey: "audioPrompter.voice") ?? "" {
        didSet { UserDefaults.standard.set(voice, forKey: "audioPrompter.voice") }
    }
    @Published private(set) var index = 0
    @Published private(set) var state = State.ready
    @Published private(set) var route = HeadphoneRoute.current()
    @Published private(set) var note: String?
    @Published private(set) var taking = false
    @Published private(set) var transitioning = false

    let voices = AVSpeechSynthesisVoice.speechVoices().sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    var current: String? { lines.indices.contains(index) ? lines[index] : nil }
    var nextLine: String? { lines.indices.contains(index + 1) ? lines[index + 1] : nil }
    var running: Bool { state == .speaking || state == .waiting }
    var warning: String? {
        guard enabled, autoStart else { return nil }
        if lines.isEmpty { return "Add a script or turn off audio prompting." }
        return HeadphoneRoute.current() == nil ? "Select connected headphones in Mac sound settings, or turn off audio prompting." : nil
    }

    private let speech = HeadphoneSpeech()
    private var wait: Task<Void, Never>?
    private var phase: AnyCancellable?
    private var timer: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var activeRoute: HeadphoneRoute?
    private var resumedState: State = .ready

    init(model: MacModel) {
        model.audioPromptBlocker = { [weak self] in self?.warning }
        phase = model.$phase.sink { [weak self] phase in
            guard let self else { return }
            switch phase {
            case .starting:
                transitioning = true
                taking = true
                stop(reset: true)
            case .recording:
                transitioning = false
                taking = true
                if enabled, autoStart { onAutoStart?(); play() }
            case .stopping:
                transitioning = true
                stop(reset: false)
            case .idle:
                transitioning = false
                taking = false
                stop(reset: false)
            }
        }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRoute() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshRoute() }
        }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupt("Mac went to sleep. Press Play to resume.") }
            }
    }

    private func refreshRoute() {
        let now = HeadphoneRoute.current()
        if route != now {
            route = now
            if now != nil, !running { note = nil }
        }
        if running, activeRoute != now { interrupt("Headphone output changed. Reconnect and press Play.") }
    }

    func setParagraphs(_ paragraphs: [String]) {
        let cues = paragraphs.flatMap(AudioPromptScript.split)
        guard cues != lines else { return }
        lines = cues
        stop(reset: true)
    }

    func top() { stop(reset: true) }

    func playPause() { running ? pause() : play() }

    func play() {
        guard enabled, !transitioning else { return }
        if state == .finished { index = 0 }
        guard current != nil, let route = HeadphoneRoute.current() else {
            note = current == nil ? "Add a script first." : "Select connected headphones first."
            return
        }
        activeRoute = route
        note = nil
        if state == .paused, resumedState == .waiting {
            state = .waiting
            scheduleNext()
        } else { speakCurrent() }
    }

    func pause() {
        resumedState = state
        speech.stop()
        wait?.cancel()
        wait = nil
        state = .paused
    }

    func stop(reset: Bool) {
        speech.stop()
        wait?.cancel()
        wait = nil
        activeRoute = nil
        resumedState = .ready
        state = .ready
        if reset { index = 0; note = nil }
    }

    private func interrupt(_ message: String) {
        guard running else { return }
        pause()
        // Restart the cue, not a stale timer, after an interruption.
        resumedState = .speaking
        note = message
    }

    func previous() { move(to: max(0, index - 1)) }
    func repeatLine() { move(to: index) }
    func next() {
        guard index + 1 < lines.count else {
            stop(reset: false)
            state = .finished
            return
        }
        move(to: index + 1)
    }

    private func move(to target: Int) {
        guard enabled, !transitioning, lines.indices.contains(target) else { return }
        speech.stop()
        wait?.cancel()
        index = target
        state = .ready
        play()
    }

    private func speakCurrent() {
        guard let line = current, let activeRoute, activeRoute == HeadphoneRoute.current() else {
            interrupt("Headphones unavailable. Press Play to resume.")
            return
        }
        state = .speaking
        speech.speak(line, voice: voice, speed: speed, on: activeRoute) { [weak self] success in
            guard let self, state == .speaking else { return }
            if success {
                state = .waiting
                scheduleNext()
            } else {
                interrupt("Audio stopped or the voice/output was unavailable. Check headphones and press Play.")
            }
        }
    }

    private func scheduleNext() {
        wait?.cancel()
        wait = nil
        guard mode == .auto, state == .waiting, let line = current else { return }
        wait = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(AudioPromptScript.repeatDelay(for: line, multiplier: self?.gap ?? 1)))
            guard !Task.isCancelled, let self, state == .waiting else { return }
            next()
        }
    }
}
