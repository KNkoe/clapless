import XCTest
@testable import ClaplessKit

final class PauseTimelineTests: XCTestCase {
    func testRepeatedPausesAndFrozenTime() {
        var timeline = PauseTimeline()
        XCTAssertFalse(timeline.schedule(paused: false, at: 4))
        XCTAssertTrue(timeline.schedule(paused: true, at: 10))
        XCTAssertFalse(timeline.schedule(paused: true, at: 11))
        XCTAssertTrue(timeline.isPaused(at: 12))
        XCTAssertEqual(timeline.compressed(12), 10)
        XCTAssertFalse(timeline.accepts(start: 9.99, duration: 0.02))
        XCTAssertTrue(timeline.schedule(paused: false, at: 15))
        XCTAssertTrue(timeline.accepts(start: 15))
        XCTAssertEqual(timeline.compressed(16), 11)
        XCTAssertTrue(timeline.schedule(paused: true, at: 20))
        XCTAssertTrue(timeline.schedule(paused: false, at: 23))
        XCTAssertEqual(timeline.removed(at: 24), 8)
        XCTAssertEqual(timeline.compressed(24), 16)
    }
    func testPauseProtocolRoundTrip() throws {
        let command = MacMessage.setTakePaused(takeID: "test", sequence: 1, paused: true, atPhoneHostTime: 100)
        XCTAssertEqual(try Coding.decoder.decode(MacMessage.self, from: Coding.encoder.encode(command)), command)
        let ack = PhoneMessage.pauseScheduled(takeID: "test", sequence: 1, accepted: true)
        XCTAssertEqual(try Coding.decoder.decode(PhoneMessage.self, from: Coding.encoder.encode(ack)), ack)
    }
}
