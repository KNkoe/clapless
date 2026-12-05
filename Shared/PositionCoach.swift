import Foundation

/// What to tell the person about their position right now.
enum PositionVerdict: Equatable {
    case waiting                // not sure yet: say nothing
    case good
    case tip(PositionTip)
}

/// Turns a stream of readings into one steady verdict: a problem has to last before it is mentioned,
/// and one that is mentioned has to be clearly put right before it goes. Times are in seconds.
struct PositionCoach {
    static let faceGrace = 2.0     // a hand passing the face is not worth a word
    static let settle = 1.0
    static let faceReturn = 0.5    // unbroken sight of a face before "can't see" is taken back

    private(set) var verdict = PositionVerdict.waiting
    private var faceGoneAt: Double?
    private var faceBackAt: Double?
    private var failingSince: [PositionTip: Double] = [:]

    @discardableResult
    mutating func update(face: FaceReading?, tilt: Tilt?, target: ShotPosition, at time: Double) -> PositionVerdict {
        guard let face else {
            faceBackAt = nil
            let since = faceGoneAt ?? time
            faceGoneAt = since
            if time - since >= Self.faceGrace {
                failingSince = [:]
                verdict = .tip(.noFace)
            }
            return verdict
        }
        faceGoneAt = nil
        var failing = PositionRules.problems(face: face, tilt: tilt, target: target)
        if case .tip(let shown) = verdict, !failing.contains(shown),
           PositionRules.problems(face: face, tilt: tilt, target: target, share: PositionRules.clearShare).contains(shown) {
            failing = PositionTip.allCases.filter { $0 == shown || failing.contains($0) }
        }
        failingSince = Dictionary(uniqueKeysWithValues: failing.map { ($0, failingSince[$0] ?? time) })
        if verdict == .tip(.noFace) {
            let since = faceBackAt ?? time
            faceBackAt = since
            if time - since < Self.faceReturn { return verdict }
        }
        if let first = failing.first(where: { time - (failingSince[$0] ?? time) >= Self.settle }) {
            verdict = .tip(first)
        } else if failing.isEmpty {
            verdict = .good
        } else if verdict != .good {
            verdict = .waiting
        }
        return verdict
    }

    mutating func reset() { self = PositionCoach() }
}

/// Collects about a second of the shot, so one odd frame cannot spoil a saved position.
struct PositionSampler {
    static let span = 1.0
    static let patience = 3.0
    static let needed = 4          // pictures with a face in them

    enum Outcome: Equatable { case collecting, saved(ShotPosition), failed }

    private let startedAt: Double
    private var faces: [FaceReading] = []
    private var tilts: [Tilt] = []

    init(startedAt: Double) { self.startedAt = startedAt }

    mutating func add(face: FaceReading?, tilt: Tilt?, at time: Double) -> Outcome {
        if let face {
            faces.append(face)
            if let tilt { tilts.append(tilt) }
        }
        let age = time - startedAt
        guard age >= Self.span, faces.count >= Self.needed else { return age >= Self.patience ? .failed : .collecting }
        // Without a tilt from the phone, the position keeps wanting it level and looking straight ahead.
        let position = ShotPosition(eyeX: Self.median(faces.map(\.eyeX)), eyeY: Self.median(faces.map(\.eyeY)),
                                    faceWidth: Self.median(faces.map(\.width)),
                                    roll: tilts.isEmpty ? ShotPosition.standard.roll : Self.median(tilts.map(\.roll)),
                                    pitch: tilts.isEmpty ? ShotPosition.standard.pitch : Self.median(tilts.map(\.pitch)))
        return position.isUsable ? .saved(position) : .failed
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }
}

/// The phone's last word on how it is held. Once it goes quiet, nothing is claimed about tilt.
struct LatestTilt {
    static let keeps = 2.0

    private var latest: (tilt: Tilt, at: Double)?

    mutating func set(_ tilt: Tilt, at time: Double) { latest = (tilt, time) }

    func value(at time: Double) -> Tilt? {
        guard let latest, time - latest.at <= Self.keeps else { return nil }
        return latest.tilt
    }

    mutating func clear() { latest = nil }
}
