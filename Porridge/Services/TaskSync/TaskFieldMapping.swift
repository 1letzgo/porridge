import Foundation

// How the fields of a to-do and of a task meet: notes with their checklist, due day and time, priority, repeat rule.
// Pure: no store, no provider.

// MARK: - Notes

/// A to-do's text and a task's notes. Porridge keeps subtasks as Markdown checklist lines ("- [ ] …"), Reminders and
/// most task apps have only plain notes: there they are "☐ …" / "☑ …" lines (the convention of the former sync and of
/// the import, `ReminderMapping.text`), two spaces per level of indent.
enum TaskNotes {
    private static let markdownBox = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+]|\d+[.)])[ \t]+\[([ xX])\](?:[ \t]+(.*))?$"#)

    /// The one form both sides are compared in: line ends "\n", no spaces at the end of a line, no empty lines at the
    /// start or end, checklist lines "- [ ] " / "- [x] " with two spaces per level, "☐" / "☑" / "✓" lines read as
    /// checklist lines. Code blocks are left as they are (but for spaces at line ends).
    static func canonical(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var inFence = false
        var lines: [String] = []
        for raw in unified.components(separatedBy: "\n") {
            var line = raw
            while let last = line.last, last == " " || last == "\t" { line.removeLast() }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
                lines.append(line)
                continue
            }
            if !inFence { line = canonicalBox(line) }
            lines.append(line)
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static func canonicalBox(_ line: String) -> String {
        let ns = line as NSString
        if let m = markdownBox.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let indent = indentLevel(ns.substring(with: m.range(at: 1)))
            let done = ns.substring(with: m.range(at: 2)) != " "
            let body = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3))
            return String(repeating: "  ", count: indent) + (done ? "- [x] " : "- [ ] ") + body
        }
        if line.contains("☐") || line.contains("☑") || line.contains("✓") || line.contains("✔") {
            let read = ReminderMapping.text(fromNotes: line)
            if read != line { return canonicalBox(read) }
        }
        return line
    }

    private static func indentLevel(_ space: String) -> Int {
        space.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
    }

    /// Porridge's text as plain notes for a provider without Markdown checklists: "☐ " / "☑ " lines.
    static func plainNotes(_ markdown: String) -> String {
        var inFence = false
        return canonical(markdown).components(separatedBy: "\n").map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); return line }
            guard !inFence else { return line }
            let ns = line as NSString
            guard let m = markdownBox.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return line }
            let indent = indentLevel(ns.substring(with: m.range(at: 1)))
            let done = ns.substring(with: m.range(at: 2)) != " "
            let body = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3))
            return String(repeating: "  ", count: indent) + (done ? "☑ " : "☐ ") + body
        }.joined(separator: "\n")
    }

    /// A provider's plain notes as Porridge's text (`canonical` reads the boxes).
    static func markdown(fromPlainNotes notes: String) -> String {
        canonical(notes)
    }
}

// MARK: - Priority

/// Priority as iCalendar and EventKit count it: 0 none, 1–4 high, 5 medium, 6–9 low (RFC 5545). Porridge writes 1, 5
/// and 9.
enum TaskPriorityNumber {
    static func number(_ priority: String?) -> Int {
        switch priority.flatMap(TodoPriority.init(rawValue:)) {
        case .high: 1
        case .medium: 5
        case .low: 9
        case nil: 0
        }
    }

    static func priority(_ number: Int) -> String? {
        switch number {
        case 1...4: TodoPriority.high.rawValue
        case 5: TodoPriority.medium.rawValue
        case 6...9: TodoPriority.low.rawValue
        default: nil
        }
    }
}

// MARK: - Repeat rules

/// RRULE text and a to-do's repeat rule. Only a rule of one frequency with an interval (and, monthly or yearly, the
/// day of the month it falls on) is one a to-do can have; anything else (weekdays, an end by count or date, several
/// months) is `.unmapped` and only kept.
enum TaskRRule {
    static func read(_ rrule: String, due: String?) -> RemoteRepeat {
        var text = rrule.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.uppercased().hasPrefix("RRULE:") { text = String(text.dropFirst(6)) }
        var parts: [String: String] = [:]
        for part in text.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return .unmapped(rrule) }
            parts[pair[0].uppercased()] = pair[1].uppercased()
        }
        let unit: TodoRepeat.Unit
        switch parts.removeValue(forKey: "FREQ") {
        case "DAILY": unit = .day
        case "WEEKLY": unit = .week
        case "MONTHLY": unit = .month
        case "YEARLY": unit = .year
        default: return .unmapped(rrule)
        }
        let interval = parts.removeValue(forKey: "INTERVAL").map { Int($0) ?? 0 } ?? 1
        guard interval >= 1 else { return .unmapped(rrule) }
        _ = parts.removeValue(forKey: "WKST")
        var anchor: Int?
        if let day = parts.removeValue(forKey: "BYMONTHDAY") {
            guard unit == .month || unit == .year, let n = Int(day), (1...31).contains(n) else { return .unmapped(rrule) }
            anchor = n
        }
        if unit == .year, let month = parts.removeValue(forKey: "BYMONTH") {
            // Only the month of the due day itself.
            guard let due = due.flatMap(TodoRepeat.Day.init), Int(month) == due.month else { return .unmapped(rrule) }
        }
        guard parts.isEmpty else { return .unmapped(rrule) }
        if anchor == nil, unit == .month || unit == .year {
            anchor = due.flatMap(TodoRepeat.Day.init)?.day
        }
        return .simple(TodoRepeat(unit: unit, interval: interval, anchorDay: anchor).raw)
    }

    /// A to-do's rule as RRULE text.
    static func write(_ rule: TodoRepeat) -> String {
        let freq = switch rule.unit {
        case .day: "DAILY"
        case .week: "WEEKLY"
        case .month: "MONTHLY"
        case .year: "YEARLY"
        }
        var text = "FREQ=\(freq);INTERVAL=\(rule.interval)"
        if let anchor = rule.anchorDay, rule.unit == .month || rule.unit == .year { text += ";BYMONTHDAY=\(anchor)" }
        return text
    }
}

// MARK: - A to-do's fields

extension TaskFields {
    /// The fields of a to-do: title, text, done, due day (with the reminder's time when it is on that day), priority,
    /// repeat rule.
    init(note: Note) {
        let due: TaskDue?
        if let day = note.todoDue {
            if let reminder = note.todoReminder, reminder.day == day {
                due = .dayTime(day: day, hour: reminder.hour, minute: reminder.minute)
            } else {
                due = .day(day)
            }
        } else {
            due = nil
        }
        self.init(
            title: note.title.isEmpty ? note.displayTitle : note.title,
            notes: note.text,
            isDone: note.isDone,
            due: due,
            priority: note.todoPriority?.rawValue,
            repeatRule: note.todoRepeat.map { .simple($0.raw) }
        )
    }

    /// The next round of a repeating to-do ticked elsewhere, as `Todos.rollOver` makes it: open again, due on the next
    /// occurrence after today, the reminder on that day, the subtasks unticked. nil when it does not repeat.
    func rolledOver(today: String) -> TaskFields? {
        guard let rule = repeatRule?.todoRepeat else { return nil }
        var next = self
        let nextDay = rule.nextDue(after: due?.day, today: today)
        switch due {
        case .dayTime(_, let hour, let minute): next.due = .dayTime(day: nextDay, hour: hour, minute: minute)
        default: next.due = .day(nextDay)
        }
        next.isDone = false
        next.notes = TaskNotes.canonical(Todos.setAll(false, in: notes))
        return next
    }
}

extension Note {
    /// Writes changed fields into the to-do (no save): only what differs from what it has, so that an unchanged
    /// field does not touch the entry. `roundDone`: the to-do repeats and was ticked elsewhere, it moves on to its
    /// next round (`Todos.rollOver`) instead of being done. Returns whether anything changed.
    @discardableResult
    func applyTaskFields(_ fields: TaskFields, changed: Set<TaskField>, roundDone: Bool = false, now: Date = Date()) -> Bool {
        guard isTodo else { return false }
        var touched = false
        if changed.contains(.title), title != fields.title {
            title = fields.title
            titleIsCustom = true
            touched = true
        }
        // A round done elsewhere: `Todos.rollOver` moves the due day and unticks the subtasks from what the to-do has.
        let rolling = roundDone && todoRepeat != nil
        if changed.contains(.notes), !rolling, TaskNotes.canonical(text) != fields.notes {
            text = fields.notes
            touched = true
        }
        if changed.contains(.due), !rolling {
            let day = fields.due?.day
            if todoDue != day {
                todoDueDay = day ?? (todoDueDay == nil ? nil : Todos.clearedDue)
                touched = true
            }
            let remind: String?
            if case .dayTime(let d, let h, let m) = fields.due {
                remind = TodoReminder(day: d, hour: h, minute: m).raw
            } else {
                remind = nil
            }
            if mark(.remind) != remind {
                setMark(.remind, remind)
                touched = true
            }
        }
        if changed.contains(.priority), todoPriority?.rawValue != fields.priority {
            todoPriority = fields.priority.flatMap(TodoPriority.init(rawValue:))
            touched = true
        }
        if changed.contains(.repeatRule) {
            let rule = fields.repeatRule?.todoRepeat
            if todoRepeat != rule {
                todoRepeat = rule
                touched = true
            }
        }
        if rolling {
            todoState = .done
            todoDoneAt = now
            Todos.rollOver(self, now: now)
            touched = true
        } else if changed.contains(.isDone), isDone != fields.isDone {
            todoState = fields.isDone ? .done : .open
            todoDoneAt = fields.isDone ? now : nil
            touched = true
        }
        if touched { updatedAt = now }
        return touched
    }
}
