import XCTest
@testable import ClaplessKit

final class PositionRulesTests: XCTestCase {
    let target = ShotPosition.standard
    let ideal = FaceReading(eyeX: 0.5, eyeY: 0.34, width: 0.32)
    func problems(_ face: FaceReading, _ tilt: Tilt? = nil, share: Double = 1) -> [PositionTip] {
        PositionRules.problems(face: face, tilt: tilt, target: target, share: share)
    }

    func testOrderAndDirections() {
        XCTAssertEqual(target, ShotPosition(eyeX: 0.5, eyeY: 0.34, faceWidth: 0.32, roll: 0, pitch: 0))
        XCTAssertEqual(problems(ideal, Tilt(roll: 0, pitch: 0)), [])
        XCTAssertEqual(problems(FaceReading(eyeX: 0.3, eyeY: 0.5, width: 0.2), Tilt(roll: 10, pitch: 10)),
                       [.leaning, .aimLower, .comeCloser, .moveRight, .lowerPhone])
        XCTAssertEqual(problems(FaceReading(eyeX: 0.7, eyeY: 0.2, width: 0.45), Tilt(roll: 0, pitch: -10)),
                       [.aimHigher, .moveBack, .moveLeft, .raisePhone])
    }

    func testToleranceEdges() {
        XCTAssertEqual(problems(ideal, Tilt(roll: -1.9, pitch: 4.9)), [])
        XCTAssertEqual(problems(ideal, Tilt(roll: -2.1, pitch: 0)), [.leaning])
        let slightlyLeft = FaceReading(eyeX: 0.46, eyeY: 0.34, width: 0.32)
        XCTAssertEqual(problems(slightlyLeft), [])
        XCTAssertEqual(problems(slightlyLeft, share: 0.7), [.moveRight])
        XCTAssertEqual(problems(FaceReading(eyeX: 0.44, eyeY: 0.34, width: 0.32)), [.moveRight])
    }

    func testTexts() {
        XCTAssertEqual(PositionTip.allCases.map(\.text), [
            "Can't see your face", "Phone is leaning: straighten it", "Aim the camera a bit lower",
            "Aim the camera a bit higher", "Move closer", "Move back", "Move to your right",
            "Move to your left", "Lower the phone a little", "Raise the phone a little"])
    }

    func testVisionCoordinatesAreMirroredAndFlipped() {
        let box = CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.2)
        let seen = FaceReading(visionBox: box, eyes: CGPoint(x: 0.35, y: 0.65))
        XCTAssertEqual(seen.eyeX, 0.65, accuracy: 1e-9)
        XCTAssertEqual(seen.eyeY, 0.35, accuracy: 1e-9)
        XCTAssertEqual(seen.width, 0.3, accuracy: 1e-9)
        // Without eyes they are taken to sit 60% up the face box, in its middle.
        let guessed = FaceReading(visionBox: box, eyes: nil)
        XCTAssertEqual(guessed.eyeX, 0.65, accuracy: 1e-9)
        XCTAssertEqual(guessed.eyeY, 0.38, accuracy: 1e-9)
        XCTAssertEqual(FaceReading.largest([CGRect(x: 0, y: 0, width: 0.1, height: 0.1), box]), 1)
        XCTAssertNil(FaceReading.largest([]))
    }

    func testDamagedSavedPositionIsIgnored() throws {
        let good = ShotPosition(eyeX: 0.4, eyeY: 0.3, faceWidth: 0.25, roll: 1, pitch: -4)
        XCTAssertEqual(ShotPosition.decode(try JSONEncoder().encode(good)), good)
        XCTAssertNil(ShotPosition.decode(nil))
        XCTAssertNil(ShotPosition.decode(Data("nonsense".utf8)))
        XCTAssertNil(ShotPosition.decode(Data(#"{"eyeX":0.5}"#.utf8)))
        var bad = good; bad.eyeX = 1.4
        XCTAssertNil(ShotPosition.decode(try JSONEncoder().encode(bad)))
        bad = good; bad.faceWidth = 0
        XCTAssertNil(ShotPosition.decode(try JSONEncoder().encode(bad)))
    }
}

final class PositionCoachTests: XCTestCase {
    let target = ShotPosition.standard
    let ideal = FaceReading(eyeX: 0.5, eyeY: 0.34, width: 0.32)
    func face(x: Double) -> FaceReading { FaceReading(eyeX: x, eyeY: 0.34, width: 0.32) }

    func testTipAppearsAfterASecondAndClearsOnlyWellInside() {
        var coach = PositionCoach()
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 0), .good)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 1), .good)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 1.9), .good)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 2.0), .tip(.moveRight))
        XCTAssertEqual(coach.update(face: face(x: 0.46), tilt: nil, target: target, at: 2.1), .tip(.moveRight))
        XCTAssertEqual(coach.update(face: face(x: 0.48), tilt: nil, target: target, at: 2.2), .good)
    }

    func testBriefLossOfFaceHoldsTheVerdict() {
        var coach = PositionCoach()
        coach.update(face: ideal, tilt: nil, target: target, at: 0)
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 0.5), .good)
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 2.4), .good)
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 2.5), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 2.6), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 3.2), .good)
    }

    /// In dim light the face is found only now and then: that must not blink between two answers.
    func testPatchyFaceDoesNotBlinkBetweenNoFaceAndGood() {
        var coach = PositionCoach()
        coach.update(face: nil, tilt: nil, target: target, at: 0)
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 2), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 2.1), .tip(.noFace))
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 2.2), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 4), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 4.2), .tip(.noFace))
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 4.6), .good)
        // Back for good but in the wrong place: quiet until that has lasted, then the tip.
        coach.update(face: nil, tilt: nil, target: target, at: 10)
        coach.update(face: nil, tilt: nil, target: target, at: 12)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 13), .tip(.noFace))
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 13.6), .waiting)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 14.1), .tip(.moveRight))
    }

    func testHigherPriorityTipTakesOverAndSolvedOnesGoAtOnce() {
        var coach = PositionCoach()
        coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 0)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 1), .tip(.moveRight))
        let leaning = Tilt(roll: 8, pitch: 0)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: leaning, target: target, at: 1.5), .tip(.moveRight))
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: leaning, target: target, at: 2.5), .tip(.leaning))
        // Tilt data gone: its tip goes with it, the face tip carries on.
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 2.6), .tip(.moveRight))
    }

    func testResetForgetsEverything() {
        var coach = PositionCoach()
        coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 0)
        coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 1)
        coach.reset()
        XCTAssertEqual(coach.verdict, .waiting)
        XCTAssertEqual(coach.update(face: face(x: 0.3), tilt: nil, target: target, at: 60), .waiting)
        XCTAssertEqual(coach.update(face: nil, tilt: nil, target: target, at: 60.1), .waiting)
    }

    func testSavingTakesTheMedianOverASecond() {
        var sampler = PositionSampler(startedAt: 10)
        for (offset, x) in [(0.1, 0.40), (0.3, 0.41), (0.5, 0.90), (0.7, 0.42)] {
            XCTAssertEqual(sampler.add(face: face(x: x), tilt: Tilt(roll: 1, pitch: -3), at: 10 + offset), .collecting)
        }
        guard case .saved(let saved) = sampler.add(face: face(x: 0.43), tilt: Tilt(roll: 1, pitch: -3), at: 11)
        else { return XCTFail("not saved") }
        XCTAssertEqual(saved, ShotPosition(eyeX: 0.42, eyeY: 0.34, faceWidth: 0.32, roll: 1, pitch: -3))
    }

    func testSavingWithoutTiltKeepsLevelAndWithoutAFaceFails() {
        var sampler = PositionSampler(startedAt: 0)
        for time in [0.1, 0.2, 0.3, 0.4] { _ = sampler.add(face: ideal, tilt: nil, at: time) }
        XCTAssertEqual(sampler.add(face: ideal, tilt: nil, at: 1), .saved(.standard))
        var empty = PositionSampler(startedAt: 0)
        XCTAssertEqual(empty.add(face: nil, tilt: nil, at: 2.9), .collecting)
        XCTAssertEqual(empty.add(face: nil, tilt: nil, at: 3), .failed)
    }

    func testOldTiltIsNoTilt() {
        var latest = LatestTilt()
        XCTAssertNil(latest.value(at: 0))
        latest.set(Tilt(roll: 3, pitch: 0), at: 10)
        XCTAssertEqual(latest.value(at: 12), Tilt(roll: 3, pitch: 0))
        XCTAssertNil(latest.value(at: 12.1))
        latest.set(Tilt(roll: 3, pitch: 0), at: 20)
        latest.clear()
        XCTAssertNil(latest.value(at: 20))
    }
}

final class TiltTests: XCTestCase {
    let s = sin(10 * Double.pi / 180), c = cos(10 * Double.pi / 180)
    func tilt(_ x: Double, _ y: Double, _ z: Double, _ lens: Lens) -> Tilt {
        Tilt(gravityX: x, gravityY: y, gravityZ: z, lens: lens)
    }

    func testUprightIsLevelOnBothCameras() {
        for lens in [Lens.back, .front] {
            XCTAssertEqual(tilt(0, -1, 0, lens).roll, 0, accuracy: 1e-6)
            XCTAssertEqual(tilt(0, -1, 0, lens).pitch, 0, accuracy: 1e-6)
        }
    }

    func testRollAndPitchSigns() {
        XCTAssertEqual(tilt(s, -c, 0, .back).roll, 10, accuracy: 1e-6)
        XCTAssertEqual(tilt(s, -c, 0, .front).roll, -10, accuracy: 1e-6)
        XCTAssertEqual(tilt(0, -c, s, .back).pitch, 10, accuracy: 1e-6)
        XCTAssertEqual(tilt(0, -c, s, .front).pitch, -10, accuracy: 1e-6)
    }

    func testPhoneLyingFlatDoesNotReadAsLeaning() {
        let flat = tilt(0.02, 0.01, -1, .back)
        XCTAssertEqual(flat.roll, 0)
        XCTAssertEqual(flat.pitch, -90, accuracy: 2)
    }

    func testTiltMessageRoundTrip() throws {
        let message = PhoneMessage.tilt(roll: 1.5, pitch: -3)
        XCTAssertEqual(try Coding.decoder.decode(PhoneMessage.self, from: Coding.encoder.encode(message)), message)
    }
}
