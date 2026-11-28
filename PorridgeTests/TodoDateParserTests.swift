import SwiftData
import XCTest
@testable import Porridge

/// A day typed into a to-do's title (`TodoDateParser`), English and German, with a fixed clock, calendar and zone;
/// and its use on a to-do whose title is confirmed (`Undoable.dueFromTitle`): title shortened, due day, `@remind`
/// for a time, the undo toast, and the title kept after Undo.
@MainActor
final class TodoDateParserTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// "2026-11-25 10:00" in Berlin (a Wednesday unless said otherwise).
    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func parse(_ title: String, at now: String = "2026-11-25 10:00", locale: String = "en_US") -> TodoDateParser.Result? {
        TodoDateParser.parse(title, now: at(now), calendar: calendar, locale: Locale(identifier: locale))
    }

    private func assertDay(_ title: String, _ day: String, _ rest: String, at now: String = "2026-11-25 10:00",
                           locale: String = "en_US", file: StaticString = #filePath, line: UInt = #line) {
        guard let result = parse(title, at: now, locale: locale) else {
            return XCTFail("“\(title)” gave nothing", file: file, line: line)
        }
        XCTAssertEqual(result.dueDay, day, "“\(title)”", file: file, line: line)
        XCTAssertEqual(result.title, rest, "“\(title)”", file: file, line: line)
    }

    private func assertNothing(_ title: String, at now: String = "2026-11-25 10:00", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(parse(title, at: now), "“\(title)” is no date", file: file, line: line)
    }

    // MARK: Day words

    func testTodayTonightTomorrowAndTheDayAfter() {
        assertDay("Call Mom tomorrow", "2026-11-26", "Call Mom")
        assertDay("Call Mom today", "2026-11-25", "Call Mom")
        assertDay("Cook pasta tonight", "2026-11-25", "Cook pasta")
        assertDay("Mama anrufen morgen", "2026-11-26", "Mama anrufen")
        assertDay("Nudeln kochen heute", "2026-11-25", "Nudeln kochen")
        assertDay("Nudeln kochen heute Abend", "2026-11-25", "Nudeln kochen")
        assertDay("Joggen morgen früh", "2026-11-26", "Joggen")
        assertDay("Fenster putzen übermorgen", "2026-11-27", "Fenster putzen")
        assertDay("Clean windows the day after tomorrow", "2026-11-27", "Clean windows")
        assertDay("Clean windows day after tomorrow", "2026-11-27", "Clean windows")
        XCTAssertNil(parse("Call Mom tomorrow")?.hour, "no time without one typed")
        XCTAssertNil(parse("Call Mom tomorrow")?.remind)
    }

    func testWeekdaysMeanTheNextSuchDayNotToday() {
        // Wednesday 25 November.
        assertDay("Gym Friday", "2026-11-27", "Gym")
        assertDay("Gym on Friday", "2026-11-27", "Gym")
        assertDay("Gym next Friday", "2026-11-27", "Gym")
        assertDay("Gym this Friday", "2026-11-27", "Gym")
        assertDay("Sport am Freitag", "2026-11-27", "Sport")
        assertDay("Sport nächsten Freitag", "2026-11-27", "Sport")
        assertDay("Gym Wednesday", "2026-12-02", "Gym", "today's weekday is the one of next week")
        assertDay("Sport Mittwoch", "2026-12-02", "Sport")
        assertDay("Sport am Dienstag", "2026-12-01", "Sport")
        assertDay("Brunch Sunday", "2026-11-29", "Brunch")
        assertDay("Markt Sonnabend", "2026-11-28", "Markt")
    }

    private func assertDay(_ title: String, _ day: String, _ rest: String, _ message: String) {
        XCTAssertEqual(parse(title)?.dueDay, day, message)
        XCTAssertEqual(parse(title)?.title, rest, message)
    }

    func testWeekendAndNextWeekAsTheQuickChoices() {
        assertDay("Clean the garage this weekend", "2026-11-28", "Clean the garage")
        assertDay("Clean the garage on the weekend", "2026-11-28", "Clean the garage")
        assertDay("Garage aufräumen am Wochenende", "2026-11-28", "Garage aufräumen")
        assertDay("Garage aufräumen bis zum Wochenende", "2026-11-28", "Garage aufräumen")
        // On a Saturday: the Saturday of the week after, as `DueChoice.thisWeekend`.
        assertDay("Clean the garage this weekend", "2026-12-05", "Clean the garage", at: "2026-11-28 10:00")
        // The first day of next week (Monday here).
        assertDay("Send the report next week", "2026-11-30", "Send the report")
        assertDay("Bericht schicken nächste Woche", "2026-11-30", "Bericht schicken")
        assertDay("Bericht schicken bis nächste Woche", "2026-11-30", "Bericht schicken")
        XCTAssertEqual(parse("Clean this weekend")?.dueDay, Todos.dueKey(for: .thisWeekend, now: at("2026-11-25 10:00"), calendar: calendar))
        XCTAssertEqual(parse("Report next week")?.dueDay, Todos.dueKey(for: .nextWeek, now: at("2026-11-25 10:00"), calendar: calendar))
    }

    func testInDaysWeeksAndMonths() {
        assertDay("Water plants in 3 days", "2026-11-28", "Water plants")
        assertDay("Blumen gießen in 3 Tagen", "2026-11-28", "Blumen gießen")
        assertDay("Check back in 2 weeks", "2026-12-09", "Check back")
        assertDay("Nachfragen in 2 Wochen", "2026-12-09", "Nachfragen")
        assertDay("Check back in a week", "2026-12-02", "Check back")
        assertDay("Nachfragen in einer Woche", "2026-12-02", "Nachfragen")
        assertDay("Nachfragen in zwei Wochen", "2026-12-09", "Nachfragen")
        assertDay("Renew in a month", "2026-12-25", "Renew")
        assertDay("Water plants in 6 days", "2026-12-01", "Water plants", "into the next month")
        assertNothing("Water plants in 0 days")
    }

    // MARK: Dates

    func testAbsoluteDates() {
        assertDay("Zahnarzt 3.12.", "2026-12-03", "Zahnarzt")
        assertDay("Zahnarzt am 3.12.", "2026-12-03", "Zahnarzt")
        assertDay("Zahnarzt 12.3.", "2027-03-12", "Zahnarzt", "a day gone this year is next year's")
        assertDay("Zahnarzt 12.3.2027", "2027-03-12", "Zahnarzt")
        assertDay("Zahnarzt 12.03.27", "2027-03-12", "Zahnarzt")
        assertDay("Dentist 2026-12-03", "2026-12-03", "Dentist")
        assertDay("Dentist March 12", "2027-03-12", "Dentist")
        assertDay("Dentist March 12th", "2027-03-12", "Dentist")
        assertDay("Dentist on Dec 3", "2026-12-03", "Dentist")
        assertDay("Dentist 12 March", "2027-03-12", "Dentist")
        assertDay("Zahnarzt 12. März 2027", "2027-03-12", "Zahnarzt")
        assertDay("Zahnarzt fällig am 3. Dezember", "2026-12-03", "Zahnarzt")
        assertDay("Dentist 25.11.", "2026-11-25", "Dentist", "today counts for a date")
        assertDay("Dentist 24.11.", "2027-11-24", "Dentist")
        assertNothing("Dentist 31.11.")
    }

    func testSlashDatesFollowTheLocale() {
        assertDay("Pay rent 3/12", "2027-03-12", "Pay rent", locale: "en_US")
        assertDay("Miete zahlen 3/12", "2026-12-03", "Miete zahlen", locale: "de_DE")
        assertDay("Pay rent 3/12", "2026-12-03", "Pay rent", locale: "en_GB")
        assertDay("Pay rent 12/3/2027", "2027-12-03", "Pay rent", locale: "en_US")
    }

    func testTheTurnOfTheYearAndALeapDay() {
        // Thursday 31 December.
        let eve = "2026-12-31 12:00"
        assertDay("Call Mom tomorrow", "2027-01-01", "Call Mom", at: eve)
        assertDay("Gym Friday", "2027-01-01", "Gym", at: eve)
        assertDay("Check back in 2 weeks", "2027-01-14", "Check back", at: eve)
        assertDay("Zahnarzt 3.1.", "2027-01-03", "Zahnarzt", at: eve)
        assertDay("Silvester 31.12.", "2026-12-31", "Silvester", at: eve)
        assertDay("Party 29.2.", "2028-02-29", "Party", at: "2027-02-26 10:00")
    }

    func testDaylightSavingTimeDoesNotShiftTheDay() {
        // Late on the Saturday before the clocks go forward (29 March 2026) and back (25 October 2026).
        assertDay("Call Mom tomorrow", "2026-03-29", "Call Mom", at: "2026-03-28 23:30")
        assertDay("Call Mom übermorgen", "2026-03-30", "Call Mom", at: "2026-03-28 23:30")
        assertDay("Check back in a week", "2026-04-04", "Check back", at: "2026-03-28 23:30")
        assertDay("Call Mom tomorrow", "2026-10-25", "Call Mom", at: "2026-10-24 23:30")
        assertDay("Gym Monday", "2026-10-26", "Gym", at: "2026-10-24 23:30")
    }

    // MARK: Times

    func testTimesWithADay() throws {
        let pm = try XCTUnwrap(parse("Call Mom tomorrow at 3pm"))
        XCTAssertEqual(pm.dueDay, "2026-11-26")
        XCTAssertEqual(pm.title, "Call Mom")
        XCTAssertEqual(pm.hour, 15)
        XCTAssertEqual(pm.minute, 0)
        XCTAssertEqual(pm.remind, "2026-11-26T15:00")
        XCTAssertEqual(parse("Mama anrufen morgen um 15 Uhr")?.remind, "2026-11-26T15:00")
        XCTAssertEqual(parse("Mama anrufen morgen um 15:30 Uhr")?.remind, "2026-11-26T15:30")
        XCTAssertEqual(parse("Zahnarzt am Freitag um 9:30")?.remind, "2026-11-27T09:30")
        XCTAssertEqual(parse("Zahnarzt am Freitag um 9:30")?.title, "Zahnarzt")
        XCTAssertEqual(parse("Call at 3pm tomorrow")?.remind, "2026-11-26T15:00")
        XCTAssertEqual(parse("Call at 3pm on Friday")?.remind, "2026-11-27T15:00")
        XCTAssertEqual(parse("Call tomorrow at 3:45 p.m.")?.remind, "2026-11-26T15:45")
        XCTAssertEqual(parse("Breakfast tomorrow at 12am")?.remind, "2026-11-26T00:00")
        XCTAssertEqual(parse("Lunch tomorrow at 12pm")?.remind, "2026-11-26T12:00")
        XCTAssertEqual(parse("Call tomorrow at 3")?.remind, "2026-11-26T15:00", "a bare hour from 1 to 7 is afternoon")
        XCTAssertEqual(parse("Call tomorrow at 9")?.remind, "2026-11-26T09:00")
        XCTAssertEqual(parse("Zahnarzt 3.12. 15 Uhr")?.remind, "2026-12-03T15:00")
        XCTAssertNil(parse("Call tomorrow at 25:00")?.remind, "no such time")
    }

    func testATimeAloneIsTodayWhileAheadElseTomorrow() {
        // 10:00 now.
        XCTAssertEqual(parse("Meet Anna at 11:00")?.remind, "2026-11-25T11:00")
        XCTAssertEqual(parse("Meet Anna at 9")?.remind, "2026-11-26T09:00")
        XCTAssertEqual(parse("Treffen um 15:30 Uhr")?.remind, "2026-11-25T15:30")
        XCTAssertEqual(parse("Treffen um 15:30 Uhr")?.title, "Treffen")
        XCTAssertEqual(parse("Standup 10:00")?.remind, "2026-11-26T10:00", "the very minute is gone")
    }

    // MARK: At the start

    func testAtTheStartOnlyPlainDayWordsOrWithAFillerOrSeparator() {
        assertDay("Tomorrow call Mom", "2026-11-26", "Call Mom")
        assertDay("Morgen Mama anrufen", "2026-11-26", "Mama anrufen")
        assertDay("Heute Abend kochen", "2026-11-25", "Kochen")
        assertDay("Tomorrow: send the offer", "2026-11-26", "Send the offer")
        assertDay("Friday: gym", "2026-11-27", "Gym")
        assertDay("Friday - gym", "2026-11-27", "Gym")
        assertDay("Am Freitag Auto waschen", "2026-11-27", "Auto waschen")
        assertDay("On Friday wash the car", "2026-11-27", "Wash the car")
        assertDay("12.3.: Zahnarzt", "2027-03-12", "Zahnarzt")
        XCTAssertEqual(parse("Heute 15 Uhr Zahnarzt")?.remind, "2026-11-25T15:00")
        XCTAssertEqual(parse("Heute 15 Uhr Zahnarzt")?.title, "Zahnarzt")
        assertNothing("Monday meeting notes vorbereiten")
        assertNothing("Friday night lights")
        assertNothing("March 12 notes")
    }

    // MARK: Case and punctuation

    func testCaseAndPunctuation() {
        assertDay("CALL MOM TOMORROW", "2026-11-26", "CALL MOM")
        assertDay("Call Mom Tomorrow!", "2026-11-26", "Call Mom")
        assertDay("Call Mom tomorrow.", "2026-11-26", "Call Mom")
        assertDay("Call Mom tomorrow?!", "2026-11-26", "Call Mom")
        assertDay("Call Mom (tomorrow)", "2026-11-26", "Call Mom")
        assertDay("Call Mom, tomorrow", "2026-11-26", "Call Mom")
        assertDay("Call Mom – tomorrow", "2026-11-26", "Call Mom")
        assertDay("Zahnarzt 3.12.!", "2026-12-03", "Zahnarzt")
        assertDay("Gym  on   Friday", "2026-11-27", "Gym")
    }

    // MARK: Not a date

    func testWordsThatAreNoDueDay() {
        assertNothing("Monday meeting notes vorbereiten")
        assertNothing("Buy May a present")
        assertNothing("Read 1984")
        assertNothing("Mama morgen anrufen")
        assertNothing("Plan the weekend")
        assertNothing("Update to 2.1")
        assertNothing("Fast 16 h")
        assertNothing("Platform 9")
        assertNothing("Chapter 12")
        assertNothing("Buy 3 apples")
        assertNothing("Watch Friday Night Lights")
        assertNothing("Read Tomorrow and Tomorrow and Tomorrow again")
        assertNothing("Call May")
        assertNothing("Good morning")
        assertNothing("Guten Morgen sagen")
        assertNothing("Tomorrowland tickets")
        assertNothing("Call Mom tomorrows")
        assertNothing("Fix the next week view")
    }

    func testNothingIsLeftMeansNoDate() {
        assertNothing("tomorrow")
        assertNothing("Bis morgen")
        assertNothing("on Friday")
        assertNothing("Tomorrow at 3pm")
        assertNothing("12.3.")
        assertNothing("–  tomorrow")
        assertNothing("")
    }

    // MARK: On a to-do

    private func todo(_ title: String, in context: ModelContext) -> Note {
        let note = Note()
        note.source = .note
        note.title = title
        note.titleIsCustom = true
        note.todoState = .open
        context.insert(note)
        try? context.save()
        return note
    }

    func testAConfirmedTitleSetsTheDueDayWithUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let note = todo("Call Mom tomorrow", in: context)
        let now = at("2026-11-25 10:00")
        XCTAssertTrue(Undoable.dueFromTitle(note, in: context, now: now, calendar: calendar, locale: Locale(identifier: "en_US"), toast: toast))
        XCTAssertEqual(note.title, "Call Mom")
        XCTAssertEqual(note.todoDueDay, "2026-11-26")
        XCTAssertNil(note.mark(.remind), "no time, no reminder mark")
        XCTAssertEqual(toast.current?.message, "Due Tomorrow")

        toast.undo()
        XCTAssertEqual(note.title, "Call Mom tomorrow", "Undo puts back the title as typed")
        XCTAssertNil(note.todoDueDay, "and no due day")
        XCTAssertEqual(note.mark(.keptTitle), "Call Mom tomorrow")
        // The same title is not read again.
        XCTAssertFalse(Undoable.dueFromTitle(note, in: context, now: now, calendar: calendar, toast: toast))
        XCTAssertEqual(note.title, "Call Mom tomorrow")
        // Another title is.
        note.title = "Call Mom on Friday"
        XCTAssertTrue(Undoable.dueFromTitle(note, in: context, now: now, calendar: calendar, toast: toast))
        XCTAssertEqual(note.todoDueDay, "2026-11-27")
    }

    func testATimeIsKeptAsTheRemindMark() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let note = todo("Zahnarzt morgen um 15 Uhr", in: context)
        XCTAssertTrue(Undoable.dueFromTitle(note, in: context, now: at("2026-11-25 10:00"), calendar: calendar,
                                            locale: Locale(identifier: "de_DE"), toast: toast))
        XCTAssertEqual(note.title, "Zahnarzt")
        XCTAssertEqual(note.todoDueDay, "2026-11-26")
        XCTAssertEqual(note.mark(.remind), "2026-11-26T15:00")
        XCTAssertTrue(TodoMark.known.contains(.remind))
        XCTAssertTrue(TodoMark.remind.isTodoOnly)
        XCTAssertTrue(toast.current?.message.hasPrefix("Due ") ?? false)
        toast.undo()
        XCTAssertNil(note.mark(.remind), "Undo takes the reminder mark away")
        XCTAssertEqual(note.title, "Zahnarzt morgen um 15 Uhr")
        // Turned back into a note, the to-do's own marks go.
        Todos.setTodo(false, note, in: context)
        XCTAssertNil(note.mark(.keptTitle))
    }

    func testOnlyOpenTodosWithoutADueDay() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let now = at("2026-11-25 10:00")

        let plain = Note()
        plain.title = "Call Mom tomorrow"
        context.insert(plain)
        XCTAssertFalse(Undoable.dueFromTitle(plain, in: context, now: now, calendar: calendar, toast: toast), "a note is no to-do")
        XCTAssertEqual(plain.title, "Call Mom tomorrow")

        let due = todo("Call Mom tomorrow", in: context)
        due.todoDueDay = "2026-12-24"
        XCTAssertFalse(Undoable.dueFromTitle(due, in: context, now: now, calendar: calendar, toast: toast), "it has a due day")
        XCTAssertEqual(due.title, "Call Mom tomorrow")

        let cleared = todo("Call Mom tomorrow", in: context)
        cleared.todoDueDay = Todos.clearedDue
        XCTAssertTrue(Undoable.dueFromTitle(cleared, in: context, now: now, calendar: calendar, toast: toast), "a cleared day is none")
        toast.undo()
        XCTAssertEqual(cleared.todoDueDay, Todos.clearedDue, "Undo puts back what was stored")

        let done = todo("Call Mom tomorrow", in: context)
        done.todoState = .done
        XCTAssertFalse(Undoable.dueFromTitle(done, in: context, now: now, calendar: calendar, toast: toast), "a done to-do")

        let link = todo("Read this tomorrow", in: context)
        link.url = "https://example.com"
        XCTAssertFalse(Undoable.dueFromTitle(link, in: context, now: now, calendar: calendar, toast: toast), "a saved link")
        XCTAssertNil(toast.current)
    }
}
