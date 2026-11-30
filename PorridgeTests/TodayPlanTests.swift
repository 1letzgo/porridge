import XCTest
@testable import Porridge

/// Today's timeline (`TodayPlan`): appointments and to-dos with a time mixed by time (no now line), every
/// appointment a row of its own, Any Time, and the days without anything or without the calendars.
@MainActor
final class TodayPlanTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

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
        // Made long before the days of these tests: no one's "Captured Today".
        note.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        if let remind { note.setMark(.remind, remind) }
        return note
    }

    private func plan(_ notes: [Note], _ appointments: [CalendarAppointment], day: Date? = nil, now: Date,
                      status: CalendarAccess.Status = .granted, linked: [String: [Note]] = [:]) -> TodayPlan {
        TodayPlan.build(notes: notes, appointments: appointments, status: status, day: berlin.startOfDay(for: day ?? now), now: now,
                        calendar: berlin, linked: { linked[$0.title] ?? [] })
    }

    /// The timeline as short words: "allDay:Title", "10:00 Title" (appointment), "todo 17:00 Title".
    private func words(_ plan: TodayPlan) -> [String] {
        func hhmm(_ date: Date) -> String {
            let c = berlin.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
        return plan.timeline.map { item in
            switch item {
            case .allDay(let a, _): "allDay:\(a.title)"
            case .appointment(let a, _, let running, let over): "\(hhmm(a.start)) \(a.title)" + (running ? " running" : "") + (over ? " over" : "")
            case .todo(let note, let at): "todo \(hhmm(at)) \(note.title)"
            }
        }
    }

    // MARK: Order

    func testAllDayFirstThenAppointmentsAndTimedTodosByTime() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let early = todo("Early call", remind: "2026-11-30T09:15")
        let plain = todo("Agenda")
        let result = plan([photos, early, plain], [
            appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true),
            appointment("Sync", monday(10)),
            appointment("Lunch", monday(12, 30), minutes: 60),
        ], now: monday(8, 12))
        XCTAssertEqual(words(result), ["allDay:Birthday", "todo 09:15 Early call", "10:00 Sync", "12:30 Lunch", "todo 17:00 Photos"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Agenda"])
        XCTAssertFalse(result.isEmpty)
    }

    func testAnAppointmentComesBeforeATodoOfTheSameMinute() {
        let call = todo("Call", remind: "2026-11-30T10:00")
        let result = plan([call], [appointment("Sync", monday(10))], now: monday(9))
        XCTAssertEqual(words(result), ["10:00 Sync", "todo 10:00 Call"])
    }

    func testAReminderOnAnotherDayPutsTheTodoUnderAnyTime() {
        // Late from yesterday, with yesterday's reminder: no time today.
        let late = todo("Late", due: "2026-11-29", remind: "2026-11-29T09:00")
        let result = plan([late], [appointment("Sync", monday(10))], now: monday(8))
        XCTAssertEqual(words(result), ["10:00 Sync"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Late"])
    }

    // MARK: No now line (owner, 2026-11-30: "Wir wollen auf den Uhrzeit Strich auf Today komplett verzichten!")

    func testNoNowLineBeforeBetweenOrAfterAppointments() {
        let appointments = [appointment("Sync", monday(10)), appointment("Dentist", monday(15, 30), minutes: 45)]
        XCTAssertEqual(words(plan([], appointments, now: monday(8, 12))), ["10:00 Sync", "15:30 Dentist"])
        XCTAssertEqual(words(plan([], appointments, now: monday(12, 47))), ["10:00 Sync over", "15:30 Dentist"])
        XCTAssertEqual(words(plan([], appointments, now: monday(17))), ["10:00 Sync over", "15:30 Dentist over"])
    }

    func testARunningAppointmentIsMarkedAndHoldsRecord() {
        let appointments = [appointment("Sync", monday(10)), appointment("Lunch", monday(12, 30), minutes: 60), appointment("Dentist", monday(15, 30))]
        let result = plan([], appointments, now: monday(12, 47))
        XCTAssertEqual(words(result), ["10:00 Sync over", "12:30 Lunch running", "15:30 Dentist"])
        XCTAssertEqual(result.recordKey, appointments[1].key, "Record stands at the running one")
        // Before it starts, Record stands at the next one; after the last none.
        XCTAssertEqual(plan([], appointments, now: monday(11)).recordKey, appointments[1].key)
        XCTAssertNil(plan([], appointments, now: monday(18)).recordKey)
    }

    func testOtherDaysHaveNothingRunning() {
        let appointments = [appointment("Sync", date(2026, 12, 3, 10)), appointment("Call", date(2026, 12, 3, 16))]
        let future = plan([todo("Thing", due: "2026-12-03", remind: "2026-12-03T11:00")], appointments, day: date(2026, 12, 3, 0), now: monday(12))
        XCTAssertEqual(words(future), ["10:00 Sync", "todo 11:00 Thing", "16:00 Call"])
        XCTAssertNil(future.recordKey)
        // A past day: all over, each a row.
        let past = plan([], [appointment("Sync", date(2026, 11, 23, 9)), appointment("Call", date(2026, 11, 23, 10))], day: date(2026, 11, 23, 0), now: monday(12))
        XCTAssertEqual(words(past), ["09:00 Sync over", "10:00 Call over"])
    }

    func testOnlyAllDayWithoutAnythingAtATime() {
        let result = plan([todo("Agenda")], [appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true)], now: monday(9))
        XCTAssertEqual(words(result), ["allDay:Birthday"])
        XCTAssertEqual(result.anyTime.count, 1)
    }

    // MARK: Every appointment a row (owner, 2026-11-30: "wir blenden jetzt earlyer appointments aus, das war nie angefordert. wollen alle sehen")

    func testEveryAppointmentStaysARowLongAfterItEnded() {
        let appointments = [
            appointment("Standup", monday(8), minutes: 15),
            appointment("Sync", monday(9)),
            appointment("Lunch", monday(12, 30), minutes: 60),
            appointment("Dentist", monday(15, 30), minutes: 45),
        ]
        let call = todo("Call", remind: "2026-11-30T08:30")
        XCTAssertEqual(words(plan([call], appointments, now: monday(10, 31))),
                       ["08:00 Standup over", "todo 08:30 Call", "09:00 Sync over", "12:30 Lunch", "15:30 Dentist"])
        // Late in the evening all four, in their order.
        XCTAssertEqual(words(plan([], appointments, now: monday(23))),
                       ["08:00 Standup over", "09:00 Sync over", "12:30 Lunch over", "15:30 Dentist over"])
    }

    func testAnEntryLinkedToALongPastAppointmentStaysUnderIt() {
        let appointments = [appointment("Standup", monday(8), minutes: 15), appointment("Sync", monday(9))]
        let followUp = todo("Follow up")
        let minutes = Note()
        minutes.title = "Minutes"
        let result = plan([followUp], appointments, now: monday(20), linked: ["Sync": [minutes, followUp]])
        XCTAssertEqual(words(result), ["08:00 Standup over", "09:00 Sync over"])
        guard case .appointment(_, let linked, _, _)? = result.timeline.last else { return XCTFail("Sync is missing") }
        XCTAssertEqual(linked.map(\.title), ["Minutes", "Follow up"])
        XCTAssertTrue(result.anyTime.isEmpty, "the to-do is under its appointment, not twice")
    }

    // MARK: Rows stay once everything is over (owner, 2026-11-29)

    func testTheLastAppointmentEndingNowStaysARow() {
        let appointments = [appointment("Sync", monday(10)), appointment("Dentist", monday(15, 30), minutes: 45)]
        XCTAssertEqual(words(plan([], appointments, now: monday(16, 14))), ["10:00 Sync over", "15:30 Dentist running"])
        // It ends exactly now: the appointments stay rows at their time.
        let ended = plan([], appointments, now: monday(16, 15))
        XCTAssertEqual(words(ended), ["10:00 Sync over", "15:30 Dentist over"])
    }

    func testOnlyPassedThingsKeepTheirRows() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let agenda = todo("Agenda")
        let result = plan([photos, agenda], [appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true),
                                             appointment("Sync", monday(10))], now: monday(18))
        XCTAssertEqual(words(result), ["allDay:Birthday", "10:00 Sync over", "todo 17:00 Photos"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Agenda"])
        XCTAssertTrue(plan([agenda], [], now: monday(18)).timeline.isEmpty)
    }

    // MARK: Linked entries

    func testLinkedTodosAreNotShownTwice() {
        let agenda = todo("Agenda", remind: "2026-11-30T11:00")
        let other = todo("Other")
        let done = todo("Done one")
        done.todoState = .done
        let sync = appointment("Sync", monday(10))
        let result = plan([agenda, other, done], [sync, appointment("Review", monday(14))], now: monday(9),
                          linked: ["Sync": [agenda, done], "Review": [agenda]])
        XCTAssertEqual(words(result), ["10:00 Sync", "14:00 Review"])
        XCTAssertEqual(result.linkedNotes.map(\.title), ["Agenda"], "under the first appointment only, done ones left out")
        XCTAssertEqual(result.anyTime.map(\.title), ["Other"])
    }

    // MARK: Edge cases

    func testAnEmptyDayIsEmpty() {
        let result = plan([], [], now: monday(9))
        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(result.timeline.isEmpty)
        // A to-do due another day does not count.
        XCTAssertTrue(plan([todo("Later", due: "2026-12-05")], [], now: monday(9)).isEmpty)
    }

    func testWithoutCalendarAccessOnlyTodos() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let agenda = todo("Agenda")
        for status in [CalendarAccess.Status.notDetermined, .denied] {
            let result = plan([photos, agenda], [appointment("Sync", monday(10))], now: monday(9, 5), status: status)
            XCTAssertEqual(words(result), ["todo 17:00 Photos"])
            XCTAssertEqual(result.anyTime.map(\.title), ["Agenda"])
            XCTAssertNil(result.recordKey)
        }
        XCTAssertTrue(plan([], [appointment("Sync", monday(10))], now: monday(9), status: .denied).isEmpty)
    }

    func testDaylightSavingDays() {
        // 29 March 2026 has no 2:30: a reminder then rings at 3:30, after an appointment at 3:00.
        let night = todo("Night", due: "2026-03-29", remind: "2026-03-29T02:30")
        let spring = plan([night], [appointment("Early", date(2026, 3, 29, 3))], now: date(2026, 3, 29, 3, 10))
        XCTAssertEqual(words(spring), ["03:00 Early running", "todo 03:30 Night"])
        // 25 October 2026 has 25 hours: a late appointment is still that day's, and what is over goes by real time.
        let autumn = plan([], [appointment("A", date(2026, 10, 25, 1)), appointment("B", date(2026, 10, 25, 20)), appointment("C", date(2026, 10, 25, 23))],
                          now: date(2026, 10, 25, 23, 10))
        XCTAssertEqual(words(autumn), ["01:00 A over", "20:00 B over", "23:00 C running"])
    }
}

/// Today's clock: the real time, or the one fixed for a test (`-todayNow`).
@MainActor
final class TodayClockTests: XCTestCase {
    override func tearDown() {
        TodayClock.fixed = nil
        super.tearDown()
    }

    func testParsesTheLaunchArgumentsForm() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let parsed = TodayClock.parse("2026-11-30T20:15", calendar: calendar)
        XCTAssertEqual(parsed, calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 20, minute: 15)))
        XCTAssertNil(TodayClock.parse("2026-11-30 20:15", calendar: calendar))
        XCTAssertNil(TodayClock.parse("20:15", calendar: calendar))
        XCTAssertNil(TodayClock.parse("2026-13-30T20:15", calendar: calendar))
        XCTAssertNil(TodayClock.parse("2026-11-30T25:00", calendar: calendar))
    }

    func testAFixedClockIsWhatTodayUses() {
        TodayClock.fixed = nil
        XCTAssertLessThan(abs(TodayClock.now.timeIntervalSinceNow), 2, "without a fixed time it is the real one")
        let evening = TodayClock.parse("2026-11-30T20:15")!
        TodayClock.fixed = evening
        XCTAssertEqual(TodayClock.now, evening)
        XCTAssertTrue(TodayDay.isToday(Calendar.current.startOfDay(for: evening)))
        XCTAssertEqual(TodayDay.title(TodayDay.step(evening, by: 1)), String(localized: "Tomorrow"))
        TodayClock.fixed = nil
        XCTAssertLessThan(abs(TodayClock.now.timeIntervalSinceNow), 2)
    }

    func testSettingTheClockReadsTheDayAgain() {
        let calendar = TodayCalendar.shared
        let version = calendar.clockVersion
        let later = TodayClock.parse("2027-01-04T09:00")!
        calendar.setClockForTesting(later)
        XCTAssertEqual(calendar.clockVersion, version + 1)
        XCTAssertEqual(calendar.today, Calendar.current.startOfDay(for: later))
        calendar.setClockForTesting(nil)
        XCTAssertEqual(calendar.today, Calendar.current.startOfDay(for: Date()))
    }
}
