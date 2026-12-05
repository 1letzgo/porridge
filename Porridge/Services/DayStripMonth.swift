import Foundation

/// The month view of Today's week strip (owner, 2026-12-04: "Today, kalenderleiste soll zur monatsandicht herunter
/// gezogen werden können"; iPhone and iPad): pulled down, the week grows into the month that holds it, its weeks from
/// the calendar's first weekday (4 to 6 rows, owner, 2026-12-04: "Es wird eine Woche zu viel angezeigt"), the days of
/// the months before and after in its first and last week dimmed. Free of views, so it
/// can be tested; nothing is stored (the month is open only until the strip is pushed up again or the app ends).
extension DayStrip {
    /// The most rows a month view has (a month of 31 days starting late in the week); the cells are built for these.
    static let monthRows = 6

    /// The rows of the month of `month`: the weeks holding at least one of its days (4 to 6), never a week of the next
    /// month's days alone (owner, 2026-12-04: "Es wird eine Woche zu viel angezeigt").
    static func rowCount(ofMonthOf month: Date, calendar: Calendar = .current) -> Int {
        let start = monthStart(of: month, calendar: calendar)
        guard let firstRow = week(containing: start, calendar: calendar).first,
              let days = calendar.range(of: .day, in: .month, for: start)?.count else { return monthRows }
        let lead = calendar.dateComponents([.day], from: firstRow, to: start).day ?? 0
        return min(max((lead + days + 6) / 7, 4), monthRows)
    }

    /// The month pages the month view can be paged through, as months from the month it opened on: two years each way,
    /// as the week pages (`pages`).
    static let monthPages = Array(-24...24)

    /// A month page that exists.
    static func clampedMonthPage(_ page: Int) -> Int {
        min(max(page, monthPages.first ?? 0), monthPages.last ?? 0)
    }

    /// The start of the first day of the month holding `day`.
    static func monthStart(of day: Date, calendar: Calendar = .current) -> Date {
        let parts = calendar.dateComponents([.year, .month], from: day)
        return calendar.date(from: parts).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: day)
    }

    /// The month `months` after the month of `month` (before, when negative), as its first day.
    static func month(_ month: Date, movedBy months: Int, calendar: Calendar = .current) -> Date {
        let start = monthStart(of: month, calendar: calendar)
        return calendar.date(byAdding: .month, value: months, to: start).map { monthStart(of: $0, calendar: calendar) } ?? start
    }

    /// How many months the month of `other` is after the month of `day` (0: the same month).
    static func months(from day: Date, to other: Date, calendar: Calendar = .current) -> Int {
        let from = calendar.dateComponents([.year, .month], from: day)
        let to = calendar.dateComponents([.year, .month], from: other)
        return ((to.year ?? 0) - (from.year ?? 0)) * 12 + (to.month ?? 0) - (from.month ?? 0)
    }

    /// Whether `day` lies in the month of `month`.
    static func isDay(_ day: Date, inMonthOf month: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, equalTo: month, toGranularity: .month)
    }

    /// The days of the month view of the month holding `day`: its weeks (`rowCount`) from the week of its first day
    /// (the calendar's first weekday), each day as its start; the days before the first and after the last belong to
    /// the months around it.
    static func monthGrid(for day: Date, calendar: Calendar = .current) -> [Date] {
        let first = week(containing: monthStart(of: day, calendar: calendar), calendar: calendar).first
            ?? calendar.startOfDay(for: day)
        return (0..<(rowCount(ofMonthOf: day, calendar: calendar) * 7)).map { TodayDay.step(first, by: $0, calendar: calendar) }
    }

    /// The row (from 0) of the month view of `month` that holds the week of `day`; nil when that week is not in it.
    static func row(ofWeekOf day: Date, inMonthOf month: Date, calendar: Calendar = .current) -> Int? {
        let grid = monthGrid(for: month, calendar: calendar)
        guard let weekStart = week(containing: day, calendar: calendar).first,
              let index = grid.firstIndex(where: { calendar.isDate($0, inSameDayAs: weekStart) }) else { return nil }
        return index / 7
    }

    /// The month a week (or the strip's five days) opens on: the month of the day shown when it is among them, else the
    /// month of the day in their middle (a week across two months opens on the month most of it belongs to).
    static func monthToOpen(days: [Date], shown: Date, calendar: Calendar = .current) -> Date {
        if days.contains(where: { calendar.isDate($0, inSameDayAs: shown) }) { return monthStart(of: shown, calendar: calendar) }
        let middle = days.isEmpty ? shown : days[days.count / 2]
        return monthStart(of: middle, calendar: calendar)
    }

    /// Where the month was opened from: its month, the day of the week it opened from, the day shown then.
    struct MonthOpening: Equatable {
        var month: Date
        var week: Date
        var shown: Date
    }

    /// The day whose week is active when the month is pushed up again, the week the strip closes onto (owner,
    /// 2026-12-05: "Wenn dann wieder eingeklappt wird, sollte zur dann aktiven Woche gewechselt werden"): opened and
    /// closed on the same month with no other day picked, the week it opened from; else the week of the day shown when
    /// that day is of the month in sight; else today's week when today is of it; else the month's first week (that of
    /// its 1st). The day shown is never changed by it.
    static func activeWeek(monthInSight: Date, shown: Date, today: Date, opening: MonthOpening? = nil,
                           calendar: Calendar = .current) -> Date {
        if let opening, calendar.isDate(opening.month, equalTo: monthInSight, toGranularity: .month),
           calendar.isDate(opening.shown, inSameDayAs: shown) {
            return calendar.startOfDay(for: opening.week)
        }
        if isDay(shown, inMonthOf: monthInSight, calendar: calendar) { return calendar.startOfDay(for: shown) }
        if isDay(today, inMonthOf: monthInSight, calendar: calendar) { return calendar.startOfDay(for: today) }
        return monthStart(of: monthInSight, calendar: calendar)
    }

    /// Where a drag of the strip lets go: open (the month) or closed (the week). `progress` 0 is the week, 1 the month;
    /// `velocity` in progress per second (positive: pulling down). A flick decides by its direction; a slow release
    /// by where it is, as if it went on a little (the finger's speed for a fifth of a second).
    static func snapsOpen(progress: Double, velocity: Double) -> Bool {
        if velocity > flickVelocity { return true }
        if velocity < -flickVelocity { return false }
        return progress + velocity * 0.2 >= 0.5
    }

    /// A drag faster than this (progress per second) is a flick: it opens or closes whatever way it went.
    static let flickVelocity = 1.2

    /// "December 2026": the month and year as the month view's head writes it, in the device's language.
    static func monthTitle(_ month: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        return formatter.string(from: month)
    }
}
