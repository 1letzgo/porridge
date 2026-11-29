import XCTest
@testable import Porridge

/// The sentence of the day on top of Today (`TodaySentence`): the greeting by the hour, what is ahead today (a running
/// appointment, the evening, what is left from before), other days by their date, one and many, and no sentence for an
/// empty day.
@MainActor
final class TodaySentenceTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private let english = Locale(identifier: "en_US")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Monday, 30 November 2026.
    private func monday(_ hour: Int, _ minute: Int = 0) -> Date { date(2026, 11, 30, hour, minute) }

    private func appointment(_ title: String, _ start: Date, minutes: Int = 30, allDay: Bool = false) -> CalendarAppointment {
        CalendarAppointment(id: title, title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                            isAllDay: allDay, calendarName: "Test")
    }

    private func todo(_ title: String, due: String? = "2026-11-30", remind: String? = nil) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.todoState = .open
        note.todoDueDay = due
        note.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        if let remind { note.setMark(.remind, remind) }
        return note
    }

    private func sentence(_ notes: [Note], _ appointments: [CalendarAppointment] = [], day: Date? = nil, now: Date,
                          status: CalendarAccess.Status = .granted, cards: TodaySettings? = TodaySettings()) -> TodaySentence? {
        let shown = berlin.startOfDay(for: day ?? now)
        let plan = TodayPlan.build(notes: notes, appointments: appointments, status: status, day: shown, now: now,
                                   calendar: berlin, cards: cards)
        return TodaySentence.make(plan: plan, day: shown, now: now, calendar: berlin, locale: english)
    }

    private var three: [CalendarAppointment] {
        [appointment("Sync", monday(10)), appointment("Lunch", monday(12, 30), minutes: 60), appointment("Dentist", monday(15, 30), minutes: 45)]
    }

    // MARK: Today

    func testMorningWithAppointmentsToDosAndWhatIsLeftFromYesterday() {
        let result = sentence([todo("Agenda"), todo("Photos", remind: "2026-11-30T17:00"), todo("Plumber", due: "2026-11-29")],
                              three, now: monday(8, 12))
        XCTAssertEqual(result?.text, "Good morning. 3 appointments and 2 to-dos today, 1 from yesterday.")
        XCTAssertEqual(result?.chips.map(\.tone), [.appointment, .todo, .late])
    }

    func testOneAndMany() {
        XCTAssertEqual(sentence([todo("Agenda")], [appointment("Sync", monday(10))], now: monday(9))?.text,
                       "Good morning. 1 appointment and 1 to-do today.")
        XCTAssertEqual(sentence([todo("A"), todo("B")], now: monday(9))?.text, "Good morning. 2 to-dos today.")
        XCTAssertEqual(sentence([], three, now: monday(9))?.text, "Good morning. 3 appointments today.")
        XCTAssertEqual(sentence([todo("A"), todo("Old", due: "2026-11-29"), todo("Older", due: "2026-11-29")], now: monday(9))?.text,
                       "Good morning. 1 to-do today, 2 from yesterday.")
    }

    func testTheGreetingFollowsTheHour() {
        let notes = [todo("Agenda")]
        XCTAssertEqual(sentence(notes, now: monday(11, 59))?.text, "Good morning. 1 to-do today.")
        XCTAssertEqual(sentence(notes, now: monday(12))?.text, "Good afternoon. 1 to-do today.")
        XCTAssertEqual(sentence(notes, now: monday(17, 59), cards: nil)?.text, "Good afternoon. 1 to-do today.")
        XCTAssertEqual(sentence(notes, now: monday(18), cards: nil)?.text, "Good evening. 1 to-do today.")
    }

    func testARunningAppointmentIsOnNowThenWhatFollows() {
        let notes = [todo("Agenda"), todo("Photos", remind: "2026-11-30T17:00")]
        let result = sentence(notes, three, now: monday(12, 47))
        XCTAssertEqual(result?.text, "Good afternoon. Lunch is on now, then 1 appointment and 2 to-dos.")
        XCTAssertEqual(result?.chips.first?.target, .appointment(three[1].key))
        XCTAssertEqual(result?.chips[1].target, .appointment(three[2].key), "the next appointment")
        XCTAssertEqual(result?.chips[2].target, .timelineTodo(notes[1].id), "the first to-do of the day, at its time")
        XCTAssertEqual(sentence([], [appointment("Lunch", monday(12, 30), minutes: 60)], now: monday(12, 47))?.text,
                       "Good afternoon. Lunch is on now.")
    }

    func testOnlyAppointmentsStillAheadCount() {
        // Sync is over at 11:00; Lunch and Dentist are ahead.
        XCTAssertEqual(sentence([], three, now: monday(11))?.text, "Good morning. 2 appointments today.")
        // All over and nothing due: nothing left to say.
        XCTAssertNil(sentence([], three, now: monday(17)))
    }

    func testTheEveningSaysWhatIsStillOpen() {
        let notes = [todo("Agenda"), todo("Photos", remind: "2026-11-30T17:00")]
        let result = sentence(notes, three, now: monday(20, 15))
        XCTAssertEqual(result?.text, "Good evening. 2 to-dos still open today.")
        XCTAssertEqual(result?.chips.first?.target, .note(notes[1].id), "the evening card's first to-do")
    }

    func testOnlyWhatIsLeftFromBefore() {
        XCTAssertEqual(sentence([todo("Old", due: "2026-11-29")], now: monday(9))?.text, "Good morning. 1 to-do from yesterday.")
        XCTAssertEqual(sentence([todo("Old", due: "2026-11-27"), todo("Older", due: "2026-11-29")], now: monday(9))?.text,
                       "Good morning. 2 to-dos from earlier.")
        // With the card hidden the late ones stand under Any Time and count as to-dos of today.
        XCTAssertEqual(sentence([todo("Old", due: "2026-11-29")], now: monday(9), cards: TodaySettings(hiddenLeftover: "2026-11-30"))?.text,
                       "Good morning. 1 to-do today.")
    }

    func testAnEmptyDayHasNoSentence() {
        XCTAssertNil(sentence([], now: monday(9)))
        let done = todo("Done")
        done.todoState = .done
        done.todoDoneAt = monday(8)
        XCTAssertNil(sentence([done], now: monday(9)), "only something done: the done line says it")
        XCTAssertNil(sentence([todo("Later", due: "2026-12-05")], now: monday(9)))
    }

    func testWithoutTheCalendarsOnlyToDos() {
        XCTAssertEqual(sentence([todo("Agenda")], three, now: monday(9), status: .denied)?.text, "Good morning. 1 to-do today.")
        XCTAssertNil(sentence([], three, now: monday(9), status: .notDetermined))
    }

    // MARK: Other days

    func testADayToComeIsNamedNotGreeted() {
        let thursday = date(2026, 12, 3, 0)
        let result = sentence([todo("Venue", due: "2026-12-03"), todo("Tiles", due: "2026-12-03", remind: "2026-12-03T09:00")],
                              [appointment("Review", date(2026, 12, 3, 10)), appointment("Call", date(2026, 12, 3, 14))],
                              day: thursday, now: monday(8))
        XCTAssertEqual(result?.text, "Thursday, December 3: 2 appointments and 2 to-dos.")
        XCTAssertEqual(result?.chips.map(\.tone), [.appointment, .todo])
        XCTAssertEqual(sentence([todo("Venue", due: "2026-12-03")], day: thursday, now: monday(8))?.text, "Thursday, December 3: 1 to-do.")
        XCTAssertEqual(sentence([], [appointment("Review", date(2026, 12, 3, 10))], day: thursday, now: monday(8))?.text,
                       "Thursday, December 3: 1 appointment.")
        XCTAssertNil(sentence([], day: thursday, now: monday(8)))
        XCTAssertEqual(sentence([todo("New year", due: "2027-01-04")], day: date(2027, 1, 4, 0), now: monday(8))?.text,
                       "Monday, January 4, 2027: 1 to-do.", "another year is named")
    }

    func testADayGoneByCallsItsToDosStillOpen() {
        let past = date(2026, 11, 23, 0)
        let result = sentence([todo("Old", due: "2026-11-23")],
                              [appointment("Planning", date(2026, 11, 23, 9, 30)), appointment("Measuring", date(2026, 11, 23, 14), minutes: 60)],
                              day: past, now: monday(8))
        XCTAssertEqual(result?.text, "Monday, November 23: 2 appointments, 1 to-do still open.")
        XCTAssertEqual(result?.chips.map(\.tone), [.appointment, .late])
        XCTAssertEqual(sentence([todo("A", due: "2026-11-23"), todo("B", due: "2026-11-23")], day: past, now: monday(8))?.text,
                       "Monday, November 23: 2 to-dos still open.")
    }
}
