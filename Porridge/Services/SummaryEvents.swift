import Foundation
import SwiftData

/// One appointment of a summary offered for the calendar: "Dentist | 2026-12-09 14:00–15:00 | Praxis Weber".
struct EventSuggestion: Equatable, Identifiable {
    /// The stored key (`SummaryEvents.key`): "@event:" + the start + the title's key.
    var key: String
    var title: String
    var start: Date
    /// Timed: the end (one hour after the start when none is named). All day: the start of the day after the last
    /// day (exclusive, as in iCalendar).
    var end: Date
    var isAllDay: Bool
    var location: String?
    /// What else the line says (names, "with picnic"), for the appointment's notes.
    var notes: String?
    /// Index of the line in the summary.
    var line: Int

    var id: String { key }

    /// The last day of an all-day appointment (its end is exclusive).
    func lastDay(calendar: Calendar = .current) -> Date {
        isAllDay ? calendar.date(byAdding: .day, value: -1, to: end) ?? start : end
    }
}

/// The appointments of a summary: the "Appointments" section the model writes for notes, meetings, files and shared
/// text (never for a saved web page), one line each, read here and offered on the summary tab. Nothing is written to
/// a calendar by the app: a tap opens the system's own sheet (iPhone, iPad) or hands an .ics file to Calendar, and
/// the user saves there. What became of a suggestion is kept in `Note.todoSuggestionsRaw` under "@event:" keys, so
/// no new field is needed.
enum SummaryEvents {
    static let added = "added"
    static let dismissed = "dismissed"
    static let keyPrefix = "@event:"
    /// One hour, when the text names no end.
    static let defaultDuration: TimeInterval = 3600

    // MARK: The section

    /// The heading the prompt asks for, in the summary's language.
    static func heading(_ code: String) -> String {
        ["de": "Termine", "fr": "Rendez-vous", "es": "Citas", "it": "Appuntamenti", "nl": "Afspraken",
         "pt": "Compromissos", "pl": "Terminy"][code] ?? "Appointments"
    }

    private static let headingWords = [
        "appointment", "termine", "rendez-vous", "rendez vous", "citas", "appuntament", "afspraken", "compromissos", "terminy",
    ]

    /// Whether a heading (without its "#") names the appointments section.
    static func isHeading(_ heading: String) -> Bool {
        let name = heading.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " *_:"))
        return headingWords.contains { name.hasPrefix($0) || name == $0 }
    }

    /// The lines of the appointments section: its heading and every line under it up to the next heading.
    static func sectionLines(in summary: String) -> (headings: [Int], lines: [Int]) {
        var headings: [Int] = []
        var lines: [Int] = []
        var inside = false
        for (index, raw) in summary.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                inside = isHeading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                if inside { headings.append(index) }
                continue
            }
            // "**Termine:**" written as a paragraph.
            if !line.isEmpty, isLabel(line) {
                inside = true
                headings.append(index)
                continue
            }
            if inside, !line.isEmpty { lines.append(index) }
        }
        return (headings, lines)
    }

    private static func isLabel(_ line: String) -> Bool {
        guard line.count <= 30, line.hasSuffix(":") || line.hasPrefix("**") else { return false }
        return isHeading(line)
    }

    /// The summary as the page shows it: without the appointments section (the card shows what is waiting; the
    /// stored summary, copied or exported, keeps it). The line numbers stay.
    static func withoutSection(_ summary: String) -> String {
        let (headings, lines) = sectionLines(in: summary)
        guard !headings.isEmpty else { return summary }
        var all = summary.components(separatedBy: "\n")
        for index in headings + lines { all[index] = "" }
        return all.joined(separator: "\n")
    }

    // MARK: Reading the appointments

    /// The appointments of a summary, in their order, each once. A line that is also a task of the summary is a
    /// to-do, not an appointment; a line without a date that can be read is left out (nothing is guessed).
    static func parse(_ summary: String, entryDate: Date, calendar: Calendar = .current) -> [EventSuggestion] {
        let lines = summary.components(separatedBy: "\n")
        let taskKeys = SummaryTasks.parse(summary).map { TodoSuggestions.key(TodoSuggestions.split($0.text, meetingDate: entryDate, calendar: calendar).title) }
        var seen = Set<String>()
        var result: [EventSuggestion] = []
        for index in sectionLines(in: summary).lines {
            guard var event = line(lines[index], entryDate: entryDate, calendar: calendar) else { continue }
            let titleKey = TodoSuggestions.key(event.title)
            guard !taskKeys.contains(where: { TodoSuggestions.isSame($0, titleKey) }) else { continue }
            event.line = index
            guard seen.insert(event.key).inserted else { continue }
            result.append(event)
        }
        return result
    }

    /// One line: "- <title> | <when> | <place> | <notes>" as the prompt asks; also "<title> – <when> – <place>", and a
    /// line copied from the document as it stands ("So., 03.01.27 Neujahrstraining, 10 Uhr bis 13 Uhr, Rastede").
    static func line(_ raw: String, entryDate: Date, calendar: Calendar = .current) -> EventSuggestion? {
        var body = raw.trimmingCharacters(in: .whitespaces)
        for mark in ["- ", "* ", "• ", "+ "] where body.hasPrefix(mark) { body = String(body.dropFirst(mark.count)) }
        let digits = body.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3, body.dropFirst(digits.count).hasPrefix(". ") { body = String(body.dropFirst(digits.count + 2)) }
        body = body.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        for mark in ["[ ]", "[x]", "[X]"] where body.hasPrefix(mark) { body = String(body.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces) }
        guard !body.isEmpty else { return nil }

        var title = ""
        var whenText = ""
        var place: String?
        var notes: [String] = []
        if body.contains("|") {
            let parts = body.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            title = parts[0]
            whenText = parts.count > 1 ? parts[1] : ""
            place = parts.count > 2 ? parts[2] : nil
            notes = parts.count > 3 ? Array(parts[3...]) : []
        } else {
            var parts = body.components(separatedBy: " – ").flatMap { $0.components(separatedBy: " — ") }
            if parts.count == 1 { parts = body.components(separatedBy: " - ") }
            parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1, let at = parts.indices.dropFirst().first(where: { when(parts[$0], entryDate: entryDate, calendar: calendar) != nil }) {
                title = parts[0]
                whenText = parts[at]
                var rest = Array(parts[(at + 1)...])
                // "9 Uhr – 19 Uhr": the end was cut off at the dash.
                while let first = rest.first, isTimeOnly(first) {
                    whenText += " - " + first
                    rest.removeFirst()
                }
                place = rest.first
                notes = Array(rest.dropFirst()) + Array(parts[1..<at])
            } else if let copied = copiedLine(body, entryDate: entryDate, calendar: calendar) {
                (title, whenText, place, notes) = copied
            } else {
                return nil
            }
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:–—-"))
        guard !title.isEmpty, let when = when(whenText, entryDate: entryDate, calendar: calendar) else { return nil }
        place = place.map(cleanPlace).flatMap { $0.isEmpty || isPlaceholder($0) ? nil : $0 }
        let note = notes.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,;")) }
            .filter { !$0.isEmpty && !isPlaceholder($0) }.joined(separator: ", ")
        return EventSuggestion(
            key: key(title: title, start: when.start, isAllDay: when.isAllDay, calendar: calendar),
            title: title, start: when.start, end: when.end, isAllDay: when.isAllDay,
            location: place, notes: note.isEmpty ? nil : note, line: 0
        )
    }

    /// A line as a date plan writes it: weekday, date, title, then comma parts with the time and, last, the place.
    /// Parts that are only a time go to the time; parts between the title and the place go to the notes.
    private static func copiedLine(_ body: String, entryDate: Date, calendar: Calendar) -> (String, String, String?, [String])? {
        guard when(body, entryDate: entryDate, calendar: calendar) != nil else { return nil }
        let ns = body as NSString
        // The words of the date: weekday, the date or range, and "von … bis" around it.
        var rest = body
        var dateText = ""
        if let m = leadingDate.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) {
            dateText = ns.substring(with: m.range)
            rest = ns.substring(from: m.range.location + m.range.length)
        } else {
            return nil
        }
        var parts = rest.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let (titleTime, title) = splitTime(parts.removeFirst())
        guard !title.isEmpty else { return nil }
        var whenText = dateText + (titleTime.map { " " + $0 } ?? "")
        var others: [String] = []
        for part in parts {
            let (time, remainder) = splitTime(part)
            if let time { whenText += " " + time }
            if !remainder.isEmpty { others.append(remainder) }
        }
        let place = others.count >= 1 ? others.removeLast() : nil
        return (title, whenText, place, others)
    }

    /// "10 Uhr bis 13 Uhr, Rastede" → the time and what is left ("Rastede"); "18 Uhr Oldenburg" too.
    private static func splitTime(_ part: String) -> (String?, String) {
        let ns = part as NSString
        guard let m = timeSpan.firstMatch(in: part, range: NSRange(location: 0, length: ns.length)) else { return (nil, part) }
        let time = ns.substring(with: m.range)
        let rest = ns.replacingCharacters(in: m.range, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;–—-"))
        return (time, rest)
    }

    private static func isTimeOnly(_ text: String) -> Bool {
        let ns = text as NSString
        guard let m = timeSpan.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return false }
        return ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// "in Hude" is Hude.
    private static func cleanPlace(_ text: String) -> String {
        text.replacingOccurrences(of: #"^(in|im|at|bei|à|en|a|in der|in den)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;.–—-"))
    }

    private static func isPlaceholder(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["-", "–", "—", "?", "n/a", "none", "unknown", "tbd", "keiner", "unbekannt", "ohne", "nicht genannt", "not named"].contains(lower)
            || lower.hasPrefix("<")
    }

    // MARK: When

    struct When: Equatable {
        var start: Date
        var end: Date
        var isAllDay: Bool
    }

    /// The time an appointment line names: a day ("2026-12-09", "09.12.26", "9. Dezember"), several days
    /// ("2027-04-03 – 2027-04-04", "03.-04.04.27", "22.03 bis 02.04.27") and times ("14:00–15:00", "10 Uhr bis 13 Uhr",
    /// "9 Uhr bis So. 16 Uhr", "8 Uhr", "2 pm"). Without a time: all day, the last day included. With one time: one
    /// hour from it. A day without a year is the first such day on or after the entry's day; a year of two digits is
    /// 20yy. Words without a date ("next Friday") give nil: the model is asked to write those as dates.
    static func when(_ text: String, entryDate: Date, calendar: Calendar = .current) -> When? {
        var work = text as NSString
        var days: [(year: Int?, month: Int, day: Int, at: Int)] = []
        func mask(_ range: NSRange) { work = work.replacingCharacters(in: range, with: String(repeating: " ", count: range.length)) as NSString }
        func int(_ m: NSTextCheckingResult, _ i: Int, in s: NSString) -> Int? {
            let r = m.range(at: i)
            return r.location == NSNotFound || r.length == 0 ? nil : Int(s.substring(with: r))
        }
        func year(_ value: Int?) -> Int? { value.map { $0 < 100 ? 2000 + $0 : $0 } }
        for m in iso.matches(in: work as String, range: NSRange(location: 0, length: work.length)) {
            let s = work
            if let y = int(m, 1, in: s), let mo = int(m, 2, in: s), let d = int(m, 3, in: s) { days.append((y, mo, d, m.range.location)) }
        }
        for m in iso.matches(in: work as String, range: NSRange(location: 0, length: work.length)) { mask(m.range) }
        for m in dayRange.matches(in: work as String, range: NSRange(location: 0, length: work.length)) {
            let s = work
            if let d1 = int(m, 1, in: s), let d2 = int(m, 2, in: s), let mo = int(m, 3, in: s) {
                days.append((year(int(m, 4, in: s)), mo, d1, m.range.location))
                days.append((year(int(m, 4, in: s)), mo, d2, m.range.location + 1))
            }
        }
        for m in dayRange.matches(in: work as String, range: NSRange(location: 0, length: work.length)) { mask(m.range) }
        for m in dotted.matches(in: work as String, range: NSRange(location: 0, length: work.length)) {
            let s = work
            if let d = int(m, 1, in: s), let mo = int(m, 2, in: s), (1...12).contains(mo) {
                days.append((year(int(m, 3, in: s)), mo, d, m.range.location))
            }
        }
        for m in dotted.matches(in: work as String, range: NSRange(location: 0, length: work.length)) { mask(m.range) }
        days.sort { $0.at < $1.at }

        var dates: [Date] = []
        if days.isEmpty {
            // "9. Dezember 2026", "December 9": the to-dos' reading of a date.
            guard let key = TodoSuggestions.dueDay(from: text, meetingDate: entryDate, calendar: calendar, strict: true),
                  let day = Todos.dueDate(key, calendar: calendar) else { return nil }
            dates = [day]
            // The words of that date only ("9. Dezember 2026"), so "14 Uhr" after it stays a time.
            if let m = monthWord.firstMatch(in: work as String, range: NSRange(location: 0, length: work.length)) { mask(m.range) }
        } else {
            // A day without a year takes the year of the next day that has one ("22.03 bis 02.04.27").
            for i in days.indices where days[i].year == nil {
                days[i].year = days[(i + 1)...].first { $0.year != nil }?.year
            }
            for (i, d) in days.enumerated() {
                let resolved: Date?
                if let y = d.year {
                    resolved = makeDay(y, d.month, d.day, calendar: calendar)
                } else {
                    resolved = onOrAfter(month: d.month, day: d.day, entryDate: entryDate, calendar: calendar)
                }
                guard var date = resolved else { return nil }
                // "28.12 bis 03.01.27": the first day is in the year before.
                if i == 0, days.count > 1, let next = days[1].year, d.year == next,
                   let last = makeDay(next, days[1].month, days[1].day, calendar: calendar), date > last,
                   let earlier = makeDay(next - 1, d.month, d.day, calendar: calendar) {
                    date = earlier
                }
                dates.append(date)
            }
        }
        guard let firstDay = dates.first, let lastDay0 = dates.last else { return nil }
        let lastDay = max(firstDay, lastDay0)

        var times: [(hour: Int, minute: Int, at: Int)] = []
        for m in clock.matches(in: work as String, range: NSRange(location: 0, length: work.length)) {
            let s = work
            guard var h = int(m, 1, in: s), let mi = int(m, 2, in: s) else { continue }
            let meridiem = m.range(at: 3).length > 0 ? s.substring(with: m.range(at: 3)).lowercased() : nil
            if let meridiem { h = h % 12 + (meridiem.hasPrefix("p") ? 12 : 0) }
            if (0...24).contains(h), (0...59).contains(mi) { times.append((h, mi, m.range.location)) }
        }
        for m in clock.matches(in: work as String, range: NSRange(location: 0, length: work.length)) { mask(m.range) }
        for m in hourWord.matches(in: work as String, range: NSRange(location: 0, length: work.length)) {
            let s = work
            guard var h = int(m, 1, in: s) else { continue }
            let mi = int(m, 2, in: s) ?? 0
            let word = s.substring(with: m.range(at: 3)).lowercased()
            if word.hasPrefix("p") { h = h % 12 + 12 } else if word.hasPrefix("a") { h = h % 12 }
            if (0...24).contains(h), (0...59).contains(mi) { times.append((h, mi, m.range.location)) }
        }
        times.sort { $0.at < $1.at }

        func at(_ day: Date, _ t: (hour: Int, minute: Int, at: Int)) -> Date? {
            calendar.date(byAdding: DateComponents(hour: t.hour, minute: t.minute), to: calendar.startOfDay(for: day))
        }
        guard let first = times.first else {
            guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay)) else { return nil }
            return When(start: calendar.startOfDay(for: firstDay), end: end, isAllDay: true)
        }
        guard let start = at(firstDay, first) else { return nil }
        var end = start.addingTimeInterval(defaultDuration)
        if times.count > 1, let named = at(lastDay, times[times.count - 1]) {
            end = named
            // "22 Uhr bis 2 Uhr": over midnight.
            if end <= start, let next = calendar.date(byAdding: .day, value: 1, to: end) { end = next }
        } else if lastDay > firstDay, let later = calendar.date(byAdding: .day, value: calendar.dateComponents([.day], from: calendar.startOfDay(for: firstDay), to: calendar.startOfDay(for: lastDay)).day ?? 0, to: end) {
            end = later
        }
        return When(start: start, end: end, isAllDay: false)
    }

    private static func re(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: .caseInsensitive) }
    private static let iso = re(#"(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)"#)
    /// "03.-04.04.27", "23.-31.12.2027", "8.–10.7.": two days of one month.
    private static let dayRange = re(#"(?<!\d)(?<!\d\.)(\d{1,2})\.?\s*[-–—]\s*(\d{1,2})\.(\d{1,2})\.?(\d{4}|\d{2})?(?![\d])"#)
    /// "03.01.27", "15.02.2027", "22.03", "28.11.": not a time ("9.30 Uhr").
    private static let dotted = re(#"(?<![\d:])(?<!\d\.)(\d{1,2})\.(\d{1,2})(?:\.(\d{4}|\d{2})(?!\d)|\.|(?![\d.]))(?!\s*(?:uhr|h\b))"#)
    private static let clock = re(#"(?<![\d:.])(\d{1,2}):(\d{2})(?!\d)(?:\s*(am|pm|a\.m\.|p\.m\.))?"#)
    private static let hourWord = re(#"(?<![\d:.])(\d{1,2})(?:\.(\d{2}))?\s*(uhr|h(?![a-z])|am\b|pm\b|a\.m\.|p\.m\.)"#)
    private static let monthWord = re(#"(?<!\d)\d{1,2}(?:st|nd|rd|th|er|º)?\.?\s+(?:de\s+)?\p{L}{3,}\.?(?:\s+(?:de\s+)?\d{4})?|\p{L}{3,}\.?\s+\d{1,2}(?:st|nd|rd|th)?\b,?(?:\s+\d{4})?"#)
    /// The start of a copied plan line: weekday, date or range.
    private static let leadingDate = re(#"^\s*(?:\p{L}{2,3}\.?\s*,?\s*)?(?:\d{4}-\d{1,2}-\d{1,2}|\d{1,2}\.?\s*[-–—]\s*\d{1,2}\.\d{1,2}\.?(?:\d{4}|\d{2})?|\d{1,2}\.\d{1,2}\.?(?:\d{4}|\d{2})?)\s*,?\s*"#)
    /// A time or a span of them in a comma part: "10 Uhr bis 13 Uhr", "9 Uhr – 19 Uhr", "9 Uhr bis So. 16 Uhr", "14:00-15:00".
    private static let timeSpan = re(#"(?<![\p{L}\d.:])\#(time)(?:\s*(?:bis|to|until|-|–|—)\s*(?:\p{L}{2,3}\.\s*)?\#(time))?"#)
    /// One time with its mark: "14:00", "2 pm", "9 Uhr", "9.30 Uhr", "15 h".
    private static let time = #"\d{1,2}(?::\d{2}(?:\s*(?:am|pm)\b)?|(?:[:.]\d{2})?\s*(?:uhr\b|h\b|am\b|pm\b))"#

    private static func makeDay(_ year: Int, _ month: Int, _ day: Int, calendar: Calendar) -> Date? {
        let c = DateComponents(year: year, month: month, day: day)
        guard c.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: c)
    }

    private static func onOrAfter(month: Int, day: Int, entryDate: Date, calendar: Calendar) -> Date? {
        let year = calendar.component(.year, from: entryDate)
        let today = calendar.startOfDay(for: entryDate)
        if let this = makeDay(year, month, day, calendar: calendar), this >= today { return this }
        return makeDay(year + 1, month, day, calendar: calendar)
    }

    // MARK: Showing them

    /// "Sat 3 Jan, 10:00 – 13:00", "Sat 3 Apr, 09:00 – Sun 4 Apr, 16:00", all day "Sat 6 Feb" or "Mon 22 Mar – Fri
    /// 2 Apr"; the year only when it is not this year's.
    static func whenText(_ event: EventSuggestion, now: Date = Date(), calendar: Calendar = .current) -> String {
        func day(_ date: Date) -> String {
            var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
            return date.formatted(style)
        }
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        if event.isAllDay {
            let last = event.lastDay(calendar: calendar)
            return calendar.isDate(last, inSameDayAs: event.start) ? day(event.start) : "\(day(event.start)) – \(day(last))"
        }
        if calendar.isDate(event.end, inSameDayAs: event.start) {
            return "\(day(event.start)), \(time(event.start)) – \(time(event.end))"
        }
        return "\(day(event.start)), \(time(event.start)) – \(day(event.end)), \(time(event.end))"
    }

    /// What VoiceOver reads for a suggestion: title, time, place.
    static func spoken(_ event: EventSuggestion, now: Date = Date()) -> String {
        [event.title, whenText(event, now: now), event.location].compactMap { $0 }.joined(separator: ", ")
    }

    /// The Inbox's line for an entry's waiting appointments (owner, 2026-12-04: "Die Vorschläge daraus, müssen in der
    /// inbox als Vorschläge angezeigt werden, ohne die Datei manuell zu öffnen"): the first one's title and time
    /// ("Training · Sun 3 Jan, 10:00 – 13:00"), and how many more there are ("2 more"); nil without any.
    static func inboxLine(_ events: [EventSuggestion], now: Date = Date()) -> (text: String, more: String?)? {
        guard let first = events.first else { return nil }
        let text = "\(first.title) · \(whenText(first, now: now))"
        let more = events.count > 1 ? String(localized: "\(events.count - 1) more", comment: "After the first suggested appointment in an Inbox row: how many more are suggested") : nil
        return (text, more)
    }

    /// What VoiceOver reads for the Inbox's line: "Suggested appointment: Training, Sun 3 Jan, 10:00 – 13:00, Rastede",
    /// "3 suggested appointments, first: …".
    static func inboxSpoken(_ events: [EventSuggestion], now: Date = Date()) -> String {
        guard let first = events.first else { return "" }
        let spoken = spoken(first, now: now)
        return events.count == 1
            ? String(localized: "Suggested appointment: \(spoken)")
            : String(localized: "\(events.count) suggested appointments, first: \(spoken)")
    }

    // MARK: Keys and states

    /// "@event:2026-12-09T14:00 dentist" (all day: "@event:2026-12-09 …"): the start and the title's key.
    static func key(title: String, start: Date, isAllDay: Bool, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        var stamp = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        if !isAllDay { stamp += String(format: "T%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
        return keyPrefix + stamp + " " + TodoSuggestions.key(title)
    }

    /// What became of the suggestion: "added", "dismissed" or nil. The same start and the same title (`isSame`)
    /// count, so a summary written again keeps it.
    static func state(of event: EventSuggestion, in states: [String: String]) -> String? {
        if let value = states[event.key] { return value }
        let (stamp, title) = split(event.key)
        return states.first { key, _ in
            guard key.hasPrefix(keyPrefix) else { return false }
            let other = split(key)
            return other.stamp == stamp && TodoSuggestions.isSame(other.title, title)
        }?.value
    }

    private static func split(_ key: String) -> (stamp: String, title: String) {
        let body = key.dropFirst(keyPrefix.count)
        guard let space = body.firstIndex(of: " ") else { return (String(body), "") }
        return (String(body[..<space]), String(body[body.index(after: space)...]))
    }

    /// The suggestions nothing was decided for yet.
    static func pending(_ events: [EventSuggestion], states: [String: String]) -> [EventSuggestion] {
        events.filter { state(of: $0, in: states) == nil }
    }

    /// The stored text with the suggestions set to `value`; every other key stays.
    static func setting(_ events: [EventSuggestion], to value: String, in raw: String?) -> String {
        var all = TodoSuggestions.states(raw)
        for event in events { all[event.key] = value }
        return TodoSuggestions.encode(all)
    }

    // MARK: iCalendar

    /// An .ics file with the appointments, for the calendar's own "Add" dialog: timed ones in UTC (worked out in the
    /// device's time zone), all-day ones as dates with an exclusive end. The UID is the same for the same suggestion
    /// of the same entry, so adding it twice updates it instead of making a copy.
    static func ics(_ events: [EventSuggestion], entryID: UUID, now: Date = Date(), calendar: Calendar = .current) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Porridge//Appointments//EN", "CALSCALE:GREGORIAN", "METHOD:PUBLISH"]
        for event in events {
            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(entryID.uuidString)-\(stableHash(event.key))@porridge")
            lines.append("DTSTAMP:\(utc(now))")
            if event.isAllDay {
                lines.append("DTSTART;VALUE=DATE:\(dateOnly(event.start, calendar: calendar))")
                lines.append("DTEND;VALUE=DATE:\(dateOnly(event.end, calendar: calendar))")
            } else {
                lines.append("DTSTART:\(utc(event.start))")
                lines.append("DTEND:\(utc(event.end))")
            }
            lines.append("SUMMARY:\(escape(event.title))")
            if let location = event.location { lines.append("LOCATION:\(escape(location))") }
            if let notes = event.notes { lines.append("DESCRIPTION:\(escape(notes))") }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    /// Writes the .ics into the temporary folder and returns its address.
    static func icsFile(_ events: [EventSuggestion], entryID: UUID, name: String = "Appointments") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Calendar", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|\n")).joined(separator: " ")
        let url = folder.appendingPathComponent(String(safe.prefix(60)).trimmingCharacters(in: .whitespaces) + ".ics")
        try Data(ics(events, entryID: entryID).utf8).write(to: url, options: .atomic)
        return url
    }

    private static func utc(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: date)
    }

    private static func dateOnly(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// Lines longer than 75 bytes go on in the next line after a space (RFC 5545), never inside a character.
    private static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var result = ""
        var current = ""
        var limit = 75
        for ch in line {
            if current.utf8.count + String(ch).utf8.count > limit {
                result += (result.isEmpty ? "" : "\r\n ") + current
                current = ""
                limit = 74
            }
            current.append(ch)
        }
        return result + "\r\n " + current
    }

    /// FNV-1a, the same on every launch (`hashValue` is not).
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

// MARK: - On the note

extension Note {
    /// Whether appointments are offered for this note: a summary, no saved web page (a link never gives tasks or
    /// appointments), no to-do, not deleted. Files, images and shared text are offered theirs (a date plan as a PDF).
    var offersEventSuggestions: Bool {
        summary != nil && !isLink && !isBriefing && !isTodo && !isDeleted
    }

    /// The appointments waiting on this note.
    var pendingEventSuggestions: [EventSuggestion] {
        guard offersEventSuggestions, let summary else { return [] }
        return SummaryEvents.pending(SummaryEvents.parse(summary, entryDate: createdAt), states: TodoSuggestions.states(todoSuggestionsRaw))
    }
}

@MainActor
extension SummaryEvents {
    /// The appointments were added to the calendar (the user saved them there) or dismissed: not offered again.
    static func mark(_ events: [EventSuggestion], _ value: String, on note: Note, in context: ModelContext?) {
        guard !events.isEmpty else { return }
        note.todoSuggestionsRaw = setting(events, to: value, in: note.todoSuggestionsRaw)
        note.updatedAt = Date()
        try? context?.save()
    }
}
