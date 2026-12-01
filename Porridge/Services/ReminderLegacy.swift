import Foundation

/// What is left of the one-time import from Reminders (removed with the to-do sync, owner, 2026-12-01): to-dos it
/// made name their reminder in `todoSuggestionsRaw` under `@fromReminder` (the reminder's
/// `calendarItemExternalIdentifier`). The sync links such a to-do to its reminder instead of bringing it in again
/// (`TaskSyncPlanner`, `matchesLegacy`); nothing writes the mark any more but tests.
enum ReminderLegacy {
    nonisolated static let fromKey = "@fromReminder"
}

extension Note {
    /// The reminder the import made this to-do from; nil for every other entry.
    var fromReminder: String? {
        get {
            guard let raw = todoSuggestionsRaw, raw.contains(ReminderLegacy.fromKey) else { return nil }
            return TodoSuggestions.states(raw)[ReminderLegacy.fromKey]
        }
        set {
            guard fromReminder != newValue else { return }
            let wasNil = todoSuggestionsRaw == nil
            var all = TodoSuggestions.states(todoSuggestionsRaw)
            all[ReminderLegacy.fromKey] = newValue
            // No summary suggestions count as offered.
            if newValue != nil, wasNil { all[InboxSnooze.unofferedKey] = "1" }
            todoSuggestionsRaw = all.isEmpty ? nil : TodoSuggestions.encode(all)
        }
    }
}
