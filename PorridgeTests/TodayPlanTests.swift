import XCTest
@testable import Porridge

/// Today's timeline (`TodayPlan`): appointments and to-dos with a time mixed by time, the now line, folding what is long
/// over, Any Time, and the days without anything or without the calendars.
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
                      status: CalendarAccess.Status = .granted, linked: [String: [Note]] = [:], showsEarlier: Bool = false) -> TodayPlan {
        TodayPlan.build(notes: notes, appointments: appointments, status: status, day: berlin.startOfDay(for: day ?? now), now: now,
                        calendar: berlin, linked: { linked[$0.title] ?? [] }, showsEarlier: showsEarlier)
    }

    /// The timeline as short words: "allDay:Title", "10:00 Title" (appointment), "todo 17:00 Title", "now", "earlier 3".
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
            case .now: "now"
            case .earlier(let count): "earlier \(count)"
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
        XCTAssertEqual(words(result), ["allDay:Birthday", "now", "todo 09:15 Early call", "10:00 Sync", "12:30 Lunch", "todo 17:00 Photos"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Agenda"])
        XCTAssertFalse(result.isEmpty)
    }

    func testAnAppointmentComesBeforeATodoOfTheSameMinute() {
        let call = todo("Call", remind: "2026-11-30T10:00")
        let result = plan([call], [appointment("Sync", monday(10))], now: monday(9))
        XCTAssertEqual(words(result), ["now", "10:00 Sync", "todo 10:00 Call"])
    }

    func testAReminderOnAnotherDayPutsTheTodoUnderAnyTime() {
        // Late from yesterday, with yesterday's reminder: no time today.
        let late = todo("Late", due: "2026-11-29", remind: "2026-11-29T09:00")
        let result = plan([late], [appointment("Sync", monday(10))], now: monday(8))
        XCTAssertEqual(words(result), ["now", "10:00 Sync"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Late"])
    }

    // MARK: Now line

    func testNowLineBeforeBetweenAndAfterAppointments() {
        let appointments = [appointment("Sync", monday(10)), appointment("Dentist", monday(15, 30), minutes: 45)]
        XCTAssertEqual(words(plan([], appointments, now: monday(8, 12))), ["now", "10:00 Sync", "15:30 Dentist"])
        XCTAssertEqual(words(plan([], appointments, now: monday(12, 47))), ["10:00 Sync over", "now", "15:30 Dentist"])
        // Once the last one ended there is no timeline (owner, 2026-11-29): both in the folded row, no now line.
        XCTAssertEqual(words(plan([], appointments, now: monday(17))), ["earlier 2"])
    }

    func testARunningAppointmentStandsAboveTheNowLine() {
        let appointments = [appointment("Sync", monday(10)), appointment("Lunch", monday(12, 30), minutes: 60), appointment("Dentist", monday(15, 30))]
        let result = plan([], appointments, now: monday(12, 47))
        XCTAssertEqual(words(result), ["10:00 Sync over", "12:30 Lunch running", "now", "15:30 Dentist"])
        XCTAssertEqual(result.recordKey, appointments[1].key, "Record stands at the running one")
        // Before it starts, Record stands at the next one; after the last none.
        XCTAssertEqual(plan([], appointments, now: monday(11)).recordKey, appointments[1].key)
        XCTAssertNil(plan([], appointments, now: monday(18)).recordKey)
    }

    func testOtherDaysHaveNoNowLineAndNothingRunning() {
        let appointments = [appointment("Sync", date(2026, 12, 3, 10)), appointment("Call", date(2026, 12, 3, 16))]
        let future = plan([todo("Thing", due: "2026-12-03", remind: "2026-12-03T11:00")], appointments, day: date(2026, 12, 3, 0), now: monday(12))
        XCTAssertEqual(words(future), ["10:00 Sync", "todo 11:00 Thing", "16:00 Call"])
        XCTAssertNil(future.recordKey)
        // A past day: all over, folded into one row, no line, no timeline (owner, 2026-11-29).
        let past = plan([], [appointment("Sync", date(2026, 11, 23, 9)), appointment("Call", date(2026, 11, 23, 10))], day: date(2026, 11, 23, 0), now: monday(12))
        XCTAssertEqual(words(past), ["earlier 2"])
        XCTAssertEqual(past.earlierCount, 2)
        XCTAssertFalse(past.hasTimeline)
        XCTAssertTrue(future.hasTimeline, "days to come keep their timeline")
    }

    func testNoNowLineWithoutAnythingAtATime() {
        let result = plan([todo("Agenda")], [appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true)], now: monday(9))
        XCTAssertEqual(words(result), ["allDay:Birthday"])
        XCTAssertEqual(result.anyTime.count, 1)
    }

    // MARK: Folding

    func testAppointmentsOverMoreThanAnHourFoldFromTwoOn() {
        let appointments = [
            appointment("Standup", monday(8), minutes: 15),
            appointment("Sync", monday(9)),
            appointment("Lunch", monday(12, 30), minutes: 60),
            appointment("Dentist", monday(15, 30), minutes: 45),
        ]
        let call = todo("Call", remind: "2026-11-30T08:30")
        // 10:31: Standup (ended 8:15) and Sync (ended 9:30) are over by more than 60 minutes.
        let evening = plan([call], appointments, now: monday(10, 31))
        XCTAssertEqual(words(evening), ["earlier 2", "todo 08:30 Call", "now", "12:30 Lunch", "15:30 Dentist"])
        XCTAssertEqual(evening.earlierCount, 2)
        // Shown again after their row, in their order.
        XCTAssertEqual(words(plan([call], appointments, now: monday(10, 31), showsEarlier: true)),
                       ["earlier 2", "08:00 Standup over", "todo 08:30 Call", "09:00 Sync over", "now", "12:30 Lunch", "15:30 Dentist"])
        // Exactly an hour after Sync's end it folds; one minute before, only Standup is long over: one alone never folds.
        XCTAssertEqual(words(plan([], appointments, now: monday(10, 30))).first, "earlier 2")
        XCTAssertEqual(words(plan([], appointments, now: monday(10, 29))), ["08:00 Standup over", "09:00 Sync over", "now", "12:30 Lunch", "15:30 Dentist"])
        // Late in the evening all four fold.
        XCTAssertEqual(words(plan([], appointments, now: monday(20, 15))), ["earlier 4"])
    }

    func testAnOpenTodoUnderAFoldedAppointmentStaysInSight() {
        let appointments = [appointment("Standup", monday(8), minutes: 15), appointment("Sync", monday(9))]
        let followUp = todo("Follow up")
        let minutes = Note()
        minutes.title = "Minutes"
        let result = plan([followUp], appointments, now: monday(20), linked: ["Sync": [minutes, followUp]])
        XCTAssertEqual(words(result), ["earlier 2"])
        XCTAssertEqual(result.anyTime.map(\.title), ["Follow up"])
        // Unfolded, the note is under Sync, the to-do still not twice.
        let open = plan([followUp], appointments, now: monday(20), linked: ["Sync": [minutes, followUp]], showsEarlier: true)
        guard case .appointment(_, let linked, _, _)? = open.timeline.first(where: { $0.id == "appointment-" + appointments[1].key }) else {
            return XCTFail("Sync is missing")
        }
        XCTAssertEqual(linked.map(\.title), ["Minutes"])
        XCTAssertEqual(open.anyTime.map(\.title), ["Follow up"])
    }

    // MARK: No timeline once nothing at a time is ahead (owner, 2026-11-29)

    func testTheLastAppointmentEndingNowEndsTheTimeline() {
        let appointments = [appointment("Sync", monday(10)), appointment("Dentist", monday(15, 30), minutes: 45)]
        // One minute before the Dentist ends it runs: the timeline stays.
        let running = plan([], appointments, now: monday(16, 14))
        XCTAssertTrue(running.hasTimeline)
        XCTAssertEqual(words(running), ["10:00 Sync over", "15:30 Dentist running", "now"])
        // It ends exactly now: nothing ahead, no timeline.
        let ended = plan([], appointments, now: monday(16, 15))
        XCTAssertFalse(ended.hasTimeline)
        XCTAssertEqual(words(ended), ["earlier 2"])
        XCTAssertEqual(ended.foldedAppointments.map(\.title), ["Sync", "Dentist"])
        XCTAssertNil(ended.recordKey)
        // Opened, the appointments are there in their order, still without a now line.
        XCTAssertEqual(words(plan([], appointments, now: monday(16, 15), showsEarlier: true)), ["earlier 2", "10:00 Sync over", "15:30 Dentist over"])
    }

    func testAReminderStillToComeKeepsTheTimeline() {
        let photos = todo("Photos", remind: "2026-11-30T21:00")
        let result = plan([photos], [appointment("Sync", monday(10))], now: monday(19))
        XCTAssertTrue(result.hasTimeline)
        XCTAssertEqual(words(result), ["10:00 Sync over", "now", "todo 21:00 Photos"])
    }

    func testOnlyPassedThingsLeaveNoTimeline() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let agenda = todo("Agenda")
        let result = plan([photos, agenda], [appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true),
                                             appointment("Sync", monday(10))], now: monday(18))
        XCTAssertFalse(result.hasTimeline)
        // All-day on top, the appointment folded, the to-do whose time has passed with the other open ones.
        XCTAssertEqual(words(result), ["allDay:Birthday", "earlier 1"])
        XCTAssertEqual(Set(result.anyTime.map(\.title)), ["Photos", "Agenda"])
        XCTAssertFalse(result.timeline.contains { if case .now = $0 { true } else { false } }, "no now line alone")
        // Only a passed reminder, no appointment: no timeline, no line.
        let alone = plan([photos], [], now: monday(18))
        XCTAssertTrue(alone.timeline.isEmpty)
        XCTAssertEqual(alone.anyTime.map(\.title), ["Photos"])
    }

    func testASinglePassedAppointmentFolds() {
        let result = plan([], [appointment("Sync", monday(10))], now: monday(10, 45))
        XCTAssertEqual(words(result), ["earlier 1"])
        XCTAssertEqual(result.earlierCount, 1)
        XCTAssertEqual(TodayPlan.earlierTitle(count: 1), "1 Earlier Appointment")
        XCTAssertEqual(TodayPlan.earlierTitle(count: 3), "3 Earlier Appointments")
    }

    func testInTheEveningPassedRemindersGoToTheCard() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let result = TodayPlan.build(notes: [photos], appointments: [appointment("Sync", monday(10))], status: .granted,
                                     day: berlin.startOfDay(for: monday(21)), now: monday(21), calendar: berlin,
                                     cards: TodaySettings())
        XCTAssertFalse(result.hasTimeline)
        XCTAssertEqual(result.card?.kind, .evening)
        XCTAssertEqual(result.card?.notes.map(\.title), ["Photos"])
        XCTAssertEqual(words(result), ["earlier 1"])
    }

    func testThePastDaysSentenceStillCountsItsAppointments() {
        let day = date(2026, 11, 23, 0)
        let past = plan([], [appointment("Sync", date(2026, 11, 23, 9)), appointment("Call", date(2026, 11, 23, 10))], day: day, now: monday(12))
        let sentence = TodaySentence.make(plan: past, day: berlin.startOfDay(for: day), now: monday(12), calendar: berlin, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(sentence?.text, "Monday, November 23: 2 appointments.")
        // Today after the last one: no "is on now", nothing ahead.
        let today = plan([todo("Agenda")], [appointment("Sync", monday(10))], now: monday(18))
        let text = TodaySentence.make(plan: today, day: berlin.startOfDay(for: monday(18)), now: monday(18), calendar: berlin, locale: Locale(identifier: "en_US"))?.text
        XCTAssertEqual(text, "Good evening. 1 to-do today.")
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
        XCTAssertEqual(words(result), ["now", "10:00 Sync", "14:00 Review"])
        XCTAssertEqual(result.linkedNotes.map(\.title), ["Agenda"], "under the first appointment only, done ones left out")
        XCTAssertEqual(result.anyTime.map(\.title), ["Other"])
    }

    // MARK: Edge cases

    func testAnEmptyDayIsEmpty() {
        let result = plan([], [], now: monday(9))
        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(result.timeline.isEmpty, "no now line on an empty day")
        // A to-do due another day does not count.
        XCTAssertTrue(plan([todo("Later", due: "2026-12-05")], [], now: monday(9)).isEmpty)
    }

    func testWithoutCalendarAccessOnlyTodos() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let agenda = todo("Agenda")
        for status in [CalendarAccess.Status.notDetermined, .denied] {
            let result = plan([photos, agenda], [appointment("Sync", monday(10))], now: monday(9, 5), status: status)
            XCTAssertEqual(words(result), ["now", "todo 17:00 Photos"])
            XCTAssertEqual(result.anyTime.map(\.title), ["Agenda"])
            XCTAssertNil(result.recordKey)
        }
        XCTAssertTrue(plan([], [appointment("Sync", monday(10))], now: monday(9), status: .denied).isEmpty)
    }

    func testDaylightSavingDays() {
        // 29 March 2026 has no 2:30: a reminder then rings at 3:30, after an appointment at 3:00.
        let night = todo("Night", due: "2026-03-29", remind: "2026-03-29T02:30")
        let spring = plan([night], [appointment("Early", date(2026, 3, 29, 3))], now: date(2026, 3, 29, 3, 10))
        XCTAssertEqual(words(spring), ["03:00 Early running", "now", "todo 03:30 Night"])
        // 25 October 2026 has 25 hours: a late appointment is still that day's, and folding goes by real time.
        let autumn = plan([], [appointment("A", date(2026, 10, 25, 1)), appointment("B", date(2026, 10, 25, 20)), appointment("C", date(2026, 10, 25, 23))],
                          now: date(2026, 10, 25, 23, 10))
        XCTAssertEqual(words(autumn), ["earlier 2", "23:00 C running", "now"])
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
