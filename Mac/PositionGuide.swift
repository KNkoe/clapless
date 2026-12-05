import Foundation

/// The framing guide: whether it is on, which position is wanted, and what to say about the shot now.
@MainActor
final class PositionGuide: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var usingCustom: Bool
    @Published private(set) var custom: ShotPosition?
    @Published private(set) var verdict = PositionVerdict.waiting
    @Published private(set) var tilt: Tilt?
    @Published private(set) var live = false         // a live picture, and nothing recording or covering it
    @Published private(set) var faceSeen = false
    @Published private(set) var saving = false
    @Published private(set) var note: String?        // how the last save went, for a moment
    @Published private(set) var phoneSendsTilt = true

    private let defaults: UserDefaults
    private let finder = FaceFinder()
    private var coach = PositionCoach()
    private var sampler: PositionSampler?
    private var latest = LatestTilt()
    private var round = 0              // answers about pictures from before the last reset are ignored
    private var noteUntil = 0.0

    private enum Key {
        static let on = "guide.on"
        static let mine = "guide.mine"
        static let position = "guide.position"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = ShotPosition.decode(defaults.data(forKey: Key.position))
        enabled = defaults.object(forKey: Key.on) as? Bool ?? true
        custom = saved
        usingCustom = saved != nil && defaults.bool(forKey: Key.mine)
    }

    var showing: Bool { enabled && live }
    var target: ShotPosition { usingCustom ? custom ?? .standard : .standard }
    var canSave: Bool { showing && faceSeen && !saving }

    var summary: [String: Any] {
        var advice: String?
        if showing {
            switch verdict {
            case .waiting: break
            case .good: advice = "good"
            case .tip(let tip): advice = tip.text
            }
        }
        return ["guide": enabled, "target": usingCustom ? "mine" : "default",
                "advice": advice.map { $0 as Any } ?? NSNull()]
    }

    func toggle() {
        let was = showing
        enabled.toggle()
        defaults.set(enabled, forKey: Key.on)
        if was, !showing { reset() }
    }

    func use(custom wanted: Bool) {
        let mine = wanted && custom != nil
        guard mine != usingCustom else { return }
        usingCustom = mine
        defaults.set(mine, forKey: Key.mine)
        forgetVerdict()
    }

    func savePosition() {
        guard canSave else { return }
        sampler = PositionSampler(startedAt: HostClock.now)
        saving = true
        note = nil
    }

    func preview(_ jpeg: Data) {
        guard showing else { return }
        let asked = round
        finder.find(in: jpeg) { [weak self] face in self?.saw(face, round: asked) }
    }

    func received(_ new: Tilt) {
        latest.set(new, at: HostClock.now)
        if showing, tilt != new { tilt = new }
    }

    func tick(live now: Bool, phoneSendsTilt sends: Bool) {
        let was = showing
        if live != now { live = now }
        if phoneSendsTilt != sends { phoneSendsTilt = sends }
        if was, !showing { reset() }
        let time = HostClock.now
        if note != nil, time >= noteUntil { note = nil }
        guard showing else { return }
        let fresh = latest.value(at: time)
        if tilt != fresh { tilt = fresh }
        collect(nil, at: time)           // so a save with no pictures coming in still gives up
    }

    private func saw(_ face: FaceReading?, round asked: Int) {
        guard asked == round, showing else { return }
        let time = HostClock.now
        if faceSeen != (face != nil) { faceSeen = face != nil }
        let new = coach.update(face: face, tilt: latest.value(at: time), target: target, at: time)
        if verdict != new { verdict = new }
        collect(face, at: time)
    }

    private func collect(_ face: FaceReading?, at time: Double) {
        guard var running = sampler else { return }
        switch running.add(face: face, tilt: latest.value(at: time), at: time) {
        case .collecting:
            sampler = running
        case .saved(let position):
            custom = position
            usingCustom = true
            defaults.set(try? JSONEncoder().encode(position), forKey: Key.position)
            defaults.set(true, forKey: Key.mine)
            forgetVerdict()
            finishSaving("Position saved", at: time)
        case .failed:
            finishSaving("Couldn't save: keep your face in view", at: time)
        }
    }

    private func finishSaving(_ text: String, at time: Double) {
        sampler = nil
        saving = false
        note = text
        noteUntil = time + 2.5
    }

    private func forgetVerdict() {
        coach.reset()
        verdict = .waiting
    }

    /// The picture went away or the guide was put away: nothing said or half done may linger.
    private func reset() {
        round += 1
        forgetVerdict()
        sampler = nil
        saving = false
        faceSeen = false
        tilt = nil
        latest.clear()
    }
}
