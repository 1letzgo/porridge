import Foundation

/// The rounds of a repeating to-do that were done (owner, 2026-11-28, "todo auch mit mehr Funktionen", part T7). A
/// repeating to-do is never done itself: ticking it moves it on to its next due day (`Todos.rollOver`). So that the
/// "Done Today" still shows what was done, every round ticked is written into the mark `@doneLog`: ISO 8601 moments in UTC
/// ("2026-11-28T14:03:12Z"), comma separated, oldest first, the last 30 (`limit`). A plain day ("2026-11-28", as an
/// older or other version may write) counts as noon of that day. Undo of the tick puts back the mark as it was
/// (`EntrySnapshot` keeps `todoSuggestionsRaw`). No field of its own; a to-do turned back into a note loses it.
enum TodoDoneLog {
    /// The most rounds kept: older ones fall away.
    static let limit = 30

    /// The moments in the stored text, oldest first; what cannot be read is left out.
    /// Read once per stored text and calendar: Today counts what was done at each drawing (code review, 2026-11-30).
    static func dates(_ raw: String?, calendar: Calendar = .current) -> [Date] {
        guard let raw, !raw.isEmpty else { return [] }
        let key = "\(calendar.identifier)|\(calendar.timeZone.identifier)|\(raw)" as NSString
        if let known = read.object(forKey: key) as? [Date] { return known }
        let dates = raw.split(separator: ",").compactMap { date(String($0).trimmingCharacters(in: .whitespaces), calendar: calendar) }
        read.setObject(dates as NSArray, forKey: key)
        return dates
    }

    /// The moments read, by calendar and stored text (thread-safe).
    private nonisolated(unsafe) static let read: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 2000
        return cache
    }()

    /// The stored text with `date` added at the end; only the last `limit` stay.
    static func appending(_ date: Date, to raw: String?, calendar: Calendar = .current) -> String {
        var all = dates(raw, calendar: calendar).map(text)
        all.append(text(date))
        return all.suffix(limit).joined(separator: ",")
    }

    /// One moment as stored: its whole second, the fraction cut off (never rounded up), so a moment and the one read
    /// back are in the same second.
    static func text(_ date: Date) -> String {
        moment.string(from: wholeSecond(date))
    }

    /// `date` with the fraction of its second cut off (towards the past, also before 1970).
    static func wholeSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    private static func date(_ text: String, calendar: Calendar) -> Date? {
        if let date = moment.date(from: text) { return date }
        // A day alone: noon of it, so it is on that day in any zone near the device's.
        guard let day = Todos.dueDate(text, calendar: calendar) else { return nil }
        return calendar.date(byAdding: .hour, value: 12, to: day)
    }

    private static let moment: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

extension Note {
    /// When the rounds of this to-do were done (`TodoDoneLog`), oldest first; empty for a note.
    var todoDoneLog: [Date] {
        isTodo ? TodoDoneLog.dates(mark(.doneLog)) : []
    }

    /// Writes a round done into the log (`Todos.rollOver`).
    func logDoneRound(_ date: Date) {
        setMark(.doneLog, TodoDoneLog.appending(date, to: mark(.doneLog)))
    }
}
