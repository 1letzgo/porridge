import Foundation

/// The fields of an entry an action may change, as they were at one moment: the one snapshot the undo toast
/// (`Undoable`), the chat's actions (`EntryActions.Undo`) and a new bowl's way back (`BowlChange.moved`) take before
/// a change. Each puts back its own fields in its own way (the methods below); the snapshot is the same.
struct EntrySnapshot: Equatable {
    let noteID: UUID
    let projectIDs: [String]
    let filedAt: Date?
    let suggestedProjectIDs: [String]
    let deletedAt: Date?
    let isPinned: Bool
    let labels: [String]
    let attachmentsData: Data?
    let todoStateRaw: String?
    let todoDoneAt: Date?
    let todoDueDay: String?
    /// Holds the repeat rule of a to-do (`Note.todoRepeat`) and its other marks.
    let todoSuggestionsRaw: String?
    /// The text: ticking a to-do done ticks its subtasks too.
    let text: String
    let updatedAt: Date

    init(_ note: Note) {
        noteID = note.id
        projectIDs = note.projectIDs
        filedAt = note.filedAt
        suggestedProjectIDs = note.suggestedProjectIDs
        deletedAt = note.deletedAt
        isPinned = note.isPinned
        labels = note.labels
        attachmentsData = note.attachmentsData
        todoStateRaw = note.todoStateRaw
        todoDoneAt = note.todoDoneAt
        todoDueDay = note.todoDueDay
        todoSuggestionsRaw = note.todoSuggestionsRaw
        text = note.text
        updatedAt = note.updatedAt
    }

    // MARK: The undo toast (`Undoable`)

    /// The same entry with the same fields, the time of the last change aside.
    func hasSameFields(as other: EntrySnapshot) -> Bool {
        projectIDs == other.projectIDs && filedAt == other.filedAt && suggestedProjectIDs == other.suggestedProjectIDs
            && deletedAt == other.deletedAt && isPinned == other.isPinned && labels == other.labels
            && attachmentsData == other.attachmentsData && todoStateRaw == other.todoStateRaw && todoDoneAt == other.todoDoneAt
            && todoDueDay == other.todoDueDay && todoSuggestionsRaw == other.todoSuggestionsRaw && text == other.text
    }

    /// The undo toast: writes back the fields that differ between `before` (self) and `after` onto the note. The text
    /// only while nobody wrote in it since: typing is never taken back. Returns whether anything changed; the caller
    /// sets `updatedAt`.
    @discardableResult
    func restore(onto note: Note, changedFrom after: EntrySnapshot) -> Bool {
        var changed = false
        func put<T: Equatable>(_ key: ReferenceWritableKeyPath<Note, T>, _ before: T, _ later: T) {
            guard before != later, note[keyPath: key] != before else { return }
            note[keyPath: key] = before
            changed = true
        }
        put(\.projectIDs, projectIDs, after.projectIDs)
        put(\.filedAt, filedAt, after.filedAt)
        put(\.suggestedProjectIDs, suggestedProjectIDs, after.suggestedProjectIDs)
        put(\.deletedAt, deletedAt, after.deletedAt)
        put(\.isPinned, isPinned, after.isPinned)
        put(\.labels, labels, after.labels)
        put(\.attachmentsData, attachmentsData, after.attachmentsData)
        put(\.todoStateRaw, todoStateRaw, after.todoStateRaw)
        put(\.todoDoneAt, todoDoneAt, after.todoDoneAt)
        put(\.todoDueDay, todoDueDay, after.todoDueDay)
        put(\.todoSuggestionsRaw, todoSuggestionsRaw, after.todoSuggestionsRaw)
        if text != after.text, note.text == after.text {
            note.text = text
            changed = true
        }
        return changed
    }

    // MARK: The chat's actions (`EntryActions`)

    /// The entry is as it was in the fields the chat's actions change (the time of the change aside; deleting and
    /// pinning are none of theirs).
    func matches(_ note: Note) -> Bool {
        let now = EntrySnapshot(note)
        return now.projectIDs == projectIDs && now.filedAt == filedAt && now.suggestedProjectIDs == suggestedProjectIDs
            && now.todoStateRaw == todoStateRaw && now.todoDoneAt == todoDoneAt && now.todoDueDay == todoDueDay
            && now.todoSuggestionsRaw == todoSuggestionsRaw && now.text == text && now.labels == labels && now.attachmentsData == attachmentsData
    }

    /// The chat's way back: puts back what the change changed (`after`: the entry right after it). A field changed
    /// again since then, here or on another device, keeps that later change. Without `after` everything is put back.
    /// The time of the change goes back too when nothing else happened to the entry.
    func restore(on note: Note, after: EntrySnapshot? = nil) {
        var restored = false
        var keptLater = false
        func put<T: Equatable>(_ key: ReferenceWritableKeyPath<Note, T>, _ before: T, _ later: T?) {
            let current = note[keyPath: key]
            if let later {
                guard before != later else { return }
                guard current == later else { keptLater = true; return }
            }
            guard current != before else { return }
            note[keyPath: key] = before
            restored = true
        }
        put(\.projectIDs, projectIDs, after?.projectIDs)
        put(\.filedAt, filedAt, after.map(\.filedAt))
        put(\.suggestedProjectIDs, suggestedProjectIDs, after?.suggestedProjectIDs)
        put(\.todoStateRaw, todoStateRaw, after.map(\.todoStateRaw))
        put(\.todoDoneAt, todoDoneAt, after.map(\.todoDoneAt))
        put(\.todoDueDay, todoDueDay, after.map(\.todoDueDay))
        put(\.todoSuggestionsRaw, todoSuggestionsRaw, after.map(\.todoSuggestionsRaw))
        put(\.text, text, after?.text)
        put(\.labels, labels, after?.labels)
        put(\.attachmentsData, attachmentsData, after.map(\.attachmentsData))
        guard restored else { return }
        // As it was when nothing else happened to it; otherwise it was just changed.
        note.updatedAt = keptLater ? Date() : updatedAt
    }

    // MARK: A new bowl's way back (`BowlMaking`)

    /// Puts the entry back where it was: its bowl, when it was filed, its suggestions.
    func restorePlace(on note: Note, now: Date = Date()) {
        note.projectIDs = projectIDs
        note.filedAt = filedAt
        note.suggestedProjectIDs = suggestedProjectIDs
        note.updatedAt = now
    }
}
