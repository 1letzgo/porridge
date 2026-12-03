import Foundation

/// A due day typed into a to-do's title ("Call Mom tomorrow", "Zahnarzt am Freitag um 15 Uhr", "Tomorrow: send the
/// offer"), in English and German, and with `TodoDateWords` in French, Spanish, Italian, Dutch, Portuguese and Polish.
/// Pure: clock, calendar (with its time zone), locale and the device's languages come in.
///
/// Careful by design: only a whole phrase at the end of the title, or at its start, counts, never words in the
/// middle ("Monday meeting notes vorbereiten" and "Buy May a present" stay as they are). At the start only the plain
/// day words (today, tomorrow, heute, morgen …) count by themselves; anything else there needs a filler word ("am
/// Freitag …", "on Friday …") or a separator after it ("Friday: …", "12.3. – …"). Nothing is found when the title
/// would be empty without the phrase.
///
/// The other languages are read beside English and German and the longest phrase wins ("domani alle 15:00" is more
/// than "15:00"), English and German first at the same length. A phrase is one language's alone, and counts only when
/// the whole title is in that language (`UserLanguage.confirms`).
enum TodoDateParser {
    struct Result: Equatable {
        /// The due day, "yyyy-MM-dd" (`Todos.dueKey`).
        var dueDay: String
        /// The time of day, when one was typed.
        var hour: Int?
        var minute: Int?
        /// The title without the phrase and its filler word.
        var title: String

        /// "yyyy-MM-dd'T'HH:mm" in floating local time (no zone), when a time was typed: the value of `TodoMark.remind`.
        var remind: String? {
            guard let hour, let minute else { return nil }
            return dueDay + "T" + String(format: "%02d:%02d", hour, minute)
        }
    }

    /// The most words a phrase has ("in der nächsten Woche um 15:30 Uhr").
    private static let longest = 8

    static func parse(_ title: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current,
                      languages: Set<UserLanguage> = UserLanguage.device) -> Result? {
        let tokens = title.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return nil }
        let context = Context(now: now, calendar: calendar, locale: locale)
        // A title that is a date and nothing else ("Tomorrow at 3pm") keeps it.
        if tokens.count <= longest, context.phrase(tokens, atStart: false) != nil { return nil }
        let readers = TodoDateWords.fitting(tokens.map { UserLanguage.fold(trimEnd($0)) }).map { LanguageReader(words: $0, context: context) }
        if tokens.count <= longest, readers.contains(where: { $0.phrase(tokens) != nil }) { return nil }
        var confirmed: [Set<UserLanguage>: Bool] = [:]
        /// The phrase in another language. Words that two of them share ("sábado") are either's.
        func other(_ words: [String]) -> (found: LanguageReader.Found, dangling: Set<String>, notAfter: Set<String>)? {
            let hits = readers.compactMap { reader in reader.phrase(words).map { (found: $0, words: reader.words) } }
            guard let first = hits.first else { return nil }
            let tables = hits.filter { $0.found.day == first.found.day }.map(\.words)
            let same = Set(tables.map(\.language))
            let isConfirmed = confirmed[same] ?? UserLanguage.confirms(same, in: title, device: languages)
            confirmed[same] = isConfirmed
            guard isConfirmed else { return nil }
            return (first.found, tables.reduce(into: []) { $0.formUnion($1.dangling) }, tables.reduce(into: []) { $0.formUnion($1.notAfter) })
        }
        // The end first, the longest phrase first ("bis morgen" before "morgen").
        for count in stride(from: min(longest, tokens.count - 1), through: 1, by: -1) {
            let words = Array(tokens.suffix(count))
            guard let found = context.phrase(words, atStart: false) else {
                guard let (found, dangling, _) = other(words) else { continue }
                // "Le monde de demain", "Yoga los lunes", "De 10h à 15h": the phrase belongs to what is before it.
                let last = UserLanguage.fold(tokens[tokens.count - count - 1])
                if dangling.contains(last) || (found.isOnlyTime && last.first?.isNumber == true) { return nil }
                let rest = cleanRest(tokens.dropLast(count).joined(separator: " "))
                guard hasWords(rest) else { continue }
                return Result(dueDay: found.day, hour: found.time?.hour, minute: found.time?.minute, title: rest)
            }
            let rest = cleanRest(tokens.dropLast(count).joined(separator: " "))
            guard hasWords(rest) else { continue }
            return Result(dueDay: found.day, hour: found.time?.hour, minute: found.time?.minute, title: rest)
        }
        for count in stride(from: min(longest, tokens.count - 1), through: 1, by: -1) {
            let words = Array(tokens.prefix(count))
            let next = tokens[count]
            let separated = words.last.map { $0.hasSuffix(":") || $0.hasSuffix(",") } ?? false
                || ["-", "–", "—", ":"].contains(next)
            var start = context.phrase(words, atStart: true, separated: separated)
            if start == nil, let (found, _, notAfter) = other(words), separated || (found.mayStart && !notAfter.contains(UserLanguage.fold(next))) {
                start = Found(day: found.day, time: found.time)
            }
            guard let found = start else { continue }
            var rest = cleanRest(tokens.dropFirst(count).joined(separator: " "))
            guard hasWords(rest) else { continue }
            // "Tomorrow call Mom" → "Call Mom": the title starts as it started.
            if let first = title.first(where: \.isLetter), first.isUppercase, let head = rest.first, head.isLowercase {
                rest = head.uppercased() + rest.dropFirst()
            }
            return Result(dueDay: found.day, hour: found.time?.hour, minute: found.time?.minute, title: rest)
        }
        return nil
    }

    // MARK: The title that is left

    private static let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:-–—"))

    private static func cleanRest(_ text: String) -> String {
        text.trimmingCharacters(in: separators)
    }

    private static func hasWords(_ text: String) -> Bool {
        text.contains(where: { $0.isLetter || $0.isNumber })
    }

    // MARK: Phrases

    fileprivate struct Found {
        var day: String
        var time: (hour: Int, minute: Int)?
        /// The day is one of the plain day words (`plainDays`), which may start a title by themselves.
        var plain = false
    }

    struct Context {
        let now: Date
        let calendar: Calendar
        let locale: Locale

        var today: Date { calendar.startOfDay(for: now) }

        /// The words as a day (and time) phrase, or nil. `separated`: a separator follows (only at the start).
        fileprivate func phrase(_ raw: [String], atStart: Bool, separated: Bool = false) -> Found? {
            var words = raw.map { $0.lowercased() }
            // Punctuation around the phrase: "tomorrow!", "(Friday)", "Friday:". A date's own dot stays ("12.3.").
            words[0] = String(words[0].drop(while: { "([\"'„“".contains($0) }))
            words[words.count - 1] = TodoDateParser.trimEnd(words[words.count - 1])
            words = words.filter { !$0.isEmpty }
            guard !words.isEmpty else { return nil }
            var filler = false
            if let n = TodoDateParser.fillerLength(words), n < words.count {
                // Phrases that hold their own filler ("am Wochenende", "on the weekend") are read whole first.
                if let found = read(words) { return accept(found, plain: false, atStart: atStart, separated: true) }
                words.removeFirst(n)
                filler = true
            }
            guard let found = read(words) else { return nil }
            return accept(found, plain: found.plain, atStart: atStart, separated: separated || filler)
        }

        private func accept(_ found: Found, plain: Bool, atStart: Bool, separated: Bool) -> Found? {
            guard atStart else { return found }
            return plain || separated ? found : nil
        }

        /// A day, a day and a time (either order), or a time alone.
        private func read(_ words: [String]) -> Found? {
            if let day = day(words) { return Found(day: day, plain: isPlain(words)) }
            for split in 1..<max(words.count, 1) {
                let a = Array(words[..<split]), b = Array(words[split...])
                if let d = day(a), let t = time(b) { return Found(day: d, time: t, plain: isPlain(a)) }
                if let t = time(a), let d = day(b) { return Found(day: d, time: t, plain: isPlain(b)) }
            }
            if let t = time(words) {
                return Found(day: day(ofTime: t), time: t)
            }
            return nil
        }

        private func isPlain(_ words: [String]) -> Bool {
            TodoDateParser.plainDays[words.joined(separator: " ")] != nil
        }

        func key(adding count: Int, _ unit: Calendar.Component = .day) -> String {
            Todos.dueKey(calendar.date(byAdding: unit, value: count, to: today) ?? today, calendar: calendar)
        }

        /// A time alone: today while it is still ahead, else tomorrow.
        func day(ofTime time: (hour: Int, minute: Int)) -> String {
            let c = calendar.dateComponents([.hour, .minute], from: now)
            let ahead = (time.hour, time.minute) > (c.hour ?? 0, c.minute ?? 0)
            return key(adding: ahead ? 0 : 1)
        }

        /// The next such day; today does not count.
        func next(weekday: Int) -> String {
            let current = calendar.component(.weekday, from: today)
            let ahead = (weekday - current + 7) % 7
            return key(adding: ahead == 0 ? 7 : ahead)
        }

        /// The next such day of a month, today included; the 31st may be that of a later month.
        func next(dayOfMonth: Int) -> String? {
            guard (1...31).contains(dayOfMonth) else { return nil }
            return (0...62).first { offset in
                calendar.date(byAdding: .day, value: offset, to: today).map { calendar.component(.day, from: $0) == dayOfMonth } ?? false
            }.map { key(adding: $0) }
        }

        // MARK: Days

        func day(_ words: [String]) -> String? {
            guard !words.isEmpty else { return nil }
            let text = words.joined(separator: " ")
            // "at 3pm on Friday": the filler between time and day.
            if TodoDateParser.choices[text] == nil, let n = TodoDateParser.fillerLength(words), n < words.count {
                return day(Array(words[n...]))
            }
            if let days = TodoDateParser.plainDays[text] { return key(adding: days) }
            if let choice = TodoDateParser.choices[text] { return Todos.dueKey(for: choice, now: now, calendar: calendar) }
            if let weekday = weekday(words) {
                return next(weekday: weekday)
            }
            if let days = inDays(text) { return days }
            return absolute(text)
        }

        /// "Friday", "next Friday", "nächsten Freitag": the weekday (1 = Sunday … 7 = Saturday).
        private func weekday(_ words: [String]) -> Int? {
            switch words.count {
            case 1: return TodoDateParser.weekdays[words[0]]
            case 2 where TodoDateParser.weekdayModifiers.contains(words[0]): return TodoDateParser.weekdays[words[1]]
            default: return nil
            }
        }

        /// "in 3 days", "in 2 Wochen", "in a month", "in einer Woche".
        private func inDays(_ text: String) -> String? {
            guard let m = TodoDateParser.match(TodoDateParser.inPattern, text),
                  let count = Int(m[1]) ?? TodoDateParser.numberWords[m[1]], count > 0 else { return nil }
            let unit: Calendar.Component
            switch m[2] {
            case "day", "days", "tag", "tagen", "tage": unit = .day
            case "week", "weeks", "woche", "wochen": unit = .weekOfYear
            default: unit = .month
            }
            guard let day = calendar.date(byAdding: unit, value: count, to: today) else { return nil }
            return Todos.dueKey(day, calendar: calendar)
        }

        /// "2026-12-03", "12.3.", "12.3.2027", "3/12" (month first where the locale writes it so), "March 12",
        /// "12 March", "12. März 2027". Without a year the first such day from today on.
        private func absolute(_ text: String) -> String? {
            if let m = TodoDateParser.match(TodoDateParser.iso, text) {
                return valid(Int(m[1]), Int(m[2]), Int(m[3]))
            }
            if let m = TodoDateParser.match(TodoDateParser.dotted, text) {
                return resolve(year: year(m[3]), month: Int(m[2]), day: Int(m[1]))
            }
            if let m = TodoDateParser.match(TodoDateParser.slashed, text) {
                let (a, b) = (Int(m[1]), Int(m[2]))
                return monthFirst ? resolve(year: year(m[3]), month: a, day: b) : resolve(year: year(m[3]), month: b, day: a)
            }
            if let m = TodoDateParser.match(TodoDateParser.dayMonth, text), let month = TodoDateParser.months[m[2]] {
                return resolve(year: year(m[3]), month: month, day: Int(m[1]))
            }
            if let m = TodoDateParser.match(TodoDateParser.monthDay, text), let month = TodoDateParser.months[m[1]] {
                return resolve(year: year(m[3]), month: month, day: Int(m[2]))
            }
            return nil
        }

        private var monthFirst: Bool {
            let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "d/M"
            guard let m = format.firstIndex(of: "M"), let d = format.firstIndex(of: "d") else { return false }
            return m < d
        }

        func year(_ text: String) -> Int? {
            guard let y = Int(text) else { return nil }
            return y < 100 ? 2000 + y : y
        }

        private func valid(_ year: Int?, _ month: Int?, _ day: Int?) -> String? {
            guard let year, let month, let day else { return nil }
            let components = DateComponents(year: year, month: month, day: day)
            guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
            return Todos.dueKey(date, calendar: calendar)
        }

        func resolve(year: Int?, month: Int?, day: Int?) -> String? {
            if let year { return valid(year, month, day) }
            let thisYear = calendar.component(.year, from: today)
            let todayKey = Todos.dueKey(today, calendar: calendar)
            // 29 February: the next leap year's.
            for y in thisYear...(thisYear + 8) {
                if let key = valid(y, month, day), key >= todayKey { return key }
                if y > thisYear, valid(y, month, day) != nil { break }
            }
            return nil
        }

        // MARK: Times

        /// "3pm", "3:30 pm", "15:00", "15 Uhr", "15.30 Uhr", "at 9", "um 9" (a bare hour from 1 to 7 is afternoon).
        func time(_ raw: [String]) -> (hour: Int, minute: Int)? {
            guard !raw.isEmpty else { return nil }
            var words = raw
            var marked = false
            if ["at", "um", "@", "gegen", "ab"].contains(words[0]) {
                words.removeFirst()
                marked = true
            }
            guard !words.isEmpty else { return nil }
            let text = words.joined(separator: " ")
            if let m = TodoDateParser.match(TodoDateParser.twelveHour, text), let h = Int(m[1]), (1...12).contains(h) {
                let minute = Int(m[2]) ?? 0
                guard minute < 60 else { return nil }
                return ((h % 12) + (m[3] == "p" ? 12 : 0), minute)
            }
            if let m = TodoDateParser.match(TodoDateParser.clock, text), let h = Int(m[1]), let minute = Int(m[2]) {
                return h < 24 && minute < 60 ? (h, minute) : nil
            }
            if let m = TodoDateParser.match(TodoDateParser.oClock, text), let h = Int(m[1]) {
                let minute = Int(m[2]) ?? 0
                return h < 24 && minute < 60 ? (h, minute) : nil
            }
            if marked, let m = TodoDateParser.match(TodoDateParser.bareHour, text), let h = Int(m[1]), (1...23).contains(h) {
                return (h < 8 ? h + 12 : h, 0)
            }
            return nil
        }
    }

    // MARK: Words

    /// Days from today. These alone may start a title.
    fileprivate static let plainDays: [String: Int] = [
        "today": 0, "tonight": 0, "this evening": 0, "this morning": 0, "this afternoon": 0,
        "heute": 0, "heute abend": 0, "heute nacht": 0, "heute morgen": 0, "heute früh": 0, "heute mittag": 0,
        "heute nachmittag": 0, "heut": 0,
        "tomorrow": 1, "tomorrow morning": 1, "tomorrow evening": 1, "tomorrow night": 1, "tomorrow afternoon": 1,
        "morgen": 1, "morgen früh": 1, "morgen abend": 1, "morgen mittag": 1, "morgen nachmittag": 1, "morgen vormittag": 1,
        "day after tomorrow": 2, "the day after tomorrow": 2, "übermorgen": 2, "uebermorgen": 2,
    ]

    fileprivate static let choices: [String: Todos.DueChoice] = [
        "this weekend": .thisWeekend, "on the weekend": .thisWeekend, "at the weekend": .thisWeekend,
        "over the weekend": .thisWeekend, "by the weekend": .thisWeekend,
        "am wochenende": .thisWeekend, "dieses wochenende": .thisWeekend, "übers wochenende": .thisWeekend,
        "zum wochenende": .thisWeekend, "bis zum wochenende": .thisWeekend, "an diesem wochenende": .thisWeekend,
        "next week": .nextWeek, "nächste woche": .nextWeek, "naechste woche": .nextWeek, "kommende woche": .nextWeek,
        "in der nächsten woche": .nextWeek, "nächster woche": .nextWeek, "in der kommenden woche": .nextWeek,
    ]

    fileprivate static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4, "donnerstag": 5, "freitag": 6, "samstag": 7, "sonnabend": 7,
    ]

    /// "next Friday" and "this Friday" mean the coming one, as "Friday" does.
    fileprivate static let weekdayModifiers: Set<String> = [
        "next", "this", "coming", "nächsten", "nächster", "nächste", "naechsten", "kommenden", "kommender", "diesen", "dieser",
    ]

    /// Words before the phrase that go with it: "on Friday", "by tomorrow", "bis morgen", "fällig am 12.3.".
    private static let fillers: [[String]] = [
        ["bis", "zum"], ["bis", "zur"], ["bis", "am"], ["fällig", "am"], ["faellig", "am"], ["due", "on"], ["due", "by"],
        ["on"], ["by"], ["due"], ["until"], ["till"], ["am"], ["bis"], ["fällig"], ["faellig"], ["spätestens"],
    ]

    fileprivate static func fillerLength(_ words: [String]) -> Int? {
        fillers.first { filler in words.count >= filler.count && Array(words.prefix(filler.count)) == filler }?.count
    }

    fileprivate static let numberWords: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "ein": 1, "einem": 1, "einer": 1, "eine": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6,
        "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,
    ]

    fileprivate static let months: [String: Int] = [
        "january": 1, "jan": 1, "januar": 1, "jänner": 1, "february": 2, "feb": 2, "februar": 2, "march": 3, "mar": 3,
        "märz": 3, "maerz": 3, "mrz": 3, "april": 4, "apr": 4, "may": 5, "mai": 5, "june": 6, "jun": 6, "juni": 6,
        "july": 7, "jul": 7, "juli": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9, "october": 10,
        "oct": 10, "oktober": 10, "okt": 10, "november": 11, "nov": 11, "december": 12, "dec": 12, "dezember": 12, "dez": 12,
    ]

    /// The last word without punctuation after it; a date's own closing dot stays ("12.3.").
    static func trimEnd(_ word: String) -> String {
        var word = word
        while let last = word.last, "!?,;:…)]\"'“”".contains(last) { word.removeLast() }
        if word.hasSuffix("."), match(dottedEnd, word) == nil { word.removeLast() }
        while let last = word.last, "!?,;:…)]\"'“”".contains(last) { word.removeLast() }
        return word
    }

    // MARK: Patterns (whole phrase, lowercased)

    static func re(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: "^(?:" + pattern + ")$") }

    fileprivate static let inPattern = re(#"in\s+(\d{1,3}|\p{L}+)\s+(days?|tag|tagen|tage|weeks?|woche|wochen|months?|monat|monaten)"#)
    fileprivate static let iso = re(#"(\d{4})-(\d{1,2})-(\d{1,2})"#)
    fileprivate static let dotted = re(#"(\d{1,2})\.(\d{1,2})\.(\d{4}|\d{2})?"#)
    fileprivate static let dottedEnd = re(#".*\d{1,2}\.\d{1,2}\."#)
    static let slashed = re(#"(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?"#)
    fileprivate static let dayMonth = re(#"(\d{1,2})(?:\.|st|nd|rd|th)?\s+(?:of\s+)?(\p{L}+)\.?(?:\s+(\d{4}))?"#)
    fileprivate static let monthDay = re(#"(\p{L}+)\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?(?:\s+(\d{4}))?"#)
    fileprivate static let twelveHour = re(#"(\d{1,2})(?::(\d{2}))?\s*([ap])\.?m\.?"#)
    fileprivate static let clock = re(#"(\d{1,2}):(\d{2})(?:\s*(?:uhr|h))?"#)
    fileprivate static let oClock = re(#"(\d{1,2})(?:[.:](\d{2}))?\s*uhr"#)
    fileprivate static let bareHour = re(#"(\d{1,2})"#)

    // For the other languages (`LanguageReader`), without accents.
    static let dashed = re(#"(\d{1,2})-(\d{1,2})(?:-(\d{4}|\d{2}))?"#)
    static let pointed = re(#"(\d{1,2})\.(\d{1,2})(?:\.(\d{4}|\d{2}))?"#)
    /// "3 mars", "1er mars", "3 de marzo de 2027", "3 grudnia 2026 r.".
    static let dayOfMonth = re(#"(\d{1,2})(?:er|º|°|o|e)?\.?\s+(?:de\s+)?(\p{L}+)\.?(?:\s+(?:de\s+|del\s+)?(\d{4})(?:\s+r\.?)?)?"#)
    static let hourMinute = re(#"(\d{1,2})([:.])(\d{2})(?:\s*h)?"#)

    /// The groups of a whole match ("" for one that took part in nothing), or nil.
    static func match(_ pattern: NSRegularExpression, _ text: String) -> [String]? {
        let ns = text as NSString
        guard let m = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}
