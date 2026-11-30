import XCTest
@testable import Porridge

/// Today's week strip (`DayStrip`): the week by the calendar's first weekday, paging and the narrow five days, the dots
/// of each day, late to-dos and the ring of what is done only on today.
@MainActor
final class DayStripTests: XCTestCase {
    private func berlin(firstWeekday: Int = 2) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        berlin().date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func keys(_ days: [Date], _ calendar: Calendar) -> [String] {
        days.map { Todos.dueKey($0, calendar: calendar) }
    }

    private func todo(_ title: String, due: String?, done: Date? = nil) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.todoState = done == nil ? .open : .done
        note.todoDoneAt = done
        note.todoDueDay = due
        note.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        return note
    }

    private func appointment(_ title: String, _ start: Date, minutes: Int = 30, allDay: Bool = false) -> CalendarAppointment {
        CalendarAppointment(id: title, title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                            isAllDay: allDay, calendarName: "Test")
    }

    // MARK: Days

    func testTheWeekStartsOnTheCalendarsFirstWeekday() {
        let monday = berlin(firstWeekday: 2)
        XCTAssertEqual(keys(DayStrip.week(containing: date(2026, 12, 2, 15), calendar: monday), monday),
                       ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"])
        let sunday = berlin(firstWeekday: 1)
        XCTAssertEqual(keys(DayStrip.week(containing: date(2026, 12, 2, 15), calendar: sunday), sunday),
                       ["2026-11-29", "2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05"])
        // The first day of the week belongs to its own week.
        XCTAssertEqual(keys(DayStrip.week(containing: date(2026, 11, 30), calendar: monday), monday).first, "2026-11-30")
        XCTAssertEqual(keys(DayStrip.week(containing: date(2026, 12, 6, 23, 59), calendar: monday), monday).last, "2026-12-06")
    }

    func testTheWeekCrossesTheYearAndTheClockChange() {
        let calendar = berlin()
        XCTAssertEqual(keys(DayStrip.week(containing: date(2026, 12, 31), calendar: calendar), calendar),
                       ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"])
        // 25 October 2026 has 25 hours: still seven days, each at its midnight.
        let october = DayStrip.week(containing: date(2026, 10, 22), calendar: calendar)
        XCTAssertEqual(keys(october, calendar), ["2026-10-19", "2026-10-20", "2026-10-21", "2026-10-22", "2026-10-23", "2026-10-24", "2026-10-25"])
        XCTAssertTrue(october.allSatisfy { calendar.component(.hour, from: $0) == 0 })
    }

    /// The strip's pages (owner, 2026-11-29: the strip scrolls a week at a time): a page is a number of weeks from the
    /// day shown; a day chosen in the picker is in its own week, which the strip then shows as its page 0.
    func testWeekPagesAndTheWeekOfAChosenDay() {
        let calendar = berlin()
        let shown = date(2026, 11, 30) // a Monday
        XCTAssertEqual(DayStrip.weeks(from: shown, to: date(2026, 12, 6), calendar: calendar), 0, "Sunday of the same week")
        XCTAssertEqual(DayStrip.weeks(from: shown, to: date(2026, 12, 7), calendar: calendar), 1)
        XCTAssertEqual(DayStrip.weeks(from: shown, to: date(2026, 11, 29), calendar: calendar), -1, "the Sunday before")
        // Across the year and the spring clock change (a week of 167 hours).
        XCTAssertEqual(DayStrip.weeks(from: shown, to: date(2027, 1, 4), calendar: calendar), 5)
        XCTAssertEqual(DayStrip.weeks(from: date(2027, 3, 22), to: date(2027, 3, 29), calendar: calendar), 1)
        // Page n shows the week n weeks on, and the week of a chosen day is the page that holds it.
        let chosen = date(2027, 1, 6)
        let page = DayStrip.weeks(from: shown, to: chosen, calendar: calendar)
        XCTAssertTrue(DayStrip.days(around: shown, weeks: page, calendar: calendar).contains(calendar.startOfDay(for: chosen)))
        XCTAssertEqual(DayStrip.days(around: chosen, calendar: calendar), DayStrip.week(containing: chosen, calendar: calendar))
        // The pages end two years each way; the strip's actions stay at the ends.
        XCTAssertEqual(DayStrip.pages.first, -104)
        XCTAssertEqual(DayStrip.pages.last, 104)
        XCTAssertEqual(DayStrip.clampedPage(105), 104)
        XCTAssertEqual(DayStrip.clampedPage(-200), -104)
        XCTAssertEqual(DayStrip.clampedPage(3), 3)
    }

    func testPagingAWeekAndTheNarrowFiveDays() {
        let calendar = berlin()
        let wednesday = date(2026, 12, 2)
        XCTAssertEqual(keys(DayStrip.days(around: wednesday, weeks: 1, calendar: calendar), calendar).first, "2026-12-07")
        XCTAssertEqual(keys(DayStrip.days(around: wednesday, weeks: -1, calendar: calendar), calendar).first, "2026-11-23")
        XCTAssertEqual(keys(DayStrip.days(around: wednesday, narrow: true, calendar: calendar), calendar),
                       ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05"])
        XCTAssertEqual(keys(DayStrip.days(around: wednesday, weeks: 1, narrow: true, calendar: calendar), calendar).first, "2026-12-08")
    }

    // MARK: Weekend and paging (owner, 2026-11-29: "Markiere Wochenende und optimiere scroll Verhalten")

    /// The weekend is the calendar's (`isDateInWeekend`), not fixed weekdays; Saturday and Sunday side by side share one
    /// wash, each alone at an end of a week that begins on Sunday.
    func testTheWeekendAsTheCalendarHasItAndItsWash() {
        let monday = berlin(firstWeekday: 2)
        let week = DayStrip.marks(for: DayStrip.week(containing: date(2026, 12, 2), calendar: monday), notes: [], appointments: [],
                                  now: date(2026, 12, 2, 9), calendar: monday)
        XCTAssertEqual(week.map(\.isWeekend), [false, false, false, false, false, true, true])
        XCTAssertEqual(DayStrip.weekendShapes(week), [nil, nil, nil, nil, nil,
                                                      DayStrip.WeekendShape(joinsPrevious: false, joinsNext: true),
                                                      DayStrip.WeekendShape(joinsPrevious: true, joinsNext: false)])
        let sunday = berlin(firstWeekday: 1)
        let us = DayStrip.marks(for: DayStrip.week(containing: date(2026, 12, 2), calendar: sunday), notes: [], appointments: [],
                                now: date(2026, 12, 2, 9), calendar: sunday)
        XCTAssertEqual(DayStrip.weekendShapes(us), [DayStrip.WeekendShape(), nil, nil, nil, nil, nil, DayStrip.WeekendShape()])
        // Five days ending on Saturday: its wash is its own.
        let narrow = DayStrip.marks(for: DayStrip.days(around: date(2026, 12, 2), narrow: true, calendar: monday), notes: [],
                                    appointments: [], now: date(2026, 12, 2, 9), calendar: monday)
        XCTAssertEqual(DayStrip.weekendShapes(narrow).last, DayStrip.WeekendShape())
    }

    /// The page in sight from where the strip is scrolled to, and how it goes back to the week of the day shown (a press
    /// on Today): from where it really is, a week or two sliding, further or with Reduce Motion at once (owner,
    /// 2026-11-30).
    func testThePageInSightAndTheWayBack() {
        let first = DayStrip.pages.first ?? 0
        XCTAssertEqual(DayStrip.page(atOffset: Double(-first) * 440, width: 440), 0, "page 0 at its own place")
        XCTAssertEqual(DayStrip.page(atOffset: Double(-first) * 440 + 250, width: 440), 1, "more than half of the next week")
        XCTAssertEqual(DayStrip.page(atOffset: Double(-first) * 440 - 100, width: 440), 0)
        XCTAssertEqual(DayStrip.page(atOffset: 0, width: 440), first)
        XCTAssertEqual(DayStrip.page(atOffset: 1_000_000, width: 440), DayStrip.pages.last, "within the pages")
        XCTAssertEqual(DayStrip.page(atOffset: 500, width: 0), 0, "no width yet")
        XCTAssertEqual(DayStrip.move(from: 0, to: 0, reduceMotion: false), .stay)
        XCTAssertEqual(DayStrip.move(from: 1, to: 0, reduceMotion: false), .slide, "the strip paged a week on, today shown")
        XCTAssertEqual(DayStrip.move(from: -2, to: 0, reduceMotion: false), .slide)
        XCTAssertEqual(DayStrip.move(from: 3, to: 0, reduceMotion: false), .jump, "further at once")
        XCTAssertEqual(DayStrip.move(from: 1, to: 0, reduceMotion: true), .jump, "Reduce Motion")
    }

    /// The index the strip draws its dots from (worked out once, not per week page) gives what `marks` gave before: an
    /// appointment counts on every day it runs into, one of no length on its own day, an all-day one on its day only.
    func testTheIndexCountsAppointmentsOnEveryDayTheyRunInto() {
        let calendar = berlin()
        let now = date(2026, 11, 30, 9)
        let appointments = [
            appointment("Overnight", date(2026, 12, 1, 22), minutes: 4 * 60),
            appointment("Moment", date(2026, 12, 3, 10), minutes: 0),
            appointment("All day", date(2026, 12, 4), minutes: 24 * 60, allDay: true),
            appointment("Trip", date(2026, 12, 5, 8), minutes: 3 * 24 * 60),
        ]
        let notes = [todo("Due", due: "2026-12-02"), todo("Late", due: "2026-11-20")]
        let index = DayStrip.index(notes: notes, appointments: appointments, now: now, calendar: calendar)
        XCTAssertEqual(index.appointmentsByDay["2026-12-01"], 1)
        XCTAssertEqual(index.appointmentsByDay["2026-12-02"], 1, "past midnight")
        XCTAssertEqual(index.appointmentsByDay["2026-12-03"], 1)
        XCTAssertEqual(index.appointmentsByDay["2026-12-04"], 1)
        XCTAssertEqual(index.appointmentsByDay["2026-12-07"], 1, "a trip over three days")
        XCTAssertEqual(index.appointmentsByDay["2026-12-08"], 1, "ends 8:00 on its fourth day")
        XCTAssertEqual(index.overdue, 1)
        let days = DayStrip.week(containing: now, calendar: calendar) + DayStrip.days(around: now, weeks: 1, calendar: calendar)
        XCTAssertEqual(DayStrip.marks(for: days, index: index, calendar: calendar),
                       DayStrip.marks(for: days, notes: notes, appointments: appointments, now: now, calendar: calendar))
        XCTAssertEqual(DayStrip.marks(for: days, index: index, calendar: calendar).map(\.appointments),
                       [0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0])
    }

    /// The appointments counted per day in the background (`appointmentCounts`, with the calendar's reading on the
    /// iPhone) give the same index as counting them with the to-dos.
    func testAppointmentsCountedApartGiveTheSameIndex() {
        let calendar = berlin()
        let now = date(2026, 11, 30, 9)
        let appointments = [
            appointment("Overnight", date(2026, 12, 1, 22), minutes: 4 * 60),
            appointment("Trip", date(2026, 12, 5, 8), minutes: 3 * 24 * 60),
        ]
        let notes = [todo("Due", due: "2026-12-02"), todo("Late", due: "2026-11-20")]
        let counts = DayStrip.appointmentCounts(appointments, calendar: calendar)
        XCTAssertEqual(DayStrip.index(notes: notes, appointmentsByDay: counts, now: now, calendar: calendar),
                       DayStrip.index(notes: notes, appointments: appointments, now: now, calendar: calendar))
        XCTAssertEqual(counts["2026-12-02"], 1)
        XCTAssertEqual(counts.values.reduce(0, +), 6)
    }

    // MARK: Dots and ring

    func testDotsOfEachDayAndLateOnesOnlyToday() {
        let calendar = berlin()
        let now = date(2026, 11, 30, 9)
        let notes = [
            todo("Today", due: "2026-11-30"),
            todo("Late", due: "2026-11-28"),
            todo("Thursday", due: "2026-12-03"),
            todo("Thursday too", due: "2026-12-03"),
            todo("Done Thursday", due: "2026-12-03", done: date(2026, 11, 29, 10)),
            todo("No day", due: nil),
        ]
        let deleted = todo("Gone", due: "2026-12-01")
        deleted.deletedAt = now
        let appointments = [
            appointment("Sync", date(2026, 11, 30, 10)),
            appointment("Trip", date(2026, 12, 4), minutes: 2 * 24 * 60, allDay: true),
        ]
        let days = DayStrip.marks(for: DayStrip.week(containing: now, calendar: calendar), notes: notes + [deleted],
                                  appointments: appointments, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.due), [1, 0, 0, 2, 0, 0, 0])
        XCTAssertEqual(days.map(\.appointments), [1, 0, 0, 0, 1, 1, 0], "an all-day appointment of two days on both")
        XCTAssertEqual(days.map(\.overdue), [1, 0, 0, 0, 0, 0, 0], "late ones only on today")
        XCTAssertNil(days[3].progress, "no ring but today's")
        // Seen from Thursday, Monday's late one is no longer marked.
        let later = DayStrip.marks(for: DayStrip.week(containing: now, calendar: calendar), notes: notes, appointments: [],
                                   now: date(2026, 12, 3, 9), calendar: calendar)
        XCTAssertEqual(later.map(\.overdue), [0, 0, 0, 2, 0, 0, 0], "on Thursday the ones of Monday and before are late")
        XCTAssertEqual(later.map(\.appointments), [0, 0, 0, 0, 0, 0, 0], "without the calendars no navy dots")
    }

    func testTodaysRingCountsWhatIsDoneWithRounds() {
        let calendar = berlin()
        let now = date(2026, 11, 30, 18)
        let done = todo("Done", due: "2026-11-30", done: date(2026, 11, 30, 9))
        let doneYesterday = todo("Old", due: "2026-11-29", done: date(2026, 11, 29, 9))
        let repeating = todo("Water plants", due: "2026-12-01")
        repeating.logDoneRound(date(2026, 11, 30, 7))
        let notes = [done, doneYesterday, repeating, todo("Open", due: "2026-11-30"), todo("Late", due: "2026-11-27"),
                     todo("Tomorrow", due: "2026-12-01")]
        let today = DayStrip.marks(for: [calendar.startOfDay(for: now)], notes: notes, appointments: [], now: now, calendar: calendar)[0]
        XCTAssertEqual(today.progress, DayStrip.Progress(done: 2, total: 4), "done today: one to-do and one round; open by today: two")
        XCTAssertEqual(today.progress?.fraction ?? 0, 0.5, accuracy: 0.001)
        let empty = DayStrip.marks(for: [calendar.startOfDay(for: now)], notes: [todo("Tomorrow", due: "2026-12-01")],
                                   appointments: [], now: now, calendar: calendar)[0]
        XCTAssertNil(empty.progress, "no ring without a to-do of today")
        let allDone = DayStrip.marks(for: [calendar.startOfDay(for: now)], notes: [done], appointments: [], now: now, calendar: calendar)[0]
        XCTAssertEqual(allDone.progress?.fraction, 1)
    }

    func testVoiceOverReadsTheDay() {
        let calendar = berlin()
        let now = date(2026, 11, 30, 9)
        var day = DayStrip.Day(date: date(2026, 11, 30))
        day.appointments = 3
        day.due = 1
        day.progress = DayStrip.Progress(done: 2, total: 5)
        XCTAssertEqual(DayStrip.accessibilityLabel(day, now: now, calendar: calendar, locale: Locale(identifier: "en_US")),
                       "Monday, November 30, today, 3 appointments, 1 to-do due, 2 of 5 done")
        let thursday = DayStrip.Day(date: date(2026, 12, 3))
        XCTAssertEqual(DayStrip.accessibilityLabel(thursday, now: now, calendar: calendar, locale: Locale(identifier: "en_US")),
                       "Thursday, December 3")
        XCTAssertEqual(DayStrip.weekday(date(2026, 12, 3), calendar: calendar, locale: Locale(identifier: "en_US")), "THU")
        XCTAssertEqual(DayStrip.number(date(2026, 12, 3), calendar: calendar), "3")
    }

    /// A day chosen in the strip goes back to today only when a new calendar day begins (Mac: it jumped back within
    /// seconds whenever today was read or set again).
    func testANewDayOnlyWhenTheCalendarDayChanges() {
        let calendar = berlin()
        let monday = date(2026, 11, 30, 0)
        XCTAssertFalse(TodayDay.isNewDay(monday, after: nil, calendar: calendar), "nothing seen yet")
        XCTAssertFalse(TodayDay.isNewDay(monday, after: monday, calendar: calendar), "the same day read again")
        XCTAssertFalse(TodayDay.isNewDay(date(2026, 11, 30, 23, 59), after: monday, calendar: calendar))
        XCTAssertTrue(TodayDay.isNewDay(date(2026, 12, 1, 0), after: monday, calendar: calendar), "midnight")
    }

    // MARK: The mark of the day shown

    /// The mark around weekday and number (owner, 2026-11-30, from a screenshot: "Die Markierung des aktiven Tages"):
    /// within the day with its ring of what is done on the narrowest phone (iPhone SE, 375 pt: seven days of about 51 pt)
    /// and on a wide iPad column, the dots under it inside the day, the strip as high as before.
    func testTheMarkFitsTheDayWithItsRingAndTheDots() {
        let height = DayStripUIView.height - 6
        XCTAssertEqual(DayStripUIView.height, 6 + DayStripDayView.weekdayFont.lineHeight + 3 + 44 + 3 + 5 + 6 + 6, accuracy: 0.01,
                       "the strip kept its height")
        for width in [(375.0 - 20) / 7, (440.0 - 20) / 7, 120] {
            let day = CGRect(x: 0, y: 0, width: width, height: height)
            let mark = DayStripDayView.markRect(in: day)
            let ring = mark.insetBy(dx: -DayStripDayView.ringOutset - 1.25, dy: -DayStripDayView.ringOutset - 1.25)
            XCTAssertTrue(day.contains(ring), "the ring leaves a day of \(width) pt")
            XCTAssertLessThanOrEqual(mark.width, DayStripDayView.markWidth)
            XCTAssertGreaterThanOrEqual(mark.height, DayStripDayView.weekdayFont.lineHeight + DayStripDayView.numberFont.lineHeight + 12,
                                        "weekday and number both inside")
            let dotsBottom = mark.maxY + DayStripDayView.ringOutset + 3 + 5
            XCTAssertLessThanOrEqual(dotsBottom, day.maxY - 4, "the dots stay inside the weekend's wash")
            XCTAssertEqual(mark.minY - DayStripDayView.ringOutset, day.maxY - dotsBottom, accuracy: 1.5, "in the middle of the day")
        }
    }

    /// The ring of what is done starts in the middle of the mark's top edge, as the circle's did at its top.
    func testTheMarkPathStartsAtTheTopMiddle() {
        let rect = CGRect(x: 10, y: 20, width: 40, height: 48)
        let path = DayStripDayView.markPath(rect, radius: 12)
        XCTAssertEqual(path.currentPoint.x, rect.midX, accuracy: 0.01)
        XCTAssertEqual(path.boundingBoxOfPath.integral, rect)
    }
}
