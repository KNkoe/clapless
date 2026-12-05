# Framing Guide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Grid lines and live position tips on the Mac's live picture, with a default and a saved custom position.

**Architecture:** All rules (targets, tolerances, tip order, anti-flicker, saving, tilt maths) are plain code in `Shared/`, tested with `swift test`. The Mac finds the face in the preview JPEG it already receives, using Vision. The iPhone only adds roll and pitch from Core Motion, as a new `PhoneMessage`.

**Tech Stack:** Swift, SwiftUI, Vision, CoreMotion, XCTest. macOS 26, iOS 26.

**Spec:** `docs/superpowers/specs/2026-12-05-framing-guide-design.md`

## Global Constraints

- **No `git commit` and no `git push` unless the user asks.** The tree holds uncommitted teleprompter and pause work in the same files. Never revert, stash or reformat it. Each task ends with a checkpoint instead of a commit.
- **Never run `scripts/mac.sh` or `scripts/phone.sh` without asking first.** `mac.sh` installs over the running app with any argument except `--no-open`. `scripts/clapless` opens the app if it is not running.
- Baseline before Task 1: `swift test` runs 66 tests with 0 failures. The screen-writer test can fail on a loaded Mac; rerun on a quiet one.
- Xcode uses synchronized folders: new files need no project edit. No two Swift files in one target may share a file name.
- `Shared/FramedLink.swift` already has `enum Framing` (wire frames). Do not reuse that name.
- `Clapless.version` stays 2. Both sides ignore messages they cannot decode, and new `PhoneStatus` fields are optional.
- Face processing stays on the Mac. Only numbers are saved, never pictures.
- Nothing from the guide may reach `camera.mov`, the screen recording or the finished video. No guide on the iPhone's screen. Position never blocks recording.
- Look: hairlines, square corners, `Caption`, `Brand` colours and fonts, sizes multiplied by the layout unit `u`.
- Coordinates everywhere: the picture **as shown, mirrored**. `x` 0...1 left to right, `y` 0...1 top to bottom of the 9:16 frame. Left and right in tips are the user's own.
- Exact tip texts: `Can't see your face`, `Phone is leaning: straighten it`, `Aim the camera a bit higher`, `Aim the camera a bit lower`, `Move closer`, `Move back`, `Move to your right`, `Move to your left`, `Lower the phone a little`, `Raise the phone a little`, and the good mark `Position good`.
- Default target: eyes centred (x 0.5), 0.34 from the top, face width 0.32, roll 0, pitch 0.
- Tolerances: roll 2°, pitch 5°, eyes across 0.05, eyes down 0.04, face width 12%. A shown tip clears only inside 70% of its tolerance. No face for 2 s; other tips after 1 s.

## Review Focus

- Phone lying flat or face down before it is mounted: roll must not read as random leaning (Task 2).
- A hand passes in front of the face: tips must not flash or jump to "Can't see your face" at once (Task 1).
- A take starts, the link drops or the picture freezes while a tip shows: no stale tip or half-made save afterwards (Task 1).
- Stored custom position is damaged or out of range, such as after a version change: fall back to default, no crash (Task 1).
- Tilt data stops arriving, or the iPhone app is old: tilt tips disappear, face tips carry on (Task 1).

## Files

| File | Holds |
|---|---|
| `Shared/ShotPosition.swift` (new) | face reading, tilt, target position, tips, rules |
| `Shared/PositionCoach.swift` (new) | anti-flicker, saving a position, tilt freshness |
| `Shared/Messages.swift`, `iOS/TiltSensor.swift` (new), `iOS/PhoneModel.swift` | tilt on the iPhone and the wire |
| `Mac/FaceFinder.swift` (new), `Mac/PositionGuide.swift` (new), `Mac/MacModel.swift`, `Mac/ClaplessMacApp.swift` | the Mac's brain, status, menu |
| `Mac/GuideOverlay.swift` (new), `Mac/GuideControls.swift` (new), `Mac/MainView.swift`, `Mac/Placeholder.swift` | what is seen |
| `Tests/SharedTests/PositionTests.swift` (new) | all tests for the above |

---

### Task 1: Position rules

**Files:**
- Create: `Shared/ShotPosition.swift`, `Shared/PositionCoach.swift`
- Test: `Tests/SharedTests/PositionTests.swift`

**Interfaces (produces):**

```swift
// ShotPosition.swift
struct FaceReading: Equatable {
    var eyeX, eyeY, width: Double                    // mirrored, as shown
    init(eyeX: Double, eyeY: Double, width: Double)
    /// Vision's normalized image coordinates: unmirrored, origin bottom left. `eyes` is the midpoint between them.
    init(visionBox: CGRect, eyes: CGPoint?)
    static func largest(_ boxes: [CGRect]) -> Int?   // by area
}
struct Tilt: Equatable { var roll, pitch: Double }   // degrees; pitch positive = camera aimed up
struct ShotPosition: Codable, Equatable {
    var eyeX, eyeY, faceWidth, roll, pitch: Double
    static let standard: ShotPosition
    var isUsable: Bool                               // finite; eyes 0...1; width 0.05...1; roll ±180; pitch ±90
    static func decode(_ data: Data?) -> ShotPosition?   // nil unless it decodes and isUsable
}
enum PositionTip: Equatable, CaseIterable {
    case noFace, leaning, aimLower, aimHigher, comeCloser, moveBack, moveRight, moveLeft, lowerPhone, raisePhone
    var text: String
}
enum PositionRules {
    /// Every failing check, in the spec's order: roll, pitch, size, across, down. `share` scales all tolerances.
    static func problems(face: FaceReading, tilt: Tilt?, target: ShotPosition, share: Double = 1) -> [PositionTip]
}

// PositionCoach.swift
enum PositionVerdict: Equatable { case waiting, good, tip(PositionTip) }
struct PositionCoach {
    private(set) var verdict: PositionVerdict        // starts .waiting
    @discardableResult
    mutating func update(face: FaceReading?, tilt: Tilt?, target: ShotPosition, at time: Double) -> PositionVerdict
    mutating func reset()
}
struct PositionSampler {
    enum Outcome: Equatable { case collecting, saved(ShotPosition), failed }
    init(startedAt: Double)
    /// Done after 1 s with at least 4 faces (median of each value); failed after 3 s without them.
    mutating func add(face: FaceReading?, tilt: Tilt?, at time: Double) -> Outcome
}
struct LatestTilt {                                  // a tilt older than 2 s is no tilt
    mutating func set(_ tilt: Tilt, at time: Double)
    func value(at time: Double) -> Tilt?
    mutating func clear()
}
```

- [ ] **Step 1: Write the failing tests**

```swift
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
        XCTAssertEqual(coach.update(face: ideal, tilt: nil, target: target, at: 2.6), .good)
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
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter Position`
Expected: build error, `cannot find 'ShotPosition' in scope`.

- [ ] **Step 3: Implement both files**

`ShotPosition.swift` follows the interfaces and Global Constraints. Size check compares `face.width / target.faceWidth` with `1 ± 0.12 * share`. `PositionCoach.update` works like this:

1. No face: remember since when. From 2 s on, forget the pending problems and show `.tip(.noFace)`; before that, keep the verdict.
2. Face: failing = `problems(share: 1)`. If the shown tip is still in `problems(share: 0.7)`, it is failing too. Keep the order of `problems`.
3. Keep a "failing since" time per tip; drop tips that stopped failing.
4. Show the first failing tip that is at least 1 s old. If nothing fails: `.good`. If something fails but none is old enough: keep `.good` if that was showing, otherwise `.waiting`.

- [ ] **Step 4: Run to see them pass**

Run: `swift test --filter Position`, then `swift test`
Expected: PASS, 0 failures, 78 tests in total.

- [ ] **Step 5: Checkpoint** — `git status --short` shows only the three new files beyond what was there before. No commit.

---

### Task 2: Tilt from the iPhone

**Files:**
- Modify: `Shared/ShotPosition.swift`, `Shared/Messages.swift` (`PhoneStatus`, `PhoneMessage`), `iOS/PhoneModel.swift`
- Create: `iOS/TiltSensor.swift`
- Test: `Tests/SharedTests/PositionTests.swift`

**Interfaces:**
- Consumes: `Tilt`, `Lens`.
- Produces:
  - `extension Tilt { init(gravityX: Double, gravityY: Double, gravityZ: Double, lens: Lens) }`
  - `PhoneMessage.tilt(roll: Double, pitch: Double)`
  - `PhoneStatus.tiltSupported: Bool?` (declare as `var tiltSupported: Bool? = nil`, after `paused`)
  - `@MainActor final class TiltSensor { var available: Bool; var onGravity: ((Double, Double, Double) -> Void)?; func set(running: Bool) }`

`roll` is how far real vertical appears turned **clockwise in the mirrored preview**.

- [ ] **Step 1: Write the failing tests** (append to `PositionTests.swift`)

```swift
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
```

- [ ] **Step 2: Run to see them fail** — `swift test --filter TiltTests`; expected: build error.

- [ ] **Step 3: Implement the maths and the message**

With `g` the gravity vector in device axes (x right, y to the top of the phone, z out of the screen) and `n` its length:
- `pitch = asin(clamp((back ? z : -z) / n))` in degrees.
- `roll = atan2(back ? x : -x, -y)` in degrees, but `0` when `hypot(x, y) / n < 0.2` or `n == 0` (pitch is then 0 too).

- [ ] **Step 4: Run to see them pass** — `swift test`; expected: 82 tests, 0 failures.

- [ ] **Step 5: Add `TiltSensor` and wire it into `PhoneModel`**

- `TiltSensor` wraps one `CMMotionManager`, device motion every 0.25 s, delivered on the main queue as `motion.gravity`. `set(running:)` is safe to call repeatedly. `available` is `isDeviceMotionAvailable`.
- `PhoneModel`: `private func updateTilt()` runs the sensor only when `active && macName != nil && !resting && state == .ready`. Call it from `tick()` and `updatePreviewRate()`.
- Stop it explicitly in `close()` and `enterBackground()`, where the timer is invalidated.
- `onGravity` sends `.tilt(roll:pitch:)` built with the current `lens`.
- `PhoneStatus(...)` in `tick()` passes `tiltSupported: tilt.available`.

Device motion from `CMMotionManager` needs no usage-description key. Confirm on the real phone that no permission error appears (Task 6).

- [ ] **Step 6: Build the iPhone app without installing**

Run: `xcodebuild -project Clapless.xcodeproj -scheme ClaplessPhone -configuration Release -destination "generic/platform=iOS" -derivedDataPath build/ios build CODE_SIGNING_ALLOWED=NO -quiet`
Expected: exit status 0.

- [ ] **Step 7: Checkpoint** — `git diff --stat`. No commit.

---

### Task 3: The Mac finds the face and gives a verdict

**Files:**
- Create: `Mac/FaceFinder.swift`, `Mac/PositionGuide.swift`
- Modify: `Mac/MacModel.swift` (`start`, `handle`, `tick`, `summary`), `Mac/ClaplessMacApp.swift` (menu)

**Interfaces:**
- Consumes: everything from Tasks 1 and 2.
- Produces:

```swift
final class FaceFinder {
    /// False, and nothing happens, while the last picture is still being looked at. Answers on the main actor.
    @discardableResult
    func find(in jpeg: Data, then: @escaping @MainActor (FaceReading?) -> Void) -> Bool
}

@MainActor final class PositionGuide: ObservableObject {
    @Published private(set) var enabled: Bool            // UserDefaults "guide.on", true when unset
    @Published private(set) var usingCustom: Bool        // "guide.mine"
    @Published private(set) var custom: ShotPosition?    // "guide.position", JSON, read with ShotPosition.decode
    @Published private(set) var verdict: PositionVerdict
    @Published private(set) var tilt: Tilt?              // fresh only
    @Published private(set) var live: Bool               // a live picture, and nothing recording or covering it
    @Published private(set) var faceSeen: Bool
    @Published private(set) var saving: Bool
    @Published private(set) var note: String?            // gone after 2.5 s
    @Published private(set) var phoneSendsTilt: Bool
    var showing: Bool                                    // enabled && live
    var target: ShotPosition                             // custom when chosen and present, else .standard
    var canSave: Bool                                    // showing && faceSeen && !saving
    var summary: [String: Any]
    func toggle()
    func use(custom: Bool)                               // no custom saved: stays on default
    func savePosition()
    func preview(_ jpeg: Data)
    func received(_ tilt: Tilt)
    func tick(live: Bool, phoneSendsTilt: Bool)
}
```

- [ ] **Step 1: Write `FaceFinder`**

`VNDetectFaceLandmarksRequest` on the JPEG data, on its own `.utility` serial queue. Take the face chosen by `FaceReading.largest`. Eye midpoint is the average of the two eye regions' points; those are relative to the face box, so convert them to image coordinates before `FaceReading(visionBox:eyes:)`. Pass `nil` eyes when either region is missing.

- [ ] **Step 2: Write `PositionGuide`**

- `preview`: only when `showing`. Each answer updates `faceSeen`, feeds the coach with `target` and the fresh tilt, and feeds the sampler if saving.
- `tick`: stores both arguments, refreshes `tilt` from `LatestTilt`, and gives the sampler a nil face so a save can time out.
- Whenever `showing` is false: reset the coach, clear `faceSeen`, the tilt and any save. Ignore face answers that arrive late or from before the last reset.
- Save outcomes: `.saved` stores the position, selects it and sets note `Position saved`; `.failed` sets note `Couldn't save: keep your face in view`.
- Changing target resets the coach.
- `summary`: `["guide": enabled, "target": "default" | "mine", "advice": "good" | tip text | NSNull()]`, advice null unless `showing`.

- [ ] **Step 3: Wire it into `MacModel`**

- `let guide = PositionGuide()`.
- `client.onPreview` also calls `guide.preview(data)`.
- `handle`: `case .tilt(let roll, let pitch): guide.received(Tilt(roll: roll, pitch: pitch))`.
- `tick()`, after the frozen-picture check: `guide.tick(live: linked && preview != nil && phase == .idle && !choosing && pairingPhase == nil, phoneSendsTilt: status?.tiltSupported == true)`.
- `summary()` adds the key `framing` with `guide.summary`.
- Do not add tips to `MacModel.warnings`.

- [ ] **Step 4: Add the menu item** in the `Take` menu: `Show or Hide Position Guide`, ⌘G.

- [ ] **Step 5: Build the Mac app without installing**

Run: `xcodebuild -project Clapless.xcodeproj -scheme ClaplessMac -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath build/mac build -quiet && swift test`
Expected: exit status 0, 82 tests, 0 failures.

- [ ] **Step 6: Checkpoint** — `git diff --stat`. No commit.

---

### Task 4: What is seen in the Mac window

**Files:**
- Create: `Mac/GuideOverlay.swift`, `Mac/GuideControls.swift`
- Modify: `Mac/MainView.swift` (`viewfinder`, top-right tags, `warnings`), `Mac/Placeholder.swift` (`Bust` loses `private`), `Mac/ClaplessMacApp.swift` (pass the guide)

**Interfaces:**
- Consumes: `PositionGuide`, `ShotPosition`, `Tilt`, `PositionVerdict`.
- Produces:
  - `struct GuideOverlay: View { let target: ShotPosition; let level: Tilt? }`
  - `struct GuideControls: View { @ObservedObject var guide: PositionGuide }`
  - `MainView` gains `@ObservedObject var guide: PositionGuide`; the app passes `delegate.model.guide`.

- [ ] **Step 1: Draw `GuideOverlay`** (no hit testing, hidden from accessibility)

- Thirds: two vertical and two horizontal 1 pt lines, `Brand.bone.opacity(0.28)`.
- Eye line: dashed `[3, 4]`, `Brand.bone.opacity(0.45)`, at `target.eyeY`.
- Head outline: `Bust(head: true)`, stroke only, `Brand.bone.opacity(0.4)`. On the 100 × 178 drawing its head is 34 wide with eyes at (50, 61): scale by `target.faceWidth / 0.34` about that point, then move the point to `(target.eyeX, target.eyeY)`.
- When `level` is set: an amber line across the middle half of the picture, turned `level.roll` degrees clockwise, with two short fixed horizontal ticks at its ends for comparison.

- [ ] **Step 2: Draw `GuideControls`**

- `Save position` button, enabled when `guide.canSave`; reads `Saving…` while saving. Help: `Remember this shot as your position`.
- Only once `guide.custom != nil`: a two-part switch `Default` | `Mine`, the active part filled `Brand.bone` with `Brand.ink` text.
- Under them, when present: `guide.note`; and when `!guide.phoneSendsTilt`: `Update Clapless on the iPhone to add tilt tips`.
- Same box style as `torchTag`, `PressStyle`, accessibility labels and the selected trait on the switch.

- [ ] **Step 3: Place them in `MainView`**

Define the guide as visible when `guide.showing && model.phase == .idle && !showTakes`.
- Overlay `GuideOverlay` on the picture, under the corner marks and tags, when visible. `level` is `guide.tilt` only when the verdict is `.tip(.leaning)`.
- A `Guide` / `Guide Off` tag below `torchTag`, shown whenever not recording, calling `guide.toggle()`. Icon `grid`. Filled bone when on, like the light.
- Bottom of the viewfinder, one stack: `GuideControls` (trailing, when visible) above the warnings box.
- Warnings box: the first two `model.warnings` rows and the `+N` count as now, then the position row in its own slot when visible. A tip uses the amber triangle row. The position row is never counted in `+N`. `.waiting` adds nothing.
- `.good` shows a green square with caption `Position good`. With no other warnings it is a small tag that fits its text, bordered `Brand.rule`, not a full-width amber box.

- [ ] **Step 4: Look at it offscreen**

Write a throwaway harness in the scratchpad (not in the repo) that renders `GuideOverlay` over `Brand.ink` at 400 × 711 with `ImageRenderer`, once for `.standard` with `level: nil` and once for a custom target `(0.4, 0.4, 0.25, 0, 0)` with `level: Tilt(roll: 8, pitch: 0)`. Compile it with `swiftc` together with `Shared/Brand.swift`, `Shared/Messages.swift`, `Shared/ShotPosition.swift`, `Mac/Placeholder.swift` and `Mac/GuideOverlay.swift`. Read both PNGs.
Expected: head outline sits on the eye line at the target, scales with face width, and the level line leans clockwise.

- [ ] **Step 5: Build** with the Task 3 Step 5 command. Expected: exit status 0, 82 tests pass.

- [ ] **Step 6: Checkpoint** — `git diff --stat`. No commit.

---

### Task 5: Words about it

**Files:**
- Modify: `README.md`, `scripts/clapless` (the usage text at the top)

- [ ] **Step 1:** Add a short README section, beside the one on filming: what the guide shows, `Save position`, `Default | Mine`, ⌘G, hidden while recording, never in the files, face found on the Mac, tilt needs the updated iPhone app.
- [ ] **Step 2:** Change the `clapless status` line in `scripts/clapless` to `link, camera, microphone, position guide and anything blocking a take`.
- [ ] **Step 3:** Run `python3 -I scripts/clapless help` — it prints the usage text and does not open the app. Expected: the new line is there.
- [ ] **Step 4: Checkpoint** — `git diff --stat`. No commit.

---

### Task 6: Install and check on the real devices

- [ ] **Step 1: Ask the user** for permission to install. Say that `mac.sh` quits and replaces the running app. Wait for a yes.
- [ ] **Step 2:** `scripts/mac.sh`, before updating the iPhone. With the old iPhone app: grid and face tips work, the update-for-tilt line shows, the link stays up.
- [ ] **Step 3:** `scripts/phone.sh`. The update line goes; no motion permission error.
- [ ] **Step 4: Check with the user, on both cameras.** Report each as passed, failed or not tried:
  - Leaning: the tip appears, the level line leans the way that matches the picture, both clear when level.
  - Aim higher and lower, move left and right, closer and back, raise and lower: each word sends the user the right way.
  - Default face size and tolerances feel right. If not, change the values in `Shared/` and their tests.
  - Save position, switch Default | Mine, quit and reopen: both are remembered.
  - Cover the face briefly (no flashing), then longer (`Can't see your face`).
  - `scripts/clapless status` shows `framing`.
  - Record a short take with the screen: guide gone while recording; no trace in `camera.mov` or `screen.mp4`.
- [ ] **Step 5: Heat.** Compare `appProcessorPercent` and `heat` from `scripts/clapless status` after a few idle minutes linked, with the earlier reading of about 8 to 9% whole-phone processor. Say plainly if it was not measured long enough to prove anything.
- [ ] **Step 6:** Report results. Commit only if the user asks.
