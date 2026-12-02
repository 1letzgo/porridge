import Foundation
import SwiftData

/// How much a to-do matters (owner, 2026-11-28, "todo auch mit mehr Funktionen", part T4): three steps, stored as the
/// mark `@priority` ("high", "medium", "low"; no mark = no priority). Rows show it as "!!!", "!!" or "!" before the
/// title in navy (not red: red is late; not orange: that is links). A done to-do keeps it, shown dimmed.
enum TodoPriority: String, CaseIterable, Sendable {
    case high, medium, low

    /// High first: the order of every menu and of the groups by priority.
    static var ordered: [TodoPriority] { allCases }

    /// Higher matters more: high 3, medium 2, low 1 (none 0, see `Todos.priorityRank`).
    var rank: Int {
        switch self {
        case .high: 3
        case .medium: 2
        case .low: 1
        }
    }

    var title: String {
        switch self {
        case .high: String(localized: "High")
        case .medium: String(localized: "Medium")
        case .low: String(localized: "Low")
        }
    }

    /// The mark in a row, before the title.
    var marks: String {
        switch self {
        case .high: "!!!"
        case .medium: "!!"
        case .low: "!"
        }
    }

    /// The symbol in menus.
    var systemImage: String {
        switch self {
        case .high: "exclamationmark.3"
        case .medium: "exclamationmark.2"
        case .low: "exclamationmark"
        }
    }

    /// What VoiceOver says for the mark: "High priority".
    var accessibilityLabel: String {
        switch self {
        case .high: String(localized: "High priority")
        case .medium: String(localized: "Medium priority")
        case .low: String(localized: "Low priority")
        }
    }

    /// "high priority": the chat and the export, the same in every language.
    var plainText: String { rawValue + " priority" }
}

extension Note {
    /// The priority of a to-do (`TodoMark.priority`); nil without one or when the entry is no to-do. A note turned back
    /// loses it (`clearTodoMarks`).
    var todoPriority: TodoPriority? {
        get { isTodo ? mark(.priority).flatMap(TodoPriority.init(rawValue:)) : nil }
        set { setMark(.priority, newValue?.rawValue) }
    }
}

extension Todos {
    /// 0 without a priority.
    static func priorityRank(_ note: Note) -> Int { note.todoPriority?.rank ?? 0 }

    /// The minutes of the day of a to-do's reminder on its due day; nil without one (or one on another day).
    static func reminderMinutes(_ note: Note) -> Int? {
        guard let reminder = note.todoReminder, reminder.day == note.todoDue else { return nil }
        return reminder.hour * 60 + reminder.minute
    }

    /// The order of open to-dos everywhere (Today, a bowl's to-dos, Search, the widget, the Mac's list): by
    /// due day (earliest first, undated last); on the same day those with a reminder by its time before those without;
    /// then by priority, high first; otherwise as they came. True when `a` goes before `b`; nil when they are equal.
    static func dueOrder(_ a: Note, _ b: Note) -> Bool? {
        switch (a.todoDue, b.todoDue) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        switch (reminderMinutes(a), reminderMinutes(b)) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        let (x, y) = (priorityRank(a), priorityRank(b))
        return x != y ? x > y : nil
    }

    /// Sets the priority of a to-do, or takes it away (nil). A done one keeps it.
    @MainActor
    static func setPriority(_ priority: TodoPriority?, _ note: Note, in context: ModelContext) {
        // Entries in a bowl shared with me to view only stay as they are.
        guard note.isTodo, !BowlSharing.shared.isReadOnly(note), note.todoPriority != priority else { return }
        note.todoPriority = priority
        note.updatedAt = Date()
        guard note.modelContext != nil else { return }
        try? context.save()
    }
}
