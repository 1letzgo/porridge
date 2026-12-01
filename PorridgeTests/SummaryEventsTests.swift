import XCTest
@testable import Porridge

/// Appointments suggested from a summary (`SummaryEvents`): reading the section, the times, the stored states and
/// the .ics. Fixed texts and a fixed day; no model, no calendar.
@MainActor
final class SummaryEventsTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Sunday, 29 November 2026, 10:00 in Berlin: the day the entry came in.
    private var entryDate: Date { berlin.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10))! }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    private func when(_ text: String) -> SummaryEvents.When? {
        SummaryEvents.when(text, entryDate: entryDate, calendar: berlin)
    }

    // MARK: Times

    func testTheFormsThePromptAsksFor() {
        XCTAssertEqual(when("2026-12-09 14:00–15:30"), .init(start: date(2026, 12, 9, 14), end: date(2026, 12, 9, 15, 30), isAllDay: false))
        XCTAssertEqual(when("2026-12-09 14:00"), .init(start: date(2026, 12, 9, 14), end: date(2026, 12, 9, 15), isAllDay: false), "one hour without an end")
        XCTAssertEqual(when("2026-12-09"), .init(start: date(2026, 12, 9), end: date(2026, 12, 10), isAllDay: true), "all day, end exclusive")
        XCTAssertEqual(when("2027-04-03 09:00 – 2027-04-04 16:00"), .init(start: date(2027, 4, 3, 9), end: date(2027, 4, 4, 16), isAllDay: false))
        XCTAssertEqual(when("2027-03-22 – 2027-04-02"), .init(start: date(2027, 3, 22), end: date(2027, 4, 3), isAllDay: true))
        XCTAssertEqual(when("2026-12-09 2 pm"), .init(start: date(2026, 12, 9, 14), end: date(2026, 12, 9, 15), isAllDay: false))
        XCTAssertEqual(when("2026-12-09 22:00–02:00")?.end, date(2026, 12, 10, 2), "over midnight")
    }

    func testGermanPlanDatesWithTwoDigitYears() {
        XCTAssertEqual(when("So., 03.01.27, 10 Uhr bis 13 Uhr"), .init(start: date(2027, 1, 3, 10), end: date(2027, 1, 3, 13), isAllDay: false))
        XCTAssertEqual(when("Sa.,06.03.27 9 Uhr bis 16 Uhr")?.start, date(2027, 3, 6, 9))
        XCTAssertEqual(when("Sa.28.08.27 9 Uhr – 13 Uhr"), .init(start: date(2027, 8, 28, 9), end: date(2027, 8, 28, 13), isAllDay: false))
        XCTAssertEqual(when("Mo.,15.02.27 18 Uhr"), .init(start: date(2027, 2, 15, 18), end: date(2027, 2, 15, 19), isAllDay: false), "only the start: one hour")
        XCTAssertEqual(when("Sa., 06.02.27"), .init(start: date(2027, 2, 6), end: date(2027, 2, 7), isAllDay: true), "no time: all day")
        XCTAssertEqual(when("15.02.2027 9.30 Uhr")?.start, date(2027, 2, 15, 9, 30), "9.30 Uhr is a time, not a date")
    }

    func testSeveralDays() {
        XCTAssertEqual(when("Sa.,03.-04.04.27 9 Uhr bis So. 16 Uhr"), .init(start: date(2027, 4, 3, 9), end: date(2027, 4, 4, 16), isAllDay: false))
        XCTAssertEqual(when("Do.,08.-10.07.27 9 Uhr bis Sa. 19 Uhr"), .init(start: date(2027, 7, 8, 9), end: date(2027, 7, 10, 19), isAllDay: false))
        XCTAssertEqual(when("Sa.,02.-03.10.27"), .init(start: date(2027, 10, 2), end: date(2027, 10, 4), isAllDay: true))
        XCTAssertEqual(when("von 22.03 bis 02.04.27"), .init(start: date(2027, 3, 22), end: date(2027, 4, 3), isAllDay: true), "the first day takes the year of the last")
        XCTAssertEqual(when("von 23.-31.12.2027"), .init(start: date(2027, 12, 23), end: date(2028, 1, 1), isAllDay: true))
        XCTAssertEqual(when("28.12 bis 03.01.27"), .init(start: date(2026, 12, 28), end: date(2027, 1, 4), isAllDay: true), "across the new year")
    }

    func testDaysWithoutAYearAndWords() {
        XCTAssertEqual(when("09.12.")?.start, date(2026, 12, 9), "on or after the entry's day")
        XCTAssertEqual(when("03.01.")?.start, date(2027, 1, 3), "a day already past is next year's")
        XCTAssertEqual(when("9. Dezember 2026, 14 Uhr")?.start, date(2026, 12, 9, 14))
        XCTAssertNil(when("next Tuesday"), "nothing is guessed")
        XCTAssertNil(when("LM-DKV U12 & U14"))
        XCTAssertNil(when(""))
    }

    // MARK: Lines

    func testALineAsThePromptAsks() throws {
        let e = try XCTUnwrap(SummaryEvents.line("- Neujahrstraining | 2027-01-03 10:00–13:00 | WST | mit Axel", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(e.title, "Neujahrstraining")
        XCTAssertEqual(e.start, date(2027, 1, 3, 10))
        XCTAssertEqual(e.end, date(2027, 1, 3, 13))
        XCTAssertEqual(e.location, "WST")
        XCTAssertEqual(e.notes, "mit Axel")
        let bare = try XCTUnwrap(SummaryEvents.line("- Starter Cup-West | 2027-02-06 | |", entryDate: entryDate, calendar: berlin))
        XCTAssertTrue(bare.isAllDay)
        XCTAssertNil(bare.location)
        XCTAssertNil(bare.notes)
        XCTAssertNil(SummaryEvents.line("- Freizeitaktivität | sometime | |", entryDate: entryDate, calendar: berlin), "no date, no appointment")
    }

    func testALineWithDashes() throws {
        let e = try XCTUnwrap(SummaryEvents.line("- Sommerlehrgang – 2027-07-10 9 Uhr – 19 Uhr – WST", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(e.title, "Sommerlehrgang")
        XCTAssertEqual(e.end, date(2027, 7, 10, 19))
        XCTAssertEqual(e.location, "WST")
    }

    func testALineCopiedFromThePlan() throws {
        let a = try XCTUnwrap(SummaryEvents.line("- Di., 02.03.27 Jahresversammlung, 18 Uhr Oldenburg", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(a.title, "Jahresversammlung")
        XCTAssertEqual(a.start, date(2027, 3, 2, 18))
        XCTAssertEqual(a.location, "Oldenburg")
        let b = try XCTUnwrap(SummaryEvents.line("- Sa.,06.03.27 Gürtelprüfung, 9 Uhr bis 16 Uhr in Hude", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(b.location, "Hude")
        XCTAssertEqual(b.end, date(2027, 3, 6, 16))
        let c = try XCTUnwrap(SummaryEvents.line("- Sa.,10.07.27 Sommerkurs 9 Uhr – 19 Uhr, WST", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(c.title, "Sommerkurs")
        XCTAssertEqual(c.end, date(2027, 7, 10, 19))
        XCTAssertEqual(c.location, "WST")
        let d = try XCTUnwrap(SummaryEvents.line("- Sa., 23.01.27 Selbstverteidigung (Kurs),, 14 Uhr bis 18 Uhr, HGO", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(d.title, "Selbstverteidigung (Kurs)")
        XCTAssertEqual(d.location, "HGO")
        let e = try XCTUnwrap(SummaryEvents.line("- Sa., 20.03.27 Landesmeisterschaft U12 & U14,", entryDate: entryDate, calendar: berlin))
        XCTAssertEqual(e.title, "Landesmeisterschaft U12 & U14")
        XCTAssertTrue(e.isAllDay)
    }

    // MARK: The summary

    /// A made-up plan in the form of a club's year plan, as the prompt asks the model to write it.
    private let plan = """
    ## Zusammenfassung
    Der Terminplan 2027 des Vereins (Stand: 29.11.2026).

    ## Wichtige Punkte
    - Training und Lehrgänge über das ganze Jahr

    ## Termine
    - Weihnachtsferien | 2027-01-01 – 2027-01-08 | |
    - Neujahrstraining | 2027-01-03 10:00–13:00 | WST | Axel
    - Saisonauftakt | 2027-01-23 08:00 | Seelze |
    - Kampftraining | 2027-01-23 15:00–17:00 | Rastede |
    - Oster-Camp | 2027-04-03 09:00 – 2027-04-04 16:00 | Westerstede |
    - Ausflug zum See | 2027-07-04 10:00–13:00 | Remels | mit Picknick
    - Starter Cup | 2027-02-06 | Nordenham |
    - Neujahrstraining | 2027-01-03 10:00–13:00 | WST | Axel
    """

    func testASummaryWithAPlan() {
        let events = SummaryEvents.parse(plan, entryDate: entryDate, calendar: berlin)
        XCTAssertEqual(events.map(\.title), ["Weihnachtsferien", "Neujahrstraining", "Saisonauftakt", "Kampftraining", "Oster-Camp", "Ausflug zum See", "Starter Cup"],
                       "two on one day stay two; the same one twice is offered once")
        XCTAssertEqual(events[2].end, date(2027, 1, 23, 9))
        XCTAssertEqual(events[5].notes, "mit Picknick")
        XCTAssertTrue(SummaryTasks.parse(plan).isEmpty, "a plan gives no to-dos")
    }

    func testManyAppointmentsAreAllRead() {
        let lines = (1...55).map { i in "- Termin \(i) | 2027-\(String(format: "%02d", (i - 1) / 5 + 1))-\(String(format: "%02d", (i - 1) % 5 * 5 + 1)) 10:00 | |" }
        let summary = "## Zusammenfassung\nViele.\n\n## Termine\n" + lines.joined(separator: "\n")
        XCTAssertEqual(SummaryEvents.parse(summary, entryDate: entryDate, calendar: berlin).count, 55)
    }

    func testOldSummariesHaveNone() {
        let old = """
        ## Summary
        We planned the launch on 2026-12-09.

        ## Action Items
        - [ ] Send the offer – Anna – 2026-12-01
        """
        XCTAssertTrue(SummaryEvents.parse(old, entryDate: entryDate, calendar: berlin).isEmpty)
        XCTAssertEqual(SummaryEvents.withoutSection(old), old)
    }

    func testATaskIsNeverAlsoAnAppointment() {
        let summary = """
        ## Aufgaben
        - [ ] Steuererklärung abgeben – 2026-12-15

        ## Termine
        - Steuererklärung abgeben | 2026-12-15 | |
        - [ ] Zahnarzt | 2026-12-09 14:00 | Praxis Weber |
        """
        let events = SummaryEvents.parse(summary, entryDate: entryDate, calendar: berlin)
        XCTAssertEqual(events.map(\.title), ["Zahnarzt"], "the deadline stays a to-do")
        XCTAssertEqual(SummaryTasks.parse(summary).map(\.text), ["Steuererklärung abgeben – 2026-12-15"], "a box under Termine is no task")
    }

    func testThePageLeavesTheSectionOut() {
        let shown = SummaryEvents.withoutSection(plan)
        XCTAssertFalse(shown.contains("Termine"))
        XCTAssertFalse(shown.contains("Oster-Camp"))
        XCTAssertTrue(shown.contains("Wichtige Punkte"))
        XCTAssertTrue(SummaryEvents.withoutSection(plan + "\n\n## Notizen\n- Mehr").contains("## Notizen\n- Mehr"), "the next section stays")
        XCTAssertEqual(shown.components(separatedBy: "\n").count, plan.components(separatedBy: "\n").count, "line numbers stay")
    }

    // MARK: On the note

    func testStatesAndWhichEntriesOfferThem() throws {
        let note = Note()
        note.createdAt = entryDate
        note.summary = plan
        XCTAssertEqual(note.pendingEventSuggestions.count, 7)
        let first = Array(note.pendingEventSuggestions.prefix(2))
        note.todoSuggestionsRaw = SummaryEvents.setting([first[0]], to: SummaryEvents.added, in: note.todoSuggestionsRaw)
        note.todoSuggestionsRaw = SummaryEvents.setting([first[1]], to: SummaryEvents.dismissed, in: note.todoSuggestionsRaw)
        XCTAssertEqual(note.pendingEventSuggestions.count, 5)
        XCTAssertNil(TodoSuggestions.state(of: "neujahrstraining wst axel", in: TodoSuggestions.states(note.todoSuggestionsRaw)), "no task matches an appointment's state")

        // A summary written again with the title a little different keeps what was decided.
        let trip = try XCTUnwrap(note.pendingEventSuggestions.first { $0.title == "Ausflug zum See" })
        note.todoSuggestionsRaw = SummaryEvents.setting([trip], to: SummaryEvents.added, in: note.todoSuggestionsRaw)
        note.summary = plan.replacingOccurrences(of: "- Ausflug zum See |", with: "- Ausflug zum schönen See |")
        XCTAssertEqual(note.pendingEventSuggestions.count, 4)
        XCTAssertFalse(note.pendingEventSuggestions.map(\.title).contains("Ausflug zum schönen See"), "same start, same title")

        let link = Note()
        link.createdAt = entryDate
        link.url = "https://example.com/plan"
        link.summary = plan
        XCTAssertTrue(link.pendingEventSuggestions.isEmpty, "a web page never gives appointments")

        let file = Note()
        file.createdAt = entryDate
        file.source = .share
        file.summary = plan
        XCTAssertTrue(file.isSaved)
        XCTAssertEqual(file.pendingEventSuggestions.count, 7, "a shared file (a plan as a PDF) does")
    }

    func testSuggestAgainKeepsTheAppointmentsDecided() throws {
        let raw = TodoSuggestions.encode(["send the offer": TodoSuggestions.dismissed, "@event:2027-01-03T10:00 neujahrstraining": SummaryEvents.dismissed])
        let note = Note()
        note.todoSuggestionsRaw = raw
        TodoSuggestions.suggestAgain(note, in: try TestStore.context())
        XCTAssertEqual(TodoSuggestions.states(note.todoSuggestionsRaw), ["@event:2027-01-03T10:00 neujahrstraining": SummaryEvents.dismissed])
    }

    // MARK: Prompts

    func testPromptsAskForAppointmentsButNotOnAWebPage() {
        let german = SummaryLanguage(code: "de")
        XCTAssertTrue(SummaryService.notePrompt(german, isLink: false).contains("## Termine"))
        XCTAssertTrue(SummaryService.notePrompt(german, isLink: true, isDocument: true).contains("## Termine"), "a file")
        XCTAssertFalse(SummaryService.notePrompt(german, isLink: true, isDocument: false).contains("## Termine"), "a web page")
        XCTAssertTrue(SummaryService.systemPrompt(german).contains("## Termine"), "a meeting")
    }

    // MARK: iCalendar

    func testICS() {
        let events = SummaryEvents.parse(plan, entryDate: entryDate, calendar: berlin)
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let ics = SummaryEvents.ics([events[0], events[1], events[5]], entryID: id, now: date(2026, 11, 29, 12), calendar: berlin)
        XCTAssertTrue(ics.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"))
        XCTAssertTrue(ics.hasSuffix("END:VCALENDAR\r\n"))
        XCTAssertEqual(ics.components(separatedBy: "BEGIN:VEVENT").count - 1, 3)
        XCTAssertTrue(ics.contains("DTSTART;VALUE=DATE:20270101\r\nDTEND;VALUE=DATE:20270109\r\n"), "all day, end exclusive")
        XCTAssertTrue(ics.contains("DTSTART:20270103T090000Z\r\nDTEND:20270103T120000Z\r\n"), "10:00–13:00 in Berlin")
        XCTAssertTrue(ics.contains("LOCATION:Remels\r\n"))
        XCTAssertTrue(ics.contains("DESCRIPTION:mit Picknick\r\n"))
        XCTAssertTrue(ics.contains("DTSTAMP:20261129T110000Z"))
        XCTAssertEqual(ics, SummaryEvents.ics([events[0], events[1], events[5]], entryID: id, now: date(2026, 11, 29, 12), calendar: berlin), "the same UIDs each time")
        XCTAssertEqual(SummaryEvents.escape("A, B; C\\D\nE"), "A\\, B\\; C\\\\D\\nE")
        let long = SummaryEvents.ics([EventSuggestion(key: "k", title: String(repeating: "Lehrgang ", count: 20), start: date(2027, 1, 1), end: date(2027, 1, 2), isAllDay: true, location: nil, notes: nil, line: 0)], entryID: id, calendar: berlin)
        XCTAssertTrue(long.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 }, "folded")
    }
}
