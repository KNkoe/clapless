import XCTest
@testable import ClaplessKit

final class AudioPromptScriptTests: XCTestCase {
    func testHeadphoneModelRecognitionDoesNotTrustSpeakerBrands() {
        XCTAssertTrue(AudioPromptScript.isHeadphoneName("soundcore R50i"))
        XCTAssertTrue(AudioPromptScript.isHeadphoneName("Soundcore R50i NC"))
        XCTAssertTrue(AudioPromptScript.isHeadphoneName("AirPods Pro"))
        XCTAssertTrue(AudioPromptScript.isHeadphoneName("External Headphones"))
        XCTAssertFalse(AudioPromptScript.isHeadphoneName("soundcore Motion+"))
        XCTAssertFalse(AudioPromptScript.isHeadphoneName("MacBook Pro Speakers"))
        XCTAssertFalse(AudioPromptScript.isHeadphoneName("Bluetooth audio"))
    }

    func testFontSizeLimits() {
        XCTAssertEqual(AudioPromptScript.fontSize(8), 12)
        XCTAssertEqual(AudioPromptScript.fontSize(28), 28)
        XCTAssertEqual(AudioPromptScript.fontSize(100), 72)
        XCTAssertEqual(AudioPromptScript.fontSize(.nan), 16)
    }

    func testEmptyAndWhitespaceAreNotCues() {
        XCTAssertEqual(AudioPromptScript.split(" \n\t\r\n "), [])
        XCTAssertEqual(AudioPromptScript.edited(" \n\t "), [])
    }

    func testSentencesAndExplicitLineBoundaries() {
        XCTAssertEqual(AudioPromptScript.split("Hello there. How are you?\nKeep going!"),
                       ["Hello there.", "How are you?", "Keep going!"])
        XCTAssertEqual(AudioPromptScript.edited("One. Two.\nThree."), ["One. Two.", "Three."])
    }

    func testLongLinesAreShortenedWithoutLosingWords() {
        let text = (1...70).map { "word\($0)" }.joined(separator: " ")
        let cues = AudioPromptScript.split(text)
        XCTAssertGreaterThan(cues.count, 1)
        XCTAssertTrue(cues.allSatisfy { $0.count <= AudioPromptScript.maxCharacters &&
            $0.split(whereSeparator: \.isWhitespace).count <= AudioPromptScript.maxWords })
        XCTAssertEqual(cues.joined(separator: " "), text)
    }

    func testVeryLongTokenAndUnicode() {
        let text = String(repeating: "é", count: 400)
        let cues = AudioPromptScript.edited(text)
        XCTAssertEqual(cues.joined(), text)
        XCTAssertTrue(cues.allSatisfy { $0.count <= AudioPromptScript.maxCharacters })
    }

    func testAutoPauseScalesAndClamps() {
        let short = AudioPromptScript.repeatDelay(for: "Hello", multiplier: 1)
        let longer = AudioPromptScript.repeatDelay(for: "Here are several more words to say", multiplier: 1)
        XCTAssertGreaterThan(longer, short)
        XCTAssertEqual(AudioPromptScript.repeatDelay(for: "Hello", multiplier: 2), short * 2)
        XCTAssertEqual(AudioPromptScript.repeatDelay(for: "Hello", multiplier: 0), short * 0.5)
        XCTAssertEqual(AudioPromptScript.repeatDelay(for: "Hello", multiplier: .nan), short)
    }
}
