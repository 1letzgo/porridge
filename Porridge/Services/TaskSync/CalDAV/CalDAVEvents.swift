import Foundation

// Appointments (`VEVENT`) of a CalDAV calendar as the app's `CalendarAppointment`s: dates with their time zones,
// all-day and several days, declined and cancelled ones left out, and repeating ones rolled out over a window, by the
// server (`<C:expand>`) where it can, else here (`RecurrenceRule`) for the usual rules.

// MARK: - Repeat rules

/// The part of RFC 5545 rules rolled out here: DAILY, WEEKLY (with BYDAY of plain weekdays), MONTHLY (with
/// BYMONTHDAY), YEARLY (on the start's day, or the months of BYMONTH), INTERVAL, COUNT, UNTIL. Anything else
/// (BYSETPOS, BYWEEKNO, BYYEARDAY, BYHOUR…, BYDAY with a number or outside WEEKLY, negative days) is not: such a
/// series shows only its first occurrence.
struct RecurrenceRule: Hashable, Sendable {
    enum Frequency: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    var frequency: Frequency
    var interval = 1
    var count: Int?
    var until: Date?
    /// Weekdays as `Calendar` numbers (1 Sunday … 7 Saturday).
    var weekdays: [Int] = []
    var monthDays: [Int] = []
    var months: [Int] = []

    /// nil: a rule that is not rolled out here.
    static func parse(_ text: String, zone: TimeZone) -> RecurrenceRule? {
        var parts: [String: String] = [:]
        for part in text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "RRULE:", with: "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            guard pair.count == 2 else { return nil }
            parts[pair[0]] = pair[1]
        }
        guard let freq = parts.removeValue(forKey: "FREQ").flatMap(Frequency.init) else { return nil }
        var rule = RecurrenceRule(frequency: freq)
        if let interval = parts.removeValue(forKey: "INTERVAL") {
            guard let n = Int(interval), n >= 1 else { return nil }
            rule.interval = n
        }
        if let count = parts.removeValue(forKey: "COUNT") {
            guard let n = Int(count), n >= 1 else { return nil }
            rule.count = n
        }
        if let until = parts.removeValue(forKey: "UNTIL") {
            guard let date = ICalendar.instant(ICalProperty("UNTIL", until), zone: zone)?.date else { return nil }
            // A date only: the whole day counts.
            rule.until = until.contains("T") ? date : date.addingTimeInterval(86400 - 1)
        }
        _ = parts.removeValue(forKey: "WKST")
        if let days = parts.removeValue(forKey: "BYDAY") {
            guard freq == .weekly else { return nil }
            let names = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
            var list: [Int] = []
            for day in days.split(separator: ",") {
                guard let n = names[String(day)] else { return nil }
                list.append(n)
            }
            rule.weekdays = list
        }
        if let days = parts.removeValue(forKey: "BYMONTHDAY") {
            guard freq == .monthly else { return nil }
            let list = days.split(separator: ",").compactMap { Int($0) }
            guard !list.isEmpty, list.allSatisfy({ (1...31).contains($0) }) else { return nil }
            rule.monthDays = list
        }
        if let months = parts.removeValue(forKey: "BYMONTH") {
            guard freq == .yearly else { return nil }
            let list = months.split(separator: ",").compactMap { Int($0) }
            guard !list.isEmpty, list.allSatisfy({ (1...12).contains($0) }) else { return nil }
            rule.months = list
        }
        guard parts.isEmpty else { return nil }
        return rule
    }

    /// The starts of the occurrences from `start` (the first one) that begin before `end`, in the series' time zone (a
    /// time of day stays the same across a change of summer time). `count` counts from the first occurrence.
    func occurrences(from start: Date, zone: TimeZone, after windowStart: Date = .distantPast, until end: Date, limit: Int = 5000) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)
        func at(_ day: Date) -> Date? {
            calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
        }
        var result: [Date] = []
        var produced = 0
        let last = min(end, until ?? .distantFuture)
        func take(_ date: Date) -> Bool {
            guard date >= start else { return true }
            guard date <= last, produced < (count ?? .max), result.count < limit else { return false }
            produced += 1
            // Counted from the first, kept from the window on (with a week to spare for long ones).
            if date >= windowStart.addingTimeInterval(-7 * 86400) { result.append(date) }
            return true
        }
        let startDay = calendar.startOfDay(for: start)
        var step = 0
        loop: while step < 100_000 {
            defer { step += 1 }
            switch frequency {
            case .daily:
                guard let day = calendar.date(byAdding: .day, value: step * interval, to: startDay), let date = at(day) else { break loop }
                if !take(date) { break loop }
            case .weekly:
                guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: startDay)?.start,
                      let week = calendar.date(byAdding: .day, value: 7 * step * interval, to: weekStart) else { break loop }
                let days = weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays
                // Monday first.
                let ordered = days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }
                for weekday in ordered {
                    let offset = (weekday + 5) % 7
                    guard let day = calendar.date(byAdding: .day, value: offset, to: week), let date = at(day) else { continue }
                    if !take(date) { break loop }
                }
            case .monthly:
                guard let monthStart = calendar.dateInterval(of: .month, for: startDay)?.start,
                      let month = calendar.date(byAdding: .month, value: step * interval, to: monthStart),
                      let length = calendar.range(of: .day, in: .month, for: month)?.count else { break loop }
                let days = monthDays.isEmpty ? [calendar.component(.day, from: start)] : monthDays.sorted()
                for d in days where d <= length {
                    guard let day = calendar.date(byAdding: .day, value: d - 1, to: month), let date = at(day) else { continue }
                    if !take(date) { break loop }
                }
                if month > last { break loop }
            case .yearly:
                let startParts = calendar.dateComponents([.year, .month, .day], from: start)
                let year = (startParts.year ?? 0) + step * interval
                let months = months.isEmpty ? [startParts.month ?? 1] : months.sorted()
                for m in months {
                    var c = DateComponents(year: year, month: m, day: startParts.day)
                    c.hour = time.hour; c.minute = time.minute; c.second = time.second
                    guard let date = calendar.date(from: c), calendar.component(.day, from: date) == startParts.day else { continue }
                    if !take(date) { break loop }
                }
                if let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)), first > last { break loop }
            }
        }
        return result
    }
}

// MARK: - Dates

extension ICalendar {
    /// A DATE or DATE-TIME as a moment: a date at its start in `zone` (an all-day day), a UTC time, a time in its TZID,
    /// a floating time (or one whose TZID the system does not know) in `zone`.
    static func instant(_ property: ICalProperty, zone: TimeZone) -> (date: Date, isDate: Bool)? {
        let value = property.value.trimmingCharacters(in: .whitespaces)
        let digits = value.filter(\.isNumber)
        guard digits.count >= 8, let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.dropFirst(6).prefix(2)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        let isDate = property.param("VALUE")?.uppercased() == "DATE" || !value.contains("T")
        if isDate {
            calendar.timeZone = zone
            return calendar.date(from: DateComponents(year: year, month: month, day: day)).map { ($0, true) }
        }
        let hour = Int(digits.dropFirst(8).prefix(2)) ?? 0, minute = Int(digits.dropFirst(10).prefix(2)) ?? 0
        let second = Int(digits.dropFirst(12).prefix(2)) ?? 0
        if value.hasSuffix("Z") {
            calendar.timeZone = TimeZone(identifier: "UTC")!
        } else if let tzid = property.param("TZID")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")), let known = TimeZone(identifier: tzid) {
            calendar.timeZone = known
        } else {
            calendar.timeZone = zone
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)).map { ($0, false) }
    }

    /// The time zone a DATE-TIME is in (for rolling out a series): its TZID, UTC, or `zone`.
    static func zoneOf(_ property: ICalProperty, default zone: TimeZone) -> TimeZone {
        if property.value.hasSuffix("Z") { return TimeZone(identifier: "UTC")! }
        if let tzid = property.param("TZID")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")), let known = TimeZone(identifier: tzid) {
            return known
        }
        return zone
    }

    /// "PT1H30M", "P1D", "P2W", "-PT15M" in seconds.
    static func duration(_ text: String) -> TimeInterval? {
        var value = text.trimmingCharacters(in: .whitespaces).uppercased()
        var sign: Double = 1
        if value.hasPrefix("-") { sign = -1; value.removeFirst() } else if value.hasPrefix("+") { value.removeFirst() }
        guard value.hasPrefix("P") else { return nil }
        value.removeFirst()
        var total: Double = 0
        var number = ""
        var inTime = false
        for c in value {
            if c == "T" { inTime = true; continue }
            if c.isNumber { number.append(c); continue }
            guard let n = Double(number) else { return nil }
            number = ""
            switch (c, inTime) {
            case ("W", _): total += n * 7 * 86400
            case ("D", _): total += n * 86400
            case ("H", true): total += n * 3600
            case ("M", true): total += n * 60
            case ("S", true): total += n
            default: return nil
            }
        }
        return sign * total
    }
}

// MARK: - Appointments

enum CalDAVEvents {
    /// Where a calendar's appointments come from: its id in the app (`caldav:<account>:<path>`), name and color.
    struct Source: Hashable, Sendable {
        var calendarID: String
        var calendarName: String
        var colorHex: String?
        /// The account's user, to find the user among the invited (an address; a declined invitation is left out).
        var user: String?
    }

    /// Series that could not be rolled out here (their first occurrence only), for diagnostics and tests.
    nonisolated(unsafe) static var notRolledOut: [String] = []

    /// The appointments of resources between two moments: occurrences overlapping the window, cancelled ones and
    /// those the user declined left out.
    static func appointments(_ resources: [CalDAVResource], source: Source, from start: Date, to end: Date,
                             zone: TimeZone = .current) -> [CalendarAppointment] {
        var result: [CalendarAppointment] = []
        for resource in resources {
            guard let calendar = ICalendar.parse(resource.data) else { continue }
            let events = calendar.components.filter { $0.name == "VEVENT" }
            let masters = events.filter { $0.property("RECURRENCE-ID") == nil }
            let overrides = events.filter { $0.property("RECURRENCE-ID") != nil }
            var replaced = Set<Date>()
            for event in overrides {
                if let id = event.property("RECURRENCE-ID").flatMap({ ICalendar.instant($0, zone: zone)?.date }) { replaced.insert(id) }
                if let one = appointment(event, source: source, start: nil, zone: zone, repeats: true), overlaps(one, start, end) {
                    result.append(one)
                }
            }
            for master in masters {
                guard let dtstart = master.property("DTSTART"), let first = ICalendar.instant(dtstart, zone: zone) else { continue }
                let rules = master.all("RRULE")
                guard !rules.isEmpty else {
                    if let one = appointment(master, source: source, start: nil, zone: zone, repeats: false), overlaps(one, start, end) {
                        result.append(one)
                    }
                    continue
                }
                let seriesZone = first.isDate ? zone : ICalendar.zoneOf(dtstart, default: zone)
                guard rules.count == 1, let rule = RecurrenceRule.parse(rules[0].value, zone: seriesZone) else {
                    notRolledOut.append(master.property("UID")?.value ?? "")
                    if let one = appointment(master, source: source, start: nil, zone: zone, repeats: true), overlaps(one, start, end) {
                        result.append(one)
                    }
                    continue
                }
                let length = duration(master, start: first.date, isDate: first.isDate, zone: zone)
                let excluded = Set(master.all("EXDATE").flatMap { property in
                    property.value.split(separator: ",").compactMap { part in
                        ICalendar.instant(ICalProperty("EXDATE", String(part), params: property.params), zone: zone)?.date
                    }
                })
                for occurrence in rule.occurrences(from: first.date, zone: seriesZone, after: start, until: end) {
                    guard !excluded.contains(occurrence), !replaced.contains(occurrence),
                          occurrence.addingTimeInterval(max(length, 1)) > start else { continue }
                    if let one = appointment(master, source: source, start: occurrence, zone: zone, repeats: true) {
                        result.append(one)
                    }
                }
            }
        }
        return result.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    private static func overlaps(_ appointment: CalendarAppointment, _ start: Date, _ end: Date) -> Bool {
        appointment.start < end && max(appointment.end, appointment.start.addingTimeInterval(1)) > start
    }

    /// How long an occurrence lasts: DTEND minus DTSTART, else DURATION, else a day (all day) or nothing.
    private static func duration(_ event: ICalComponent, start: Date, isDate: Bool, zone: TimeZone) -> TimeInterval {
        if let end = event.property("DTEND").flatMap({ ICalendar.instant($0, zone: zone) }) { return max(0, end.date.timeIntervalSince(start)) }
        if let value = event.property("DURATION")?.value, let seconds = ICalendar.duration(value) { return max(0, seconds) }
        return isDate ? 86400 : 0
    }

    /// One occurrence (`start`: of a series; nil: the event's own DTSTART); nil when it is cancelled or declined.
    static func appointment(_ event: ICalComponent, source: Source, start: Date?, zone: TimeZone, repeats: Bool) -> CalendarAppointment? {
        guard event.property("STATUS")?.value.uppercased() != "CANCELLED",
              let dtstart = event.property("DTSTART"), let first = ICalendar.instant(dtstart, zone: zone) else { return nil }
        let begin = start ?? first.date
        let length = duration(event, start: first.date, isDate: first.isDate, zone: zone)
        let uid = event.property("UID")?.value ?? UUID().uuidString
        let user = source.user?.lowercased()
        let attendees = event.all("ATTENDEE")
        func address(_ property: ICalProperty) -> String {
            property.value.lowercased().replacingOccurrences(of: "mailto:", with: "")
        }
        let me = user.flatMap { mine in attendees.first { address($0) == mine } }
        if me?.param("PARTSTAT")?.uppercased() == "DECLINED" { return nil }
        var people = attendees.filter { property in
            if let me, property == me { return false }
            let type = property.param("CUTYPE")?.uppercased()
            return type != "ROOM" && type != "RESOURCE"
        }
        if let organizer = event.property("ORGANIZER"), address(organizer) != user, !people.contains(where: { address($0) == address(organizer) }) {
            people.insert(organizer, at: 0)
        }
        let names = people.compactMap { MeetingAlerts.attendeeName(name: $0.param("CN")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")), address: $0.value) }
        let location = event.property("LOCATION")?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = event.property("SUMMARY")?.text ?? ""
        return CalendarAppointment(
            id: uid + "|" + String(Int(begin.timeIntervalSince1970)),
            title: title.isEmpty ? String(localized: "Untitled") : title,
            start: begin, end: begin.addingTimeInterval(length), isAllDay: first.isDate,
            calendarName: source.calendarName, calendarID: source.calendarID,
            attendees: MeetingAlerts.unique(names),
            videoURL: MeetingAlerts.videoLink(in: [event.property("URL")?.value, location, event.property("DESCRIPTION")?.text]),
            isDeclined: false, externalID: uid, location: location.flatMap { $0.isEmpty ? nil : $0 },
            repeats: repeats, calendarColor: source.colorHex
        )
    }
}
