import Foundation

/// How a reminder of Apple's Reminders and a to-do meet (the to-do sync, `EventKitTaskProvider`): its notes with the
/// checklist lines "☐ " / "☑ " as subtasks, its due day, and the link back to the entry. Pure: no store.
enum ReminderMapping {
    /// The key in `Note.todoSuggestionsRaw` (as `@repeat`) under which the former sync with Reminders kept the linked
    /// reminder's `calendarItemExternalIdentifier`. Only read now: the sync links that to-do to it.
    static let linkKey = "@reminder"

    // MARK: Links back

    /// An entry's link (`porridge://entry/<UUID>`), which the former sync wrote into the URL of every reminder it made
    /// or linked.
    static func url(for id: UUID) -> URL {
        URL(string: "porridge://entry/" + id.uuidString)!
    }

    /// The entry a reminder's URL points to.
    static func noteID(from url: URL?) -> UUID? {
        guard let url, url.scheme?.lowercased() == "porridge", url.host?.lowercased() == "entry" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    // MARK: Checklist in the notes

    private static let boxMark = try! NSRegularExpression(pattern: #"^([ \t]*)([☐☑✓✔])\x{FE0E}?[ \t]*(.*)$"#)

    /// The reminder's notes as a to-do's text: "☐ " / "☑ " (and "✓ ") lines become checklist lines (two spaces per
    /// level of indent). Code blocks are left alone.
    static func text(fromNotes notes: String) -> String {
        var inFence = false
        return notes.components(separatedBy: "\n").map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); return line }
            let ns = line as NSString
            guard !inFence, let m = boxMark.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return line }
            let space = ns.substring(with: m.range(at: 1))
            let indent = space.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
            let done = ns.substring(with: m.range(at: 2)) != "☐"
            return String(repeating: "  ", count: indent) + (done ? "- [x] " : "- [ ] ") + ns.substring(with: m.range(at: 3))
        }.joined(separator: "\n")
    }

    // MARK: Due day and repeat

    /// The due day of a reminder's due date components ("yyyy-MM-dd"); a time of day is not kept (to-dos have none).
    static func dueDay(from components: DateComponents?) -> String? {
        guard let c = components, let year = c.year, let month = c.month, let day = c.day else { return nil }
        let key = TodoRepeat.Day(year: year, month: month, day: day).key
        return TodoRepeat.Day(key) == nil ? nil : key
    }
}

// MARK: - The link on the note

extension Note {
    /// The reminder the former sync linked this to-do to (`calendarItemExternalIdentifier`), kept in the JSON object of
    /// `todoSuggestionsRaw` under `@reminder`. Read only now: the sync links the to-do to it (`TaskSyncPlanner`).
    var reminderLink: String? {
        guard let raw = todoSuggestionsRaw, raw.contains(ReminderMapping.linkKey) else { return nil }
        return TodoSuggestions.states(raw)[ReminderMapping.linkKey]
    }
}
