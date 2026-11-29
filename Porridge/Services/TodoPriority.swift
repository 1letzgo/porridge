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
    /// "Priority" ▸ High, Medium, Low, None in every menu.
    static var priorityMenuTitle: String { String(localized: "Priority") }

    /// 0 without a priority.
    static func priorityRank(_ note: Note) -> Int { note.todoPriority?.rank ?? 0 }

    /// The minutes of the day of a to-do's reminder on its due day; nil without one (or one on another day).
    static func reminderMinutes(_ note: Note) -> Int? {
        guard let reminder = note.todoReminder, reminder.day == note.todoDue else { return nil }
        return reminder.hour * 60 + reminder.minute
    }

    /// The order of open to-dos everywhere (the To-dos page, Today, a bowl's to-dos, the widget, the Mac's list): by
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

// MARK: - Grouping and sorting the To-dos page

/// How the To-dos page groups its open to-dos (its sort menu, per device; iPhone, iPad and Mac).
enum TodoGrouping: String, CaseIterable, Sendable {
    /// The agenda (`Todos.agenda`): Overdue, Today, Tomorrow, each day of the week, Later, No Date.
    case dueDate
    /// "Inbox" first, then the bowls by name.
    case bowl
    /// High, Medium, Low, No Priority.
    case priority

    static let key = "todosGroupBy"

    /// The one chosen on this device; Due Date when none was.
    static var current: TodoGrouping {
        get { UserDefaults.standard.string(forKey: key).flatMap(TodoGrouping.init(rawValue:)) ?? .dueDate }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .dueDate: String(localized: "Due Date")
        case .bowl: String(localized: "Bowl")
        case .priority: String(localized: "Priority")
        }
    }
}

/// How the To-dos page sorts within each group (its sort menu, per device).
enum TodoSorting: String, CaseIterable, Sendable {
    /// `Todos.dueOrder`: day, reminder time, priority.
    case dueDate
    /// High first, then by due day.
    case priority
    /// A to Z, as the Finder sorts names.
    case title
    /// The oldest first, as a queue.
    case created

    static let key = "todosSortBy"

    static var current: TodoSorting {
        get { UserDefaults.standard.string(forKey: key).flatMap(TodoSorting.init(rawValue:)) ?? .dueDate }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .dueDate: String(localized: "Due Date")
        case .priority: String(localized: "Priority")
        case .title: String(localized: "Title")
        case .created: String(localized: "Date Created")
        }
    }
}

/// Which to-dos the To-dos page shows (its menu "Group and Sort" › Show, per device; woday stage 4): every open to-do
/// (All Bowls, the default), those in no bowl (Inbox Only) or those of one bowl. Only a view: nothing moves. Kept as
/// "all", "inbox" or "bowl:<key>" (`Projects.key`) under `todosShowBowl`, on this device only (no synced field).
enum TodoBowlFilter: Hashable, Sendable, RawRepresentable {
    case all
    case inbox
    /// One bowl, by its key (`Projects.key`).
    case bowl(String)

    static let key = "todosShowBowl"

    init?(rawValue: String) {
        switch rawValue {
        case "all": self = .all
        case "inbox": self = .inbox
        default:
            guard rawValue.hasPrefix("bowl:"), rawValue.count > 5 else { return nil }
            self = .bowl(String(rawValue.dropFirst(5)))
        }
    }

    var rawValue: String {
        switch self {
        case .all: "all"
        case .inbox: "inbox"
        case .bowl(let key): "bowl:" + key
        }
    }

    /// The one chosen on this device as stored (All Bowls when none or nonsense was); see `resolved` for the one in
    /// force.
    static var current: TodoBowlFilter {
        get { UserDefaults.standard.string(forKey: key).flatMap(TodoBowlFilter.init(rawValue:)) ?? .all }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The filter in force among `bowls`: a bowl deleted (here or on another device) or archived falls back to All
    /// Bowls, as archived bowls are not offered. The choice stays stored, so a bowl that comes back is shown again.
    func resolved(among bowls: [NoteFolder]) -> TodoBowlFilter {
        guard case .bowl(let key) = self else { return self }
        return bowls.contains { Projects.key($0) == key && !$0.isArchived } ? self : .all
    }

    /// Whether the to-do is shown. `bowlKeys`: the keys of every bowl there is; a to-do whose bowls are all gone counts
    /// as Inbox (as in Group By Bowl).
    func matches(_ note: Note, bowlKeys: Set<String>) -> Bool {
        switch self {
        case .all: true
        case .inbox: !note.projectIDs.contains(where: bowlKeys.contains)
        case .bowl(let key): note.projectIDs.contains(key)
        }
    }

    /// The chip's name: "Inbox" or the bowl's; nil for All Bowls.
    func name(among bowls: [NoteFolder]) -> String? {
        switch self {
        case .all: nil
        case .inbox: String(localized: "Inbox")
        case .bowl(let key): bowls.first { Projects.key($0) == key }?.name
        }
    }

    /// The bowls offered under Show: the pinned ones by name, then "Other Bowl" with the rest by name; never an
    /// archived one.
    static func offered(_ bowls: [NoteFolder]) -> (pinned: [NoteFolder], others: [NoteFolder]) {
        let active = bowls.filter { !$0.isArchived }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (active.filter(\.isPinned), active.filter { !$0.isPinned })
    }
}

extension Todos {
    /// The open to-dos in the order chosen for the To-dos page; ties keep the order of `byDue`.
    static func sorted(_ todos: [Note], by sorting: TodoSorting) -> [Note] {
        let base = byDue(todos)
        guard sorting != .dueDate else { return base }
        return base.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            switch sorting {
            case .dueDate: break
            case .priority:
                let (p, q) = (priorityRank(x), priorityRank(y))
                if p != q { return p > q }
            case .title:
                let order = x.displayTitle.localizedStandardCompare(y.displayTitle)
                if order != .orderedSame { return order == .orderedAscending }
            case .created:
                if x.createdAt != y.createdAt { return x.createdAt < y.createdAt }
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The open to-dos in the groups chosen for the To-dos page, each sorted as chosen; empty groups left out.
    /// `bowlNames`: the name of each bowl by its key (`Projects.key`); a to-do in none of them is in "Inbox".
    static func groups(
        _ todos: [Note], by grouping: TodoGrouping, sorting: TodoSorting, bowlNames: [String: String],
        now: Date = Date(), calendar: Calendar = .current
    ) -> [(title: String, notes: [Note])] {
        switch grouping {
        case .dueDate:
            return agenda(todos, sorting: sorting, now: now, calendar: calendar).map { ($0.heading, $0.notes) }
        case .priority:
            var buckets: [Int: [Note]] = [:]
            for note in todos { buckets[priorityRank(note), default: []].append(note) }
            let heads = TodoPriority.ordered.map { ($0.rank, $0.title) } + [(0, String(localized: "No Priority"))]
            return heads.compactMap { rank, title in
                buckets[rank].map { (title, sorted($0, by: sorting)) }
            }
        case .bowl:
            let inbox = String(localized: "Inbox")
            var buckets: [String: [Note]] = [:]
            for note in todos {
                let name = note.projectIDs.lazy.compactMap { bowlNames[$0] }.first ?? inbox
                buckets[name, default: []].append(note)
            }
            let names = buckets.keys.filter { $0 != inbox }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return ((buckets[inbox] == nil ? [] : [inbox]) + names).map { ($0, sorted(buckets[$0] ?? [], by: sorting)) }
        }
    }

    /// The tint of a group's head on the To-dos page: red for Overdue (grouped by due date), else the to-dos' green.
    static func isOverdueGroup(_ title: String, grouping: TodoGrouping) -> Bool {
        grouping == .dueDate && title == String(localized: "Overdue")
    }
}
