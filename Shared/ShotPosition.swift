import CoreGraphics
import Foundation

/// The face in the live picture, measured on the picture as it is shown: mirrored, `x` from the left
/// and `y` from the top, each 0...1. `width` is the share of the frame's width.
struct FaceReading: Equatable {
    var eyeX: Double
    var eyeY: Double
    var width: Double

    init(eyeX: Double, eyeY: Double, width: Double) {
        self.eyeX = eyeX
        self.eyeY = eyeY
        self.width = width
    }

    /// Vision's normalized image coordinates: unmirrored, origin bottom left. `eyes` is the midpoint
    /// between them; without it they are taken to sit 60% up the face box, in its middle.
    init(visionBox box: CGRect, eyes: CGPoint?) {
        let eyes = eyes ?? CGPoint(x: box.midX, y: box.minY + box.height * 0.6)
        self.init(eyeX: 1 - Double(eyes.x), eyeY: 1 - Double(eyes.y), width: Double(box.width))
    }

    /// With several faces in the picture, the largest one counts.
    static func largest(_ boxes: [CGRect]) -> Int? {
        boxes.indices.max { boxes[$0].width * boxes[$0].height < boxes[$1].width * boxes[$1].height }
    }
}

/// How the iPhone is held, in degrees. `roll` is how far real vertical appears turned clockwise in
/// the mirrored preview; `pitch` is positive when the camera in use is aimed upwards.
struct Tilt: Equatable {
    var roll: Double
    var pitch: Double
}

extension Tilt {
    /// From gravity in the phone's own axes: x to the right of the screen, y to the top of the phone,
    /// z out of the screen. The back camera looks along -z and the front one along +z.
    init(gravityX x: Double, gravityY y: Double, gravityZ z: Double, lens: Lens) {
        let length = (x * x + y * y + z * z).squareRoot()
        guard length > 0 else {
            self.init(roll: 0, pitch: 0)
            return
        }
        let back = lens == .back
        let aim = max(-1, min(1, (back ? z : -z) / length))
        // Lying nearly flat, which way is "up" in the picture is only noise.
        let flat = (x * x + y * y).squareRoot() / length < 0.2
        self.init(roll: flat ? 0 : atan2(back ? x : -x, -y) * 180 / .pi, pitch: asin(aim) * 180 / .pi)
    }
}

/// Where the face should be, and how the phone should be held.
struct ShotPosition: Codable, Equatable {
    var eyeX: Double
    var eyeY: Double
    var faceWidth: Double
    var roll: Double
    var pitch: Double

    /// Face in the middle, eyes about a third from the top, phone level and looking straight ahead.
    static let standard = ShotPosition(eyeX: 0.5, eyeY: 0.34, faceWidth: 0.32, roll: 0, pitch: 0)

    var isUsable: Bool {
        [eyeX, eyeY, faceWidth, roll, pitch].allSatisfy(\.isFinite)
            && (0...1).contains(eyeX) && (0...1).contains(eyeY) && (0.05...1).contains(faceWidth)
            && (-180...180).contains(roll) && (-90...90).contains(pitch)
    }

    /// A saved position, or nil when what was saved is damaged or makes no sense.
    static func decode(_ data: Data?) -> ShotPosition? {
        guard let data, let found = try? JSONDecoder().decode(ShotPosition.self, from: data), found.isUsable
        else { return nil }
        return found
    }
}

/// What is wrong with the shot, in the order the checks are made.
enum PositionTip: Equatable, CaseIterable {
    case noFace, leaning, aimLower, aimHigher, comeCloser, moveBack, moveRight, moveLeft, lowerPhone, raisePhone

    /// Left and right are the person's own, which is how the mirrored picture reads.
    var text: String {
        switch self {
        case .noFace: return "Can't see your face"
        case .leaning: return "Phone is leaning: straighten it"
        case .aimLower: return "Aim the camera a bit lower"
        case .aimHigher: return "Aim the camera a bit higher"
        case .comeCloser: return "Move closer"
        case .moveBack: return "Move back"
        case .moveRight: return "Move to your right"
        case .moveLeft: return "Move to your left"
        case .lowerPhone: return "Lower the phone a little"
        case .raisePhone: return "Raise the phone a little"
        }
    }
}

enum PositionRules {
    static let rollTolerance = 2.0           // degrees
    static let pitchTolerance = 5.0          // degrees
    static let acrossTolerance = 0.05        // of the frame's width
    static let downTolerance = 0.04          // of the frame's height
    static let sizeTolerance = 0.12          // of the wanted face width
    /// A tip that is showing clears only once the value is inside this much of its tolerance.
    static let clearShare = 0.7

    /// Every failing check, most important first. `share` scales all the tolerances.
    static func problems(face: FaceReading, tilt: Tilt?, target: ShotPosition, share: Double = 1) -> [PositionTip] {
        var out: [PositionTip] = []
        if let tilt {
            if abs(tilt.roll - target.roll) > rollTolerance * share { out.append(.leaning) }
            let aim = tilt.pitch - target.pitch
            if abs(aim) > pitchTolerance * share { out.append(aim > 0 ? .aimLower : .aimHigher) }
        }
        let size = face.width / target.faceWidth - 1
        if abs(size) > sizeTolerance * share { out.append(size < 0 ? .comeCloser : .moveBack) }
        let across = face.eyeX - target.eyeX
        if abs(across) > acrossTolerance * share { out.append(across < 0 ? .moveRight : .moveLeft) }
        // Eyes low in the picture: the phone is high, or aimed high.
        let down = face.eyeY - target.eyeY
        if abs(down) > downTolerance * share { out.append(down > 0 ? .lowerPhone : .raisePhone) }
        return out
    }
}
