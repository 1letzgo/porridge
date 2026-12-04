import XCTest
@testable import Porridge

/// Owner, 2026-12-04: "die zusammenfassung von langen meetings ist zu kurz". The summary of a meeting grows with what
/// was said (`SummaryLength`), a long transcript is read whole, and short meetings keep the summary they had.
@MainActor
final class SummaryLengthTests: XCTestCase {
    private let english = SummaryLanguage(code: "en")
    private let german = SummaryLanguage(code: "de")

    /// Words of a meeting of this many minutes (about 140 a minute).
    private func words(minutes: Int) -> Int { minutes * SummaryLength.wordsPerMinute }

    // MARK: Targets

    func testShortMeetingsKeepTheirSummary() {
        let short = SummaryLength(words: words(minutes: 10))
        XCTAssertTrue(short.isShort)
        XCTAssertEqual(short.summarySentences, 2...4)
        XCTAssertNil(short.keyPoints)
        XCTAssertEqual(SummaryService.localOutputTokens(.qwen3, length: short), 3_000)
        XCTAssertEqual(SummaryService.localOutputTokens(.apple, length: short), 1_500)
        for template in SummaryTemplate.builtIn {
            XCTAssertEqual(SummaryService.systemPrompt(german, template: template, length: short),
                           SummaryService.systemPrompt(german, template: template), "the prompt of today, \(template.id)")
        }
    }

    func testTargetsGrowWithTheMeeting() {
        let quarter = SummaryLength(words: words(minutes: 15))
        XCTAssertFalse(quarter.isShort)
        XCTAssertEqual(quarter.summarySentences, 3...6)
        XCTAssertEqual(quarter.keyPoints, 4...6)

        let hour = SummaryLength(words: words(minutes: 60))
        XCTAssertEqual(hour.summarySentences, 5...8)
        XCTAssertEqual(hour.keyPoints, 14...21)
        XCTAssertEqual(SummaryService.localOutputTokens(.qwen3, length: hour), 4_800)

        let long = SummaryLength(words: words(minutes: 90))
        XCTAssertEqual(long.summarySentences, 7...10)
        XCTAssertEqual(long.keyPoints, 20...30)
        XCTAssertEqual(long.minutes, 90)
        XCTAssertEqual(SummaryService.localOutputTokens(.qwen3, length: long), 5_000, "the cap of the downloaded models")
        XCTAssertEqual(SummaryService.localOutputTokens(.apple, length: long), 1_500, "the Apple model's window")

        // Never shrinks as a meeting gets longer, and stops at its bounds.
        var previous = SummaryLength(words: 0)
        for minutes in stride(from: 0, through: 300, by: 5) {
            let length = SummaryLength(words: words(minutes: minutes))
            XCTAssertGreaterThanOrEqual(length.summarySentences.lowerBound, previous.summarySentences.lowerBound)
            XCTAssertGreaterThanOrEqual(length.keyPoints?.lowerBound ?? 0, previous.keyPoints?.lowerBound ?? 0)
            XCTAssertGreaterThanOrEqual(SummaryService.localOutputTokens(.qwen3, length: length), SummaryService.localOutputTokens(.qwen3, length: previous))
            XCTAssertLessThanOrEqual(length.summarySentences.upperBound, 10)
            XCTAssertLessThanOrEqual(length.keyPoints?.upperBound ?? 0, 30)
            XCTAssertLessThanOrEqual(SummaryService.localOutputTokens(.qwen3, length: length), 5_000)
            previous = length
        }
    }

    func testTheAppleModelGetsLowerTargets() {
        let long = SummaryLength(words: words(minutes: 90), isRoomLimited: true)
        XCTAssertEqual(long.summarySentences, 4...7)
        XCTAssertEqual(long.keyPoints, 8...12)
        XCTAssertTrue(SummaryModel.local(.apple).isRoomLimited)
        XCTAssertFalse(SummaryModel.local(.qwen3).isRoomLimited)
        XCTAssertFalse(SummaryModel.cloud(.anthropic, "claude-haiku-5-5").isRoomLimited)
    }

    func testWordsAreCountedFromTheTranscript() {
        XCTAssertEqual(SummaryLength.wordCount("Anna: Hallo zusammen.\nTom:  Guten   Morgen"), 6)
        XCTAssertEqual(SummaryLength(material: String(repeating: "wort ", count: 2_500)).words, 2_500)
    }

    // MARK: Prompt

    func testLongMeetingPromptAsksForMoreInTheSameSections() {
        let prompt = SummaryService.systemPrompt(german, template: .general, length: SummaryLength(words: words(minutes: 90)))
        XCTAssertTrue(prompt.contains("<7–10 sentences: what the meeting was for"))
        XCTAssertTrue(prompt.contains("<20–30 points in all: every topic of the meeting from beginning to end, in the order it came up"))
        XCTAssertTrue(prompt.contains("about 90 minutes of talk"))
        XCTAssertTrue(prompt.contains("not only its start"))
        // The sections the app reads stay as they are.
        for part in ["TITLE:", "## Zusammenfassung", "## Wichtige Punkte", "## Entscheidungen", "## Aufgaben", "## \(SummaryEvents.heading("de"))", "TAGS:", "– <owner> –"] {
            XCTAssertTrue(prompt.contains(part), part)
        }
        XCTAssertTrue(prompt.contains("Write the whole summary in German"), "the language stays")
    }

    func testLongMeetingWithATemplateKeepsItsSections() throws {
        let template = try XCTUnwrap(SummaryTemplate.builtIn.first { $0.id == "customer" })
        let prompt = SummaryService.systemPrompt(english, template: template, length: SummaryLength(words: words(minutes: 60)))
        XCTAssertTrue(prompt.contains("## <\"Customer Needs\" in English>\n- … (omit if nothing fits; otherwise every point that fits, from the whole meeting)"))
        XCTAssertFalse(prompt.contains("## Key Points"))
        XCTAssertTrue(prompt.contains(template.focus))
        XCTAssertTrue(prompt.contains("about 60 minutes of talk"))
    }

    // MARK: Reading a long transcript in parts

    /// A 90-minute transcript as the downloaded models read it: every line in some part, and the notes of all parts
    /// together fit in the final pass, so it reads them all instead of condensing them once more.
    func testALongTranscriptIsReadWholeAndItsNotesFitTheFinalPass() {
        let lines = (1...1_200).map { "Speaker \($0 % 4): line \($0) of the meeting, with a few more words in it" }
        let transcript = lines.joined(separator: "\n")
        XCTAssertGreaterThan(SummaryLength(material: transcript).words, words(minutes: 90))
        let limit = SummaryService.singlePassLimit(.qwen3)
        let parts = SummaryService.partPrompts(of: transcript, header: "Date: today", size: SummaryService.partSize(.qwen3))
        XCTAssertGreaterThan(parts.count, 5)
        for number in [1, 300, 600, 900, 1_200] {
            XCTAssertTrue(parts.contains { $0.contains("line \(number) of the meeting") }, "line \(number)")
        }
        let tokens = SummaryLength.noteTokens(parts: parts.count, finalLimit: limit)
        XCTAssertLessThanOrEqual(tokens * SummaryLength.charsPerNoteToken * parts.count, limit)
        XCTAssertGreaterThanOrEqual(tokens, SummaryLength.noteTokenRange.lowerBound)
    }

    func testNoteBudgets() {
        XCTAssertEqual(SummaryLength.noteTokens(parts: 1, finalLimit: 14_000), 700, "a few parts keep the notes they had")
        XCTAssertEqual(SummaryLength.noteTokens(parts: 8, finalLimit: 14_000), 583)
        XCTAssertEqual(SummaryLength.noteTokens(parts: 23, finalLimit: 5_000), 250, "never so few that a part loses its tasks")
    }

    /// The Apple model's small window: notes are merged in neighbouring groups until they fit, in order, none lost.
    func testMergingNotesKeepsTheirOrderAndEnds() {
        let limit = SummaryService.singlePassLimit(.apple)
        let size = SummaryService.partSize(.apple)
        var notes = (1...23).map { "note \($0) " + String(repeating: "x", count: 900) }
        let groups = SummaryLength.groups(of: notes, size: size)
        XCTAssertEqual(groups.flatMap { $0 }, notes, "every note once, in order")
        XCTAssertTrue(groups.allSatisfy { $0.count >= 2 })
        XCTAssertTrue(groups.allSatisfy { $0.joined(separator: "\n\n").count <= size || $0.count == 2 || $0 == groups.last })

        // Simulated rounds: each merge writes its budget in full.
        var rounds = 0
        while notes.count > 1, notes.joined(separator: "\n\n").count > limit, rounds < 6 {
            rounds += 1
            let groups = SummaryLength.groups(of: notes, size: size)
            XCTAssertLessThan(groups.count, notes.count)
            let tokens = SummaryLength.noteTokens(parts: groups.count, finalLimit: limit)
            notes = groups.map { _ in String(repeating: "y", count: tokens * SummaryLength.charsPerNoteToken) }
        }
        XCTAssertLessThanOrEqual(rounds, 3)
        XCTAssertLessThanOrEqual(notes.joined(separator: "\n\n").count, limit + 2 * notes.count)
    }

    func testOneNoteLeftJoinsTheGroupBefore() {
        let groups = SummaryLength.groups(of: ["a", "b", "c"], size: 3)
        XCTAssertEqual(groups, [["a", "b", "c"]])
        XCTAssertEqual(SummaryLength.groups(of: ["only"], size: 10), [["only"]])
    }

    func testMergeKeepsTheDetail() {
        let prompt = SummaryService.mergePrompt(german, noun: "meeting", focus: "Note every price.", tokens: 300)
        XCTAssertTrue(prompt.contains("Keep every line that starts with \"TASK:\", \"DECISION:\" or \"APPOINTMENT:\" word for word"))
        XCTAssertTrue(prompt.contains("Keep every topic, in the order it came up"))
        XCTAssertTrue(prompt.contains("do not drop the later topics"))
        XCTAssertTrue(prompt.contains("Note every price."))
        XCTAssertTrue(prompt.contains("in German"))
        XCTAssertTrue(prompt.contains("under about 180 words"))
        let input = SummaryService.mergeInput(["- A", "- B"], header: "Date: today", first: 3, total: 9)
        XCTAssertTrue(input.hasPrefix("Date: today"))
        XCTAssertTrue(input.contains("Notes 3–4 of 9, in order:"))
        XCTAssertTrue(input.contains("- A\n\n- B"))
    }

    func testNotesNameTheirWordsOnlyWhenTheyHaveLessRoom() {
        XCTAssertEqual(SummaryService.notesPrompt(german, noun: "meeting"), SummaryService.notesPrompt(german, noun: "meeting", tokens: 700))
        XCTAssertFalse(SummaryService.notesPrompt(german, noun: "meeting").contains("Keep the notes under"))
        XCTAssertTrue(SummaryService.notesPrompt(german, noun: "meeting", tokens: 500).contains("Keep the notes under about 300 words."))
    }
}
