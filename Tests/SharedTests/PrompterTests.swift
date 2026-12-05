import XCTest
@testable import ClaplessKit

/// The teleprompter's reading of scripts and its scroll speed, on made-up text.
final class PrompterTests: XCTestCase {
    private let filming = """
    # How to boil an egg

    Length: 40s

    ## Script

    ### 1. The pot
    SAY: This pot is about to make breakfast.
    It only takes **six** minutes.
    SHOW: the pot on the stove
    VIEW: face

    ### 2. The wait
    LINK: so
    SAY: So I put the egg in.

    Then I wait for the water.
    VIEW: split
    Not spoken: a note about the shot.

    ## Cue card

    1. Pot, breakfast, six minutes
    2. Egg in, then *wait*

    ## Facts

    - Water boils at 100 degrees at sea level.
    """

    func testOnlyTheSpokenWordsAreShown() {
        let script = PrompterScript(filming)
        XCTAssertTrue(script.spokenOnly)
        XCTAssertEqual(script.full, ["This pot is about to make breakfast. It only takes six minutes.",
                                     "So I put the egg in.", "Then I wait for the water."])
    }

    func testEverySpokenPartEndsAtTheNextMarker() {
        for end in ["SHOW: a pan", "VIEW: face", "LINK: but", "## Notes", "###### Small"] {
            let script = PrompterScript("SAY: Hello there.\nStill spoken.\n\(end)\nNever spoken.")
            XCTAssertEqual(script.full, ["Hello there. Still spoken."], end)
        }
    }

    func testSayMayStartOnItsOwnLineOrBeBold() {
        XCTAssertEqual(PrompterScript("SAY:\nOn the next line.\nVIEW: face").full, ["On the next line."])
        XCTAssertEqual(PrompterScript("**SAY:** Bold marker.\n**SHOW:** a cup").full, ["Bold marker."])
        XCTAssertEqual(PrompterScript("SAY: One.\nSAY: Two.").full, ["One.", "Two."])
        // The word in a sentence is not a marker.
        XCTAssertFalse(PrompterScript("What I SAY: matters less than what I do.").spokenOnly)
    }

    func testCueCardIsItsOwnVersion() {
        XCTAssertEqual(PrompterScript(filming).cueCard, ["1. Pot, breakfast, six minutes", "2. Egg in, then wait"])
        XCTAssertNil(PrompterScript("# Title\nWords.").cueCard)
        XCTAssertNil(PrompterScript("## Cue card\n\n## Next\nWords.").cueCard)
    }

    func testAnOrdinaryFileIsShownWholeWithoutMarkdown() {
        let script = PrompterScript("""
        ---
        title: Plants
        ---
        # Watering

        > Give **ferns** more water than
        _cacti_, and ~~never~~ [read the label](https://example.com/a_(b)).
        <!-- a private note
        over two lines -->

        - [x] Fill the `watering_can`
        - Pour slowly
          at the roots

        ---

        | Plant | Days |
        |-------|-----:|
        | Fern  | 2    |

        ```
        2 * 3 * 4 = 24
        ```
        ![a fern](fern.png) costs 5 * 2 coins\\* per_leaf_count.
        """)
        XCTAssertFalse(script.spokenOnly)
        XCTAssertEqual(script.full, [
            "Watering",
            "Give ferns more water than cacti, and never read the label.",
            "Fill the watering_can",
            "Pour slowly at the roots",
            "Plant · Days",
            "Fern · 2",
            "2 * 3 * 4 = 24",
            "a fern costs 5 * 2 coins* per_leaf_count.",
        ])
    }

    func testPlainTextKeepsItsLines() {
        let script = PrompterScript("First line\r\nSecond line\r\n\r\nThird line\r\n", keepLines: true)
        XCTAssertEqual(script.full, ["First line\nSecond line", "Third line"])
    }

    func testNothingToRead() {
        XCTAssertTrue(PrompterScript("").isEmpty)
        XCTAssertTrue(PrompterScript("\n---\n<!-- nothing -->\n").isEmpty)
    }

    func testWordsToBeRead() {
        XCTAssertEqual(PrompterScript.words(in: ["1. Egg in, then wait", "Six - or seven - minutes."]), 8)
        XCTAssertEqual(PrompterScript.words(in: ["100 degrees\nat sea level", "—"]), 5)
    }

    func testSpeedMatchesWordsAMinute() {
        // 280 words at 140 a minute is two minutes; 1200 points of text must pass in that time.
        let speed = PrompterPace.pointsPerSecond(textHeight: 1200, words: 280, wordsPerMinute: 140)
        XCTAssertEqual(speed, 10, accuracy: 0.0001)
        XCTAssertEqual(PrompterPace.pointsPerSecond(textHeight: 1200, words: 280, wordsPerMinute: 280), 20,
                       accuracy: 0.0001)
        XCTAssertEqual(PrompterPace.pointsPerSecond(textHeight: 1200, words: 0, wordsPerMinute: 140), 0)
        XCTAssertEqual(PrompterPace.pointsPerSecond(textHeight: 0, words: 10, wordsPerMinute: 140), 0)
    }

    func testScrollingStopsAtTheEnd() {
        var now = PrompterPace.advance(0, seconds: 2, pointsPerSecond: 10, end: 50)
        XCTAssertEqual(now.position, 20)
        XCTAssertFalse(now.finished)
        now = PrompterPace.advance(now.position, seconds: 4, pointsPerSecond: 10, end: 50)
        XCTAssertEqual(now.position, 50)
        XCTAssertTrue(now.finished)
        XCTAssertEqual(PrompterPace.advance(-30, seconds: -1, pointsPerSecond: 10, end: 50).position, 0)
    }

    func testControlsStayInRange() {
        XCTAssertEqual(PrompterPace.speed(10), 60)
        XCTAssertEqual(PrompterPace.speed(900), 300)
        XCTAssertEqual(PrompterPace.speed(PrompterPace.usualSpeed), 140)
        XCTAssertEqual(PrompterPace.size(4), 12)
        XCTAssertEqual(PrompterPace.size(400), 72)
    }
}
