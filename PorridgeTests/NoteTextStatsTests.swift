import XCTest
@testable import Porridge

/// Words, characters and reading time on the text a reader sees (`NoteTextStats`).
final class NoteTextStatsTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testEmpty() {
        let stats = NoteTextStats(markdown: "")
        XCTAssertEqual(stats, NoteTextStats())
        XCTAssertNil(stats.readingTime)
        XCTAssertEqual(stats.summary(locale: english), "0 words · 0 characters")
        XCTAssertEqual(NoteTextStats(markdown: "\n\n- \n# \n").words, 0, "marks alone are no text")
    }

    func testMarkdownMarksDoNotCount() {
        let stats = NoteTextStats(markdown: "# Title\n\nSome **bold** and *italic* text.\n\n- item one\n- [x] done\n> quote ~~old~~ ==hi== `code`")
        XCTAssertEqual(NoteTextStats.readableLines("# Title\n\n- [x] done\n1) first\n>> deep"), ["Title", "done", "first", "deep"])
        XCTAssertEqual(stats.words, 13)
        XCTAssertEqual(stats.characters, 60)
        XCTAssertEqual(stats.charactersWithoutSpaces, 52)
        XCTAssertEqual(NoteTextStats(markdown: "#tag and #other").words, 3, "a tag is a word, not a heading")
    }

    func testLinksCountTheirTextNotTheirAddress() {
        let stats = NoteTextStats(markdown: "Read [the docs](https://example.com/a/very/long/path \"Title\") now")
        XCTAssertEqual(stats.words, 4)
        XCTAssertEqual(stats.characters, "Read the docs now".count)
    }

    func testTablesCountTheirCells() {
        let stats = NoteTextStats(markdown: "| Name | Age |\n| --- | --- |\n| **Ann** | 30 |")
        XCTAssertEqual(NoteTextStats.readableLines("| Name | Age |\n| --- | --- |\n| **Ann** | 30 |"), ["Name Age", "Ann 30"])
        XCTAssertEqual(stats.words, 4)
        XCTAssertEqual(stats.charactersWithoutSpaces, 12)
    }

    func testCodeCountsItsLinesNotItsFences() {
        XCTAssertEqual(NoteTextStats.readableLines("```swift\n# not a heading\nlet x = 1\n```\nafter"), ["# not a heading", "let x = 1", "after"])
        let stats = NoteTextStats(markdown: "```swift\nlet x = 1\n```")
        XCTAssertEqual(stats.words, 3)
        XCTAssertEqual(stats.characters, 9)
    }

    func testDividersImagesAndSetextUnderlines() {
        XCTAssertEqual(NoteTextStats(markdown: "a\n\n---\n\n![Image](attachment:x.png)\n\nb").words, 2)
        XCTAssertEqual(NoteTextStats(markdown: "Title\n===\n\nText").words, 2)
    }

    func testEmojiAndCJK() {
        let emoji = NoteTextStats(markdown: "👍🏽 ok 👨‍👩‍👧")
        XCTAssertEqual(emoji.characters, 6, "an emoji is one character")
        XCTAssertEqual(emoji.charactersWithoutSpaces, 4)
        XCTAssertGreaterThanOrEqual(emoji.words, 1)
        let chinese = NoteTextStats(markdown: "我喜欢编程")
        XCTAssertEqual(chinese.characters, 5)
        XCTAssertGreaterThan(chinese.words, 1, "CJK words are found without spaces")
        XCTAssertEqual(NoteTextStats(markdown: "Grüße, café — naïve").words, 3)
    }

    func testReadingTimeAndSummary() {
        XCTAssertEqual(NoteTextStats(words: 1234, characters: 7890, charactersWithoutSpaces: 6543).summary(locale: english),
                       "1,234 words · 7,890 characters · 6 min read")
        XCTAssertEqual(NoteTextStats(words: 1234, characters: 7890, charactersWithoutSpaces: 6543).withoutSpaces(locale: english), "6,543 without spaces")
        XCTAssertEqual(NoteTextStats(words: 1, characters: 1).summary(locale: english), "1 word · 1 character · <1 min read")
        XCTAssertEqual(NoteTextStats(words: 100).readingTime, "<1 min read")
        XCTAssertEqual(NoteTextStats(words: 110).readingTime, "1 min read")
        XCTAssertEqual(NoteTextStats(words: 220).readingTime, "1 min read")
        XCTAssertEqual(NoteTextStats(words: 660).minutes, 3)
    }
}
