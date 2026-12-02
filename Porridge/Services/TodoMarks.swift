import Foundation

/// A reserved key in the JSON object of `Note.todoSuggestionsRaw` ("@repeat", "@fromReminder", …): a small piece of
/// data about an entry without a field of its own (the CloudKit schema stays as it is). Task keys of the suggestions
/// never contain "@" (`TodoSuggestions.key`), so a mark never meets one of them.
struct TodoMark: Hashable, Sendable {
    /// The key as stored, "@" first.
    let key: String
    /// The mark belongs to the to-do: it goes when the entry stops being one (`Note.clearTodoMarks`).
    let isTodoOnly: Bool

    init(_ key: String, todoOnly: Bool) {
        precondition(key.hasPrefix("@"), "A mark's key starts with @")
        self.key = key
        isTodoOnly = todoOnly
    }

    /// How a to-do repeats (`TodoRepeat.raw`).
    static let repeatRule = TodoMark(TodoRepeat.storageKey, todoOnly: true)

    /// When to remind of the to-do: "yyyy-MM-dd'T'HH:mm" in floating local time (the same wall clock time wherever
    /// the device is), on its due day; set in the due date menus and Details or from a time typed in the title
    /// (`TodoDateParser`), planned as a local notification (`TodoReminder`, `TodoReminderScheduler`).
    static let remind = TodoMark("@remind", todoOnly: true)

    /// A title whose date the user took back with Undo (`Undoable.dueFromTitle`): this very title is not read again.
    static let keptTitle = TodoMark("@keptTitle", todoOnly: true)

    /// How much the to-do matters: "high", "medium" or "low" (`TodoPriority`); no mark, no priority.
    static let priority = TodoMark("@priority", todoOnly: true)

    /// When a repeating to-do was done (`TodoDoneLog`): its rounds as ISO 8601 moments, comma separated, the last 30.
    /// A repeating to-do is never done itself (`Todos.rollOver`), so this is what "Done Today" lists for it.
    static let doneLog = TodoMark("@doneLog", todoOnly: true)

    /// The marks this version knows. Those with `isTodoOnly` are cleared when a to-do turns back into a note; marks
    /// it does not know (from a newer version) are left as they are.
    static let known: [TodoMark] = [.repeatRule, .remind, .keptTitle, .priority, .doneLog, .task]
}

/// Reading and writing the marks of `Note.todoSuggestionsRaw`. Values are strings only; every other key, known or
/// not (the suggestions' states, marks of other versions), survives a change, and so does a value that is no string
/// (which this version never writes).
enum TodoMarks {
    /// The value of a mark; nil when it is not there, or is no string.
    static func value(_ mark: TodoMark, in raw: String?) -> String? {
        guard let raw, raw.contains(mark.key) else { return nil }
        return object(raw)[mark.key] as? String
    }

    /// The stored text with the mark set to `value` (nil or empty takes it away). Nothing else in it changes. When
    /// the last key goes, the field is nil again, as before anything was set; taking away a mark that is not there
    /// leaves the text as it was.
    static func setting(_ mark: TodoMark, to value: String?, in raw: String?) -> String? {
        let value = value.flatMap { $0.isEmpty ? nil : $0 }
        var all = object(raw)
        guard let value else {
            guard all[mark.key] != nil else { return raw }
            all.removeValue(forKey: mark.key)
            return all.isEmpty ? nil : encode(all)
        }
        if all[mark.key] as? String == value { return raw }
        all[mark.key] = value
        return encode(all)
    }

    /// The stored text without the to-do's own marks (`TodoMark.isTodoOnly`); the rest stays.
    static func clearingTodoMarks(in raw: String?) -> String? {
        TodoMark.known.filter(\.isTodoOnly).reduce(raw) { setting($1, to: nil, in: $0) }
    }

    // MARK: Stored form

    /// The JSON object; empty for nil or anything that is not one. Read once per stored text: Today's plan asks for
    /// the marks of every to-do at each drawing (code review, 2026-11-30).
    private static func object(_ raw: String?) -> [String: Any] {
        guard let raw else { return [:] }
        if let known = parsed.object(forKey: raw as NSString) as? [String: Any] { return known }
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        parsed.setObject(object as NSDictionary, forKey: raw as NSString)
        return object
    }

    /// The objects read, by their stored text (thread-safe; the system empties it when memory is short).
    private nonisolated(unsafe) static let parsed: NSCache<NSString, NSDictionary> = {
        let cache = NSCache<NSString, NSDictionary>()
        cache.countLimit = 5000
        return cache
    }()

    /// Sorted keys, as `TodoSuggestions.encode` writes them.
    private static func encode(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

extension Note {
    /// The value of a mark of this entry (`TodoMarks`).
    func mark(_ mark: TodoMark) -> String? {
        TodoMarks.value(mark, in: todoSuggestionsRaw)
    }

    /// Sets a mark, or takes it away (nil). Writes the field only when it changes.
    func setMark(_ mark: TodoMark, _ value: String?) {
        let new = TodoMarks.setting(mark, to: value, in: todoSuggestionsRaw)
        if new != todoSuggestionsRaw { todoSuggestionsRaw = new }
    }

    /// Takes away the to-do's own marks: the entry is no to-do any more.
    func clearTodoMarks() {
        let new = TodoMarks.clearingTodoMarks(in: todoSuggestionsRaw)
        if new != todoSuggestionsRaw { todoSuggestionsRaw = new }
    }
}
