import Foundation

/// The day strip of the Today page: seven days, the week of the day shown (first weekday as the device's calendar says),
/// under Today's bar. Each day carries up to three dots (navy: appointments, green: to-dos due, red: late to-dos, today
/// only), today a green ring of what is done of it. Free of views and of the shared calendar, so it can be tested; the
/// iPhone, the iPad and the Mac draw it from here. Nothing is stored: everything comes from the to-dos' due days, their
/// done days (`todoDoneAt`, `@doneLog`) and the calendar as read.
enum DayStrip {
    /// What a day of the strip shows.
    struct Day: Equatable, Identifiable {
        /// The start of the day.
        var date: Date
        /// The appointments on the day (all-day ones and those that begin, run or end on it).
        var appointments = 0
        /// The open to-dos due on exactly this day.
        var due = 0
        /// Today only: the open to-dos due before today.
        var overdue = 0
        /// Today only: what is done of today, "2 of 5"; nil without a to-do of today (no ring then).
        var progress: Progress?

        /// A day of the weekend as the calendar has it (`Calendar.isDateInWeekend`: Saturday and Sunday in most places,
        /// not in all): set apart in the strip, quietly.
        var isWeekend = false

        var id: Date { date }
        var hasAppointments: Bool { appointments > 0 }
        var hasDue: Bool { due > 0 }
        var hasOverdue: Bool { overdue > 0 }
    }

    /// Today's ring: the to-dos done today against those done today and still open by today.
    struct Progress: Equatable {
        var done: Int
        var total: Int
        /// 0…1.
        var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
    }

    /// Below this width (pt) of the list column the strip has five days (yesterday to three days on, around the day
    /// shown) instead of the week.
    static let fiveDayWidth: Double = 300

    /// The seven days of the week holding `day`, from the calendar's first weekday (Monday in Germany, Sunday in the
    /// US), each as its start.
    static func week(containing day: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: start)
        let back = (weekday - calendar.firstWeekday + 7) % 7
        let first = TodayDay.step(start, by: -back, calendar: calendar)
        return (0..<7).map { TodayDay.step(first, by: $0, calendar: calendar) }
    }

    /// The week pages the strip can be scrolled through, as weeks from the day shown: two years each way (the strip
    /// starts again at 0 whenever another day is shown).
    static let pages = Array(-104...104)

    /// A page that exists (the strip's Previous Week / Next Week at either end stays there).
    static func clampedPage(_ page: Int) -> Int {
        min(max(page, pages.first ?? 0), pages.last ?? 0)
    }

    /// How many weeks the week of `other` is from the week of `day` (the calendar's weeks; 0: the same week). The page of
    /// the strip that shows `other` while `day` is shown.
    static func weeks(from day: Date, to other: Date, calendar: Calendar = .current) -> Int {
        guard let from = week(containing: day, calendar: calendar).first, let to = week(containing: other, calendar: calendar).first else { return 0 }
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return Int((Double(days) / 7).rounded())
    }

    /// The days of the strip: the week of `day` moved by `weeks` (swiping the strip); when narrow, five days from the day
    /// before `day` (moved by `weeks` too).
    static func days(around day: Date, weeks: Int = 0, narrow: Bool = false, calendar: Calendar = .current) -> [Date] {
        let moved = TodayDay.step(day, by: weeks * 7, calendar: calendar)
        guard narrow else { return week(containing: moved, calendar: calendar) }
        return (-1...3).map { TodayDay.step(moved, by: $0, calendar: calendar) }
    }

    /// What the dots and today's ring of any day are read from, worked out once per change of the entries or the
    /// calendar (one pass over the to-dos, one over the appointments) instead of once per week page drawn: paging the
    /// strip then only looks days up (owner, 2026-11-30: "Ganzer Bereich des datumsverschieben ist aktuell noch sehr
    /// ruckelig"; a drag built its pages up to 22 times, each going through every entry). Equatable, so the strip and its
    /// pages are drawn again only when something they show changed.
    struct Index: Equatable {
        /// Today (its key, "yyyy-MM-dd").
        var todayKey = ""
        /// The open to-dos due on each day, by its key.
        var dueByDay: [String: Int] = [:]
        /// The open to-dos due before today.
        var overdue = 0
        /// The appointments on each day, by its key (all-day ones and those that begin, run or end on it).
        var appointmentsByDay: [String: Int] = [:]
        /// Today's ring.
        var todayProgress: Progress?
    }

    /// An appointment longer than this many days counts on its first days only (no loop through years).
    static let longestAppointmentDays = 400

    /// The index of the strip (`Index`). `appointments` may hold those of any days (one reading of the calendar for the
    /// whole strip, `TodayCalendar.windowAppointments`); declined ones must be left out already, and without access to
    /// the calendars it is empty (only green dots).
    static func index(notes: [Note], appointments: [CalendarAppointment], now: Date, calendar: Calendar = .current) -> Index {
        var index = Index()
        index.todayKey = Todos.dueKey(now, calendar: calendar)
        // One pass over the to-dos: how many open ones are due on each day.
        for note in notes where note.isTodo && !note.isDone && !note.isDeleted {
            guard let due = note.todoDue else { continue }
            index.dueByDay[due, default: 0] += 1
            if due < index.todayKey { index.overdue += 1 }
        }
        // One pass over the appointments: each counts on the day it begins and on every later day it still runs into (an
        // appointment of no length still belongs to the day it is on).
        for appointment in appointments {
            var day = calendar.startOfDay(for: appointment.start)
            var count = 0
            repeat {
                index.appointmentsByDay[Todos.dueKey(day, calendar: calendar), default: 0] += 1
                day = TodayDay.step(day, by: 1, calendar: calendar)
                count += 1
            } while day < appointment.end && count < longestAppointmentDays
        }
        let todayStart = calendar.startOfDay(for: now)
        let todayEnd = TodayDay.step(todayStart, by: 1, calendar: calendar)
        let done = TodayPlan.doneCount(notes) { $0 >= todayStart && $0 < todayEnd }
        let open = (index.dueByDay[index.todayKey] ?? 0) + index.overdue
        if done + open > 0 { index.todayProgress = Progress(done: done, total: done + open) }
        return index
    }

    /// The dots and today's ring of `days`, looked up in the index.
    static func marks(for days: [Date], index: Index, calendar: Calendar = .current) -> [Day] {
        days.map { start in
            let dayStart = calendar.startOfDay(for: start)
            let key = Todos.dueKey(dayStart, calendar: calendar)
            var day = Day(date: dayStart)
            day.isWeekend = calendar.isDateInWeekend(dayStart)
            day.appointments = index.appointmentsByDay[key] ?? 0
            day.due = index.dueByDay[key] ?? 0
            if key == index.todayKey {
                day.overdue = index.overdue
                day.progress = index.todayProgress
            }
            return day
        }
    }

    /// The dots and today's ring of `days` (`index` and `marks(for:index:)` in one).
    static func marks(for days: [Date], notes: [Note], appointments: [CalendarAppointment], now: Date,
                      calendar: Calendar = .current) -> [Day] {
        marks(for: days, index: index(notes: notes, appointments: appointments, now: now, calendar: calendar), calendar: calendar)
    }

    /// How a weekend day's wash joins its neighbours: Saturday and Sunday side by side share one wash (rounded at its
    /// outer ends); a weekend day alone at an end of the strip (Sunday first in the US) has its own.
    struct WeekendShape: Equatable {
        var joinsPrevious = false
        var joinsNext = false
    }

    /// The wash of each day of the strip, nil for a weekday.
    static func weekendShapes(_ days: [Day]) -> [WeekendShape?] {
        days.indices.map { index in
            guard days[index].isWeekend else { return nil }
            return WeekendShape(joinsPrevious: index > 0 && days[index - 1].isWeekend,
                                joinsNext: index < days.count - 1 && days[index + 1].isWeekend)
        }
    }

    // MARK: Paging (iPhone, iPad)

    /// The part of the strip's width a slow drag must carry a week before it lets go for the strip to page (both ways).
    static let pagingDistance = 1.0 / 3
    /// A flick faster than this (strip widths a second) pages whatever the distance.
    static let pagingFlick = 0.5
    /// Another day shown up to this many weeks away: the strip slides there; further, it is there at once.
    static let slidingWeeks = 2

    /// The page the strip settles on after a drag that began on `start`: `travelled` is where the drag would come to
    /// rest, in strip widths from `start` (negative: back), `velocity` the flick in strip widths a second. One page at
    /// most either way, so a quick swipe never skips a week; within `pages`.
    static func settledPage(from start: Int, travelled: Double, velocity: Double) -> Int {
        let step: Int
        if abs(velocity) >= pagingFlick {
            step = velocity > 0 ? 1 : -1
        } else if travelled >= pagingDistance {
            step = 1
        } else if travelled <= -pagingDistance {
            step = -1
        } else {
            step = 0
        }
        return clampedPage(start + step)
    }

    /// The page in sight (within `pages`) when the strip is scrolled to `offset` (pt from the first page's start), each
    /// page `width` wide: the one most of the width shows.
    static func page(atOffset offset: Double, width: Double) -> Int {
        guard width > 0 else { return 0 }
        return clampedPage(Int((offset / width).rounded()) + (pages.first ?? 0))
    }

    /// How the strip goes to the week of another day shown (or back to it, a press on Today).
    enum Move: Equatable {
        /// It is there already.
        case stay
        /// It slides there (a week or two away).
        case slide
        /// It is there at once (further away, or with Reduce Motion: no ride through many weeks).
        case jump
    }

    /// How the strip goes from the page in sight to `target`. Measured from where the strip really is, not from a page
    /// it was last told to show: a press on Today while the strip was paged away by a drag must always bring it back.
    static func move(from current: Int, to target: Int, reduceMotion: Bool) -> Move {
        if current == target { return .stay }
        return !reduceMotion && abs(target - current) <= slidingWeeks ? .slide : .jump
    }

    /// "MON": the short weekday as the strip writes it.
    static func weekday(_ day: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        formatter("EEE", calendar: calendar, locale: locale).string(from: day)
            .replacingOccurrences(of: ".", with: "").uppercased(with: locale)
    }

    /// "30": the day of the month.
    static func number(_ day: Date, calendar: Calendar = .current) -> String {
        "\(calendar.component(.day, from: day))"
    }

    /// What VoiceOver reads for a day: "Monday, 30 November, today, 3 appointments, 3 to-dos due, 2 overdue, 2 of 5
    /// done" (only what there is).
    static func accessibilityLabel(_ day: Day, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let sameYear = calendar.component(.year, from: day.date) == calendar.component(.year, from: now)
        var parts = [formatter(sameYear ? "EEEEdMMMM" : "EEEEdMMMMy", calendar: calendar, locale: locale).string(from: day.date)]
        if TodayDay.isToday(day.date, now: now, calendar: calendar) { parts.append(String(localized: "today")) }
        if day.appointments > 0 {
            parts.append(day.appointments == 1 ? String(localized: "1 appointment") : String(localized: "\(day.appointments) appointments"))
        }
        if day.due > 0 { parts.append(day.due == 1 ? String(localized: "1 to-do due") : String(localized: "\(day.due) to-dos due")) }
        if day.overdue > 0 { parts.append(String(localized: "\(day.overdue) overdue")) }
        if let progress = day.progress { parts.append(String(localized: "\(progress.done) of \(progress.total) done")) }
        return parts.joined(separator: ", ")
    }

    /// The strip's date formatters, made once per template, calendar and locale (making one is slow, and a week page
    /// asked for two per day).
    private static func formatter(_ template: String, calendar: Calendar, locale: Locale) -> DateFormatter {
        let key = "\(template)|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(calendar.firstWeekday)|\(locale.identifier)"
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let known = formatters[key] { return known }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatters[key] = formatter
        return formatter
    }

    private nonisolated(unsafe) static var formatters: [String: DateFormatter] = [:]
    private static let formatterLock = NSLock()
}
