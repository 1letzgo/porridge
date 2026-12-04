import XCTest
@testable import Porridge

/// The month view of Today's strip (`DayStrip` month, owner 2026-12-04): the grid of a month by the calendar's first
/// weekday with the days of the months around it, the row of a week, the month a week opens on, the week it closes onto,
/// and where a drag lets go.
@MainActor
final class DayStripMonthTests: XCTestCase {
    private func berlin(firstWeekday: Int = 2) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        berlin().date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func keys(_ days: [Date], _ calendar: Calendar) -> [String] {
        days.map { Todos.dueKey($0, calendar: calendar) }
    }

    // MARK: The grid

    func testTheGridStartsOnTheFirstWeekdayWithTheDaysOfTheMonthBefore() {
        let monday = berlin(firstWeekday: 2)
        // December 2026 begins on a Tuesday: Monday 30 November comes first.
        let grid = DayStrip.monthGrid(for: date(2026, 12, 17, 15), calendar: monday)
        XCTAssertEqual(grid.count, 35)
        XCTAssertEqual(keys(Array(grid.prefix(7)), monday),
                       ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"])
        // Five rows: the last week ends with three days of January (dimmed in the view); no week of January's days alone
        // (owner, 2026-12-04: "Es wird eine Woche zu viel angezeigt").
        XCTAssertEqual(Todos.dueKey(grid.last!, calendar: monday), "2027-01-03")
        XCTAssertFalse(DayStrip.isDay(grid[0], inMonthOf: date(2026, 12, 1), calendar: monday))
        XCTAssertTrue(DayStrip.isDay(grid[1], inMonthOf: date(2026, 12, 1), calendar: monday))
        XCTAssertTrue(grid.allSatisfy { monday.component(.hour, from: $0) == 0 })

        let sunday = berlin(firstWeekday: 1)
        let us = DayStrip.monthGrid(for: date(2026, 12, 17), calendar: sunday)
        XCTAssertEqual(Todos.dueKey(us[0], calendar: sunday), "2026-11-29")
        XCTAssertEqual(Todos.dueKey(us.last!, calendar: sunday), "2027-01-02")
    }

    func testAMonthStartingOnTheFirstWeekdayHasNoDaysBefore() {
        let calendar = berlin()
        // 1 February 2027 is a Monday: four weeks, February alone.
        let grid = DayStrip.monthGrid(for: date(2027, 2, 14), calendar: calendar)
        XCTAssertEqual(grid.count, 28)
        XCTAssertEqual(Todos.dueKey(grid[0], calendar: calendar), "2027-02-01")
        XCTAssertEqual(Todos.dueKey(grid.last!, calendar: calendar), "2027-02-28")
    }

    func testAMonthHasTheWeeksThatHoldItsDays() {
        let monday = berlin(firstWeekday: 2)
        let sunday = berlin(firstWeekday: 1)
        func rows(_ year: Int, _ month: Int, _ calendar: Calendar) -> Int {
            DayStrip.rowCount(ofMonthOf: date(year, month, 10), calendar: calendar)
        }
        // February 2027 begins on a Monday: four weeks with Monday first, five with Sunday first.
        XCTAssertEqual(rows(2027, 2, monday), 4)
        XCTAssertEqual(rows(2027, 2, sunday), 5)
        // December 2026 (Tuesday the 1st): five either way.
        XCTAssertEqual(rows(2026, 12, monday), 5)
        XCTAssertEqual(rows(2026, 12, sunday), 5)
        // August 2026 begins on a Saturday and has 31 days: six with Monday first, six with Sunday first too.
        XCTAssertEqual(rows(2026, 8, monday), 6)
        XCTAssertEqual(rows(2026, 8, sunday), 6)
        // November 2026 begins on a Sunday: six with Monday first, five with Sunday first.
        XCTAssertEqual(rows(2026, 11, monday), 6)
        XCTAssertEqual(rows(2026, 11, sunday), 5)
        // February 2026 begins on a Sunday: four with Sunday first.
        XCTAssertEqual(rows(2026, 2, sunday), 4)
        // The grid has the rows, and its last row always holds a day of the month.
        for month in 1...12 {
            for calendar in [monday, sunday] {
                let grid = DayStrip.monthGrid(for: date(2027, month, 1), calendar: calendar)
                XCTAssertEqual(grid.count, rows(2027, month, calendar) * 7)
                XCTAssertTrue(grid.suffix(7).contains { DayStrip.isDay($0, inMonthOf: date(2027, month, 1), calendar: calendar) })
            }
        }
    }

    func testTheGridKeepsWholeDaysAcrossTheClockChange() {
        let calendar = berlin()
        // 25 October 2026 has 25 hours.
        let grid = DayStrip.monthGrid(for: date(2026, 10, 10), calendar: calendar)
        XCTAssertEqual(Set(keys(grid, calendar)).count, 35)
        XCTAssertTrue(grid.allSatisfy { calendar.component(.hour, from: $0) == 0 })
        XCTAssertTrue(keys(grid, calendar).contains("2026-10-25"))
        XCTAssertTrue(keys(grid, calendar).contains("2026-10-26"))
    }

    // MARK: Rows and months

    func testTheRowOfAWeek() {
        let calendar = berlin()
        let december = date(2026, 12, 1)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 11, 30), inMonthOf: december, calendar: calendar), 0)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 12, 4, 12), inMonthOf: december, calendar: calendar), 0)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 12, 7), inMonthOf: december, calendar: calendar), 1)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 12, 31), inMonthOf: december, calendar: calendar), 4)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2027, 1, 3), inMonthOf: december, calendar: calendar), 4)
        // The week of January's days alone is no row of December.
        XCTAssertNil(DayStrip.row(ofWeekOf: date(2027, 1, 6), inMonthOf: december, calendar: calendar))
        // With Sunday first the same day can sit in another row.
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 12, 6), inMonthOf: december, calendar: berlin(firstWeekday: 1)), 1)
        XCTAssertEqual(DayStrip.row(ofWeekOf: date(2026, 12, 6), inMonthOf: december, calendar: calendar), 0)
    }

    func testTheMonthAWeekOpensOn() {
        let calendar = berlin()
        let week = DayStrip.week(containing: date(2026, 12, 30), calendar: calendar) // 28 Dec to 3 Jan
        // The day shown in it decides.
        XCTAssertEqual(Todos.dueKey(DayStrip.monthToOpen(days: week, shown: date(2027, 1, 2), calendar: calendar), calendar: calendar), "2027-01-01")
        XCTAssertEqual(Todos.dueKey(DayStrip.monthToOpen(days: week, shown: date(2026, 12, 29), calendar: calendar), calendar: calendar), "2026-12-01")
        // Paged away from the day shown: the month of the week's middle day (Thursday 31 December).
        XCTAssertEqual(Todos.dueKey(DayStrip.monthToOpen(days: week, shown: date(2026, 11, 3), calendar: calendar), calendar: calendar), "2026-12-01")
    }

    func testMonthsCountAcrossTheYear() {
        let calendar = berlin()
        XCTAssertEqual(DayStrip.months(from: date(2026, 12, 31), to: date(2027, 1, 1), calendar: calendar), 1)
        XCTAssertEqual(DayStrip.months(from: date(2026, 12, 1), to: date(2026, 2, 28), calendar: calendar), -10)
        XCTAssertEqual(Todos.dueKey(DayStrip.month(date(2026, 12, 15), movedBy: 2, calendar: calendar), calendar: calendar), "2027-02-01")
        XCTAssertEqual(Todos.dueKey(DayStrip.month(date(2026, 3, 31), movedBy: -1, calendar: calendar), calendar: calendar), "2026-02-01")
        XCTAssertEqual(DayStrip.clampedMonthPage(99), DayStrip.monthPages.last)
    }

    func testTheWeekItClosesOnto() {
        let calendar = berlin()
        let december = date(2026, 12, 1)
        // Still on the month it opened on: back to the week it opened from.
        XCTAssertEqual(Todos.dueKey(DayStrip.weekToClose(monthInSight: december, openedMonth: december, openedWeek: date(2026, 12, 16),
                                                         shown: date(2026, 12, 2), calendar: calendar), calendar: calendar), "2026-12-16")
        // Paged to another month that holds the day shown (a day tapped there): its week.
        XCTAssertEqual(Todos.dueKey(DayStrip.weekToClose(monthInSight: date(2027, 1, 1), openedMonth: december, openedWeek: date(2026, 12, 16),
                                                         shown: date(2027, 1, 20), calendar: calendar), calendar: calendar), "2027-01-20")
        // Paged to a month without it: the month's first week.
        XCTAssertEqual(Todos.dueKey(DayStrip.weekToClose(monthInSight: date(2027, 3, 1), openedMonth: december, openedWeek: date(2026, 12, 16),
                                                         shown: date(2026, 12, 2), calendar: calendar), calendar: calendar), "2027-03-01")
    }

    // MARK: Letting go

    func testASlowReleaseSnapsToTheNearerEnd() {
        XCTAssertFalse(DayStrip.snapsOpen(progress: 0.3, velocity: 0))
        XCTAssertTrue(DayStrip.snapsOpen(progress: 0.6, velocity: 0))
        XCTAssertTrue(DayStrip.snapsOpen(progress: 0.5, velocity: 0))
        // A little speed carries it over the middle.
        XCTAssertTrue(DayStrip.snapsOpen(progress: 0.4, velocity: 0.8))
        XCTAssertFalse(DayStrip.snapsOpen(progress: 0.6, velocity: -0.8))
    }

    func testAFlickGoesItsWay() {
        XCTAssertTrue(DayStrip.snapsOpen(progress: 0.1, velocity: 2))
        XCTAssertFalse(DayStrip.snapsOpen(progress: 0.9, velocity: -2))
    }

    func testTheMonthTitleComesFromTheDateFormatter() {
        let calendar = berlin()
        XCTAssertEqual(DayStrip.monthTitle(date(2026, 12, 1), calendar: calendar, locale: Locale(identifier: "en_US")), "December 2026")
        XCTAssertEqual(DayStrip.monthTitle(date(2026, 12, 1), calendar: calendar, locale: Locale(identifier: "de_DE")), "Dezember 2026")
    }

    // MARK: Geometry

    func testTheWeeksRowLinesUpWithTheMonthsRow() {
        // The month is taller than the week, and its numbers sit in the middle of each row's mark.
        XCTAssertGreaterThan(DayStripUIView.monthHeight(rows: 4), DayStripUIView.height)
        XCTAssertEqual(DayStripUIView.height(at: 0, rows: 5), DayStripUIView.collapsedHeight)
        XCTAssertEqual(DayStripUIView.height(at: 1, rows: 5), DayStripUIView.monthHeight(rows: 5) + DayStripUIView.grabberHeight)
        // A month of four weeks is a row lower than one of five.
        XCTAssertEqual(DayStripUIView.monthHeight(rows: 5) - DayStripUIView.monthHeight(rows: 4), DayStripUIView.monthRowHeight)
        XCTAssertEqual(DayStripUIView.monthHeight, DayStripUIView.monthHeight(rows: 6))
        let row = DayStripDayView.markRect(in: CGRect(x: 0, y: 0, width: 50, height: DayStripUIView.monthRowHeight), style: .month)
        XCTAssertEqual(DayStripDayView.numberCenter(height: DayStripUIView.monthRowHeight, style: .month), row.midY, accuracy: 1)
        let ringAndDots = row.maxY + DayStripDayView.ringOutset + 3 + 5
        XCTAssertLessThanOrEqual(ringAndDots, DayStripUIView.monthRowHeight, "the dots fit in the row")
        XCTAssertEqual(DayStripUIView.monthNumberCenter(row: 2) - DayStripUIView.monthNumberCenter(row: 1), DayStripUIView.monthRowHeight)
    }
}
