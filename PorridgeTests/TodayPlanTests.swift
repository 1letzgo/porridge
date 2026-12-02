import XCTest
@testable import Porridge

/// Today's timeline (`TodayPlan`): appointments and to-dos with a time mixed by time (no now line), every
/// appointment a row of its own, To-dos (those without a time), and the days without anything or without the calendars.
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
        XCTAssertEqual(result.todos.map(\.title), ["Agenda"])
        XCTAssertFalse(result.isEmpty)
        // "Appointments" counts the appointments only, not the to-dos at a time in the timeline (owner, 2026-12-01:
        // "Todos mit Uhrzeit in zeitstrahl").
        XCTAssertEqual(result.appointmentCount, 3)
        XCTAssertEqual(plan([photos], [], now: monday(8, 12)).appointmentCount, 0, "a timeline of to-dos alone")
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
        XCTAssertEqual(result.todos.map(\.title), ["Late"])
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

    /// Record Meeting (owner, 2026-11-30: "Today: warum kann ich nicht direkt ein Meeting aufnehmen aus einem Termin?"):
    /// the row's mic stands at the running appointment, else the next one (`recordKey`); the menu and the sheet offer it
    /// at every appointment of today, also one that is over, and at those to come, never at one of an earlier day.
    func testRecordMeetingRunningNextPastTodayAndOtherDays() {
        let sync = appointment("Sync", monday(10)), lunch = appointment("Lunch", monday(12, 30), minutes: 60), call = appointment("Call", monday(15, 30))
        XCTAssertEqual(plan([], [sync, lunch, call], now: monday(12, 47)).recordKey, lunch.key, "running")
        XCTAssertEqual(plan([], [sync, lunch, call], now: monday(13, 45)).recordKey, call.key, "next")
        let now = monday(12, 47)
        XCTAssertTrue(TodayPlan.offersRecording(lunch, now: now, calendar: berlin), "running")
        XCTAssertTrue(TodayPlan.offersRecording(call, now: now, calendar: berlin), "later today")
        XCTAssertTrue(TodayPlan.offersRecording(sync, now: now, calendar: berlin), "over, but today")
        XCTAssertTrue(TodayPlan.offersRecording(appointment("Late", monday(23, 50)), now: monday(23, 59), calendar: berlin), "into the night")
        XCTAssertTrue(TodayPlan.offersRecording(appointment("Next Week", date(2026, 12, 7, 9)), now: now, calendar: berlin), "another day to come")
        XCTAssertFalse(TodayPlan.offersRecording(appointment("Last Week", date(2026, 11, 23, 9)), now: now, calendar: berlin), "an earlier day")
        XCTAssertFalse(TodayPlan.offersRecording(appointment("Yesterday", date(2026, 11, 29, 18)), now: now, calendar: berlin), "yesterday")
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
        XCTAssertEqual(result.todos.count, 1)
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
        XCTAssertTrue(result.todos.isEmpty, "the to-do is under its appointment, not twice")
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
        XCTAssertEqual(result.todos.map(\.title), ["Agenda"])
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
        XCTAssertEqual(result.todos.map(\.title), ["Other"])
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
            XCTAssertEqual(result.todos.map(\.title), ["Agenda"])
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

    // MARK: The bars (`TimelineTrack`)

    /// The links between the rows at a time, by title: "Standup>joined", "Sync>free".
    private func links(_ plan: TodayPlan) -> [String] {
        plan.timeline.compactMap { item -> String? in
            let title: String
            switch item {
            case .allDay: return nil
            case .appointment(let a, _, _, _): title = a.title
            case .todo(let note, _): title = note.title
            }
            let mark = plan.track[item.id]
            func text(_ link: TimelineTrack.Link?) -> String {
                switch link {
                case .joined?: "joined"
                case .free?: "free"
                case nil: "-"
                }
            }
            return "\(text(mark?.above)) \(title) \(text(mark?.below))"
        }
    }

    /// Owner, 2026-11-30, from a screenshot ("Und die Art der Timeline Aufbau Markierung"): one right after the other is
    /// joined, free time is a dashed line, a gap under five minutes counts as joined, overlapping ones are joined
    /// (by the latest end of all before), no line before the first and after the last, all-day ones stay out.
    func testBarsJoinFollowingAndOverlappingRowsAndCountFreeTime() {
        let appointments = [
            appointment("Birthday", monday(0), minutes: 24 * 60, allDay: true),
            appointment("Standup", monday(8), minutes: 15),
            appointment("Sync", monday(8, 15), minutes: 30),
            appointment("Planning", monday(8, 48), minutes: 180),
            appointment("Inside", monday(9), minutes: 30),
            appointment("Review", monday(11, 30), minutes: 30),
            appointment("Lunch", monday(14, 15), minutes: 45),
        ]
        let plan = plan([], appointments, now: monday(7))
        XCTAssertEqual(links(plan), [
            "- Standup joined", "joined Sync joined", "joined Planning joined", "joined Inside joined",
            "joined Review free", "free Lunch -",
        ])
        XCTAssertNil(plan.track[plan.timeline[0].id], "an all-day appointment has no bar")
    }

    /// A to-do at a time is a moment between the appointments: joined inside one (the free time after it counts from that
    /// appointment's end), free time around it otherwise.
    func testATodoWithATimeIsAMomentBetweenTheAppointments() {
        let call = todo("Call", remind: "2026-11-30T09:15")
        let photos = todo("Photos", remind: "2026-11-30T12:00")
        let appointments = [appointment("Sync", monday(9), minutes: 60), appointment("Lunch", monday(12, 30), minutes: 60)]
        let plan = plan([call, photos], appointments, now: monday(7))
        XCTAssertEqual(links(plan), ["- Sync joined", "joined Call free", "free Photos free", "free Lunch -"])
    }

    /// A single row has no line; an appointment over midnight (begun the evening before) joins the first of the day.
    func testASingleRowAndOneOverMidnight() {
        XCTAssertEqual(links(plan([], [appointment("Alone", monday(10))], now: monday(7))), ["- Alone -"])
        let night = CalendarAppointment(id: "Night", title: "Night", start: date(2026, 11, 29, 22), end: monday(1), isAllDay: false, calendarName: "Test")
        let early = appointment("Early", monday(1), minutes: 30)
        let late = CalendarAppointment(id: "Late", title: "Late", start: monday(23, 30), end: date(2026, 12, 1, 0, 30), isAllDay: false, calendarName: "Test")
        XCTAssertEqual(links(plan([], [night, early, late], now: monday(7))), ["- Night joined", "joined Early free", "free Late -"])
    }

    /// The bars of an appointment run on through the entries linked under it and end in the last; the line to the next
    /// row goes from there. Past rows are paler; the color comes from the calendar, else the bowl, else navy.
    func testBarsRunThroughLinkedEntriesAndTakeTheirColor() {
        let notes = [todo("Agenda", due: nil), todo("Minutes", due: nil)]
        let appointments = [appointment("Sync", monday(9), minutes: 60), appointment("Lunch", monday(12), minutes: 60)]
        let plan = plan([], appointments, now: monday(10, 30), linked: ["Sync": notes])
        let sync = plan.timeline[0]
        let bars = TimelineTrack.bars(for: sync, mark: plan.track[sync.id], tint: .appointment, now: monday(10, 30)) ?? []
        XCTAssertEqual(bars.map { $0.startsHere }, [true, false, false])
        XCTAssertEqual(bars.map { $0.endsHere }, [false, false, true])
        XCTAssertEqual(bars.map { $0.below }, [nil, nil, TimelineTrack.Link.free])
        XCTAssertEqual(bars.map { $0.isOver }, [true, true, true], "over at 10:30")
        let lunch = plan.timeline[1]
        XCTAssertEqual(TimelineTrack.bars(for: lunch, mark: plan.track[lunch.id], tint: .appointment, now: monday(10, 30))?.first?.isOver, false)
        XCTAssertEqual(TimelineTrack.tint(calendarColor: "#1BADF8", hasBowl: true), .calendar("#1BADF8"))
        XCTAssertEqual(TimelineTrack.tint(calendarColor: "not a color", hasBowl: true), .bowl)
        XCTAssertEqual(TimelineTrack.tint(calendarColor: nil, hasBowl: false), .appointment)
        XCTAssertEqual(TimelineTrack.hex(red: 27 / 255, green: 173 / 255, blue: 248 / 255), "#1BADF8")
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

    /// The line under an appointment's title (iPhone, iPad and Mac): the time is never cut; the bowl takes the room
    /// left, cut but with a few letters; else the links' count goes first, then the bowl (found by the full test run on
    /// 7c39e3d, 2026-12-01: the Mac cut "Now · until 11:00").
    func testAppointmentLineKeepsTheTimeWhole() {
        func pick(_ width: CGFloat, bowl: CGFloat? = 60, links: CGFloat? = 30) -> AppointmentLine.Choice {
            AppointmentLine.choose(width: width, time: 100, bowl: bowl, links: links, minBowl: 40, spacing: 6)
        }
        XCTAssertEqual(pick(300), .init(bowl: .whole, links: true))
        XCTAssertEqual(pick(190), .init(bowl: .shortened, links: true), "the bowl is cut, the links stay")
        XCTAssertEqual(pick(170), .init(bowl: .whole, links: false), "the links go before the bowl")
        XCTAssertEqual(pick(150), .init(bowl: .shortened, links: false))
        XCTAssertEqual(pick(140), .init(bowl: .none, links: true), "no room for a few letters of the bowl")
        XCTAssertEqual(pick(120), .init(bowl: .none, links: false, timeMayShrink: true))
        XCTAssertEqual(pick(90), .init(bowl: .none, links: false, timeMayShrink: true), "the time alone, given way only now")
        XCTAssertEqual(pick(300, bowl: nil), .init(bowl: .none, links: true), "no bowl")
        XCTAssertEqual(pick(300, bowl: nil, links: nil).bowl, .none)
        XCTAssertEqual(pick(160, bowl: 30, links: nil), .init(bowl: .whole, links: false), "a short bowl is never cut")
    }

    /// The Mac's row: the parts of the line give way in the order of `choose` (bowl, then links, then time) and none
    /// resists harder than the table holds the cell at its column's width. The links at 740 widened the cell past its
    /// row, the line then measured narrower and hid them, then wider again, until AppKit ended the app with an
    /// exception in layout (crash reports of 2026-12-02 13:10–13:19, a running appointment with six linked entries).
    func testAppointmentLinePartsNeverWidenTheMacRow() {
        XCTAssertLessThan(AppointmentLine.bowlResistance, AppointmentLine.linksResistance)
        XCTAssertLessThan(AppointmentLine.linksResistance, AppointmentLine.timeResistance)
        XCTAssertLessThan(AppointmentLine.timeResistance, AppointmentLine.cellWidthPriority)
        XCTAssertEqual(AppointmentLine.cellWidthPriority, 500, "NSTableView's Cell_Width with automatic row heights")
    }

    func testListRowPartsNeverWidenTheMacRow() {
        let order = [ListRowParts.textResistance, ListRowParts.suggestionResistance, ListRowParts.detailResistance,
                     ListRowParts.stateResistance]
        XCTAssertEqual(order, order.sorted(), "the text gives way first, then the suggestion, the detail, the state")
        XCTAssertEqual(Set(order).count, order.count, "a fixed order: no two give way together")
        for priority in order + [ListRowParts.countResistance] {
            XCTAssertLessThan(priority, AppointmentLine.cellWidthPriority)
        }
    }
}
