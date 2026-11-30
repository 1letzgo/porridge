import Foundation

/// The bars of Today's timeline (owner, 2026-11-30, from a screenshot: "Die Markierung des aktiven Tages. Und die Art der
/// Timeline Aufbau Markierung"): every row at a time (an appointment, a to-do with a reminder) has a rounded bar between
/// its time and its content, over the whole height of the row and of the entries linked under an appointment. Between
/// two of them a thin line in the bar's track: solid when the next begins as the earlier ones end (or before: they
/// overlap; a gap under `joinTolerance` counts as joined), dashed with the free time ("30m", "2h 15m") when there is
/// time between. No line before the first and after the last, no now line; all-day appointments and Any Time stay out.
/// Only values here, worked out once with the plan (`TodayPlan.track`); iPhone, iPad and Mac draw them.
enum TimelineTrack {
    /// How the bar of a row meets the one of the next row.
    enum Link: Hashable {
        /// The next begins as an earlier one ends, or before.
        case joined
        /// Free time between them, in whole minutes.
        case free(minutes: Int)
    }

    /// A gap shorter than this is drawn as joined (a meeting that starts two minutes later).
    static let joinTolerance: TimeInterval = 5 * 60

    /// The links of one row at a time: to the row before and to the row after (nil: none, the first or the last).
    struct Mark: Hashable {
        var above: Link?
        var below: Link?
    }

    /// Where a bar takes its color from.
    enum Tint: Hashable {
        /// The appointment's calendar ("#1BADF8", `CalendarAppointment.calendarColor`).
        case calendar(String)
        /// An appointment filed into a bowl, its calendar's color unknown.
        case bowl
        /// An appointment of no bowl, its calendar's color unknown: the appointments' navy.
        case appointment
        /// A to-do with a time: its kind's color.
        case kind(EntryKindColor)
    }

    /// The bar of one row: its color, paler once over, whether it begins and ends in this row (an appointment with
    /// entries under it runs on through their rows), and the lines into the gap above and below it.
    struct Bar: Hashable {
        var tint: Tint
        var isOver = false
        var startsHere = true
        var endsHere = true
        var above: Link?
        var below: Link?
    }

    /// The link from what ended at `end` (the latest end of the rows before) to a row starting at `start`.
    static func link(after end: Date, to start: Date) -> Link {
        let gap = start.timeIntervalSince(end)
        guard gap >= joinTolerance else { return .joined }
        return .free(minutes: Int((gap / 60).rounded(.down)))
    }

    /// The marks of the timeline's rows at a time, by the item's id. A row's span: an appointment from its start to
    /// its end, a to-do only its moment. A row is joined to the one before when it begins before the latest end of all
    /// rows before it (an appointment from 9:00 to 12:00 holds a to-do at 10:00 and joins one at 11:30).
    static func marks(_ items: [TodayPlan.Item]) -> [String: Mark] {
        var spans: [(id: String, start: Date, end: Date)] = []
        for item in items {
            switch item {
            case .allDay: continue
            case .appointment(let appointment, _, _, _): spans.append((item.id, appointment.start, max(appointment.start, appointment.end)))
            case .todo(_, let at): spans.append((item.id, at, at))
            }
        }
        var marks: [String: Mark] = [:]
        var latestEnd: Date?
        for (index, span) in spans.enumerated() {
            var mark = Mark()
            if let latestEnd {
                let link = link(after: latestEnd, to: span.start)
                mark.above = link
                marks[spans[index - 1].id]?.below = link
            }
            marks[span.id] = mark
            latestEnd = max(latestEnd ?? span.end, span.end)
        }
        return marks
    }

    /// The color of an appointment's bar: its calendar's, else the bowls' violet when it is filed into one, else navy.
    static func tint(calendarColor: String?, hasBowl: Bool) -> Tint {
        if let calendarColor, Self.rgb(calendarColor) != nil { return .calendar(calendarColor) }
        return hasBowl ? .bowl : .appointment
    }

    /// The bars of an item's rows: the item's own, then one per entry linked under it (the bar runs on through them and
    /// ends in the last). Nil for an all-day appointment.
    static func bars(for item: TodayPlan.Item, mark: Mark?, tint: Tint, now: Date) -> [Bar]? {
        let isOver: Bool
        let linkedCount: Int
        switch item {
        case .allDay: return nil
        case .appointment(_, let linked, _, let over):
            isOver = over
            linkedCount = linked.count
        case .todo(_, let at):
            isOver = at < now
            linkedCount = 0
        }
        var bars = [Bar(tint: tint, isOver: isOver, startsHere: true, endsHere: linkedCount == 0, above: mark?.above,
                        below: linkedCount == 0 ? mark?.below : nil)]
        for index in 0..<linkedCount {
            let isLast = index == linkedCount - 1
            bars.append(Bar(tint: tint, isOver: isOver, startsHere: false, endsHere: isLast, below: isLast ? mark?.below : nil))
        }
        return bars
    }

    /// The free time as the line says it: "30m", "2h 15m", "3h" (English, narrow units of the system's formatter).
    static func freeText(minutes: Int, locale: Locale = Locale(identifier: "en_US")) -> String {
        var style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .narrow)
        style.locale = locale
        return Duration.seconds(minutes * 60).formatted(style)
    }

    /// The free time for VoiceOver: "30 minutes free", "2 hours, 15 minutes free".
    static func freeLabel(minutes: Int, locale: Locale = Locale(identifier: "en_US")) -> String {
        var style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        style.locale = locale
        return String(localized: "\(Duration.seconds(minutes * 60).formatted(style)) free")
    }

    /// "#1BADF8" as red, green and blue from 0 to 1; nil for anything else.
    static func rgb(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// Red, green and blue from 0 to 1 as "#1BADF8".
    static func hex(red: Double, green: Double, blue: Double) -> String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}
