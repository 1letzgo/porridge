import Foundation
import SwiftData

// MARK: - The Mac's Inbox rail (woday stage 6)

/// What the Mac's Inbox rail shows (woday stage 6, owner decision E6 as recommended: a third mode of the inspector,
/// Details · Record · Inbox; E10: none on the iPad). One choice per window, kept with the window's state; nothing is
/// stored in the model. Archive, Recently Deleted and the chat are not offered.
enum RailScope: Hashable, Codable, Sendable {
    /// Everything in no bowl, newest first (the default).
    case inbox
    /// Every open to-do, by due day.
    case todos
    /// The open to-dos without a due day: the ones to plan.
    case noDueDate
    /// What came in today, newest first.
    case capturedToday
    /// One bowl with everything in it.
    case bowl(UUID)
    /// A saved search (`SmartFilter`).
    case smartFilter(UUID)

    /// The scope a to-do made from the rail's field lands in when Return makes a to-do (`InboxRail.capture`).
    var isTodoScope: Bool { self == .todos || self == .noDueDate }
}

/// The content of the Inbox rail and its capture line, shared so it can be tested on iOS (the rail itself is the
/// Mac's `RailViewController`).
@MainActor
enum InboxRail {
    /// The kinds the rail's Filter offers, in the order of the Inbox's and a bowl's filter.
    static let kinds: [SmartFilterKind] = [.todos, .meetings, .notes, .links, .images, .files]

    /// The scope as it can be shown: a bowl deleted, archived or gone from this device, or a smart filter deleted,
    /// falls back to the Inbox.
    static func resolved(_ scope: RailScope, bowls: [NoteFolder], filters: [SmartFilter]) -> RailScope {
        switch scope {
        case .bowl(let id):
            guard let bowl = bowls.first(where: { $0.id == id }), !bowl.isArchived else { return .inbox }
            return scope
        case .smartFilter(let id):
            return filters.contains(where: { $0.id == id }) ? scope : .inbox
        case .inbox, .todos, .noDueDate, .capturedToday:
            return scope
        }
    }

    /// The rail's title: "Inbox", "To-dos", "No Due Date", "Captured Today", the bowl's or the smart filter's name.
    static func title(_ scope: RailScope, bowls: [NoteFolder], filters: [SmartFilter]) -> String {
        switch resolved(scope, bowls: bowls, filters: filters) {
        case .inbox: String(localized: "Inbox")
        case .todos: String(localized: "To-dos")
        case .noDueDate: String(localized: "No Due Date")
        case .capturedToday: String(localized: "Captured Today")
        case .bowl(let id): bowls.first { $0.id == id }?.name ?? String(localized: "Inbox")
        case .smartFilter(let id): filters.first { $0.id == id }?.name ?? String(localized: "Inbox")
        }
    }

    /// The entries of a scope, in the order of the place they come from, narrowed to a kind (nil: all): the Inbox
    /// newest first; To-dos the open ones by due day (`Todos.byDue`); No Due Date the open ones without a day, newest
    /// first; Captured Today what was made today and is not a done to-do, newest first; a bowl as its own list
    /// (`Projects.ordered`); a smart filter as its results. Never deleted entries.
    static func notes(_ scope: RailScope, in all: [Note], bowls: [NoteFolder], filters: [SmartFilter], kind: SmartFilterKind? = nil,
                      now: Date = Date(), calendar: Calendar = .current) -> [Note] {
        let live = all.filter { !$0.isDeleted }
        let found: [Note]
        switch resolved(scope, bowls: bowls, filters: filters) {
        case .inbox:
            found = Inbox.notes(live)
        case .todos:
            found = Todos.byDue(live.filter { $0.isTodo && !$0.isDone })
        case .noDueDate:
            found = live.filter { $0.isTodo && !$0.isDone && $0.todoDue == nil }.sorted { $0.createdAt > $1.createdAt }
        case .capturedToday:
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
            found = live.filter { $0.createdAt >= start && $0.createdAt < end && !($0.isTodo && $0.isDone) }
                .sorted { $0.createdAt > $1.createdAt }
        case .bowl(let id):
            let key = id.uuidString
            found = Projects.ordered(live.filter { $0.projectIDs.contains(key) })
        case .smartFilter(let id):
            guard let filter = filters.first(where: { $0.id == id }) else { return [] }
            found = SmartFilters.results(filter.criteria, in: live)
        }
        guard let kind else { return found }
        // The Filter is a bowl's filter: each entry under its one kind (`EntryKind`), a to-do whatever it holds.
        guard let entryKind = kind.entryKind else { return found.filter(kind.matches) }
        return found.filter { EntryKind($0) == entryKind }
    }

    /// What the rail says when a scope has nothing (with a kind chosen: "No Links Here").
    static func emptyTitle(_ scope: RailScope, kind: SmartFilterKind?) -> String {
        if let kind { return emptyTitle(kind) }
        return switch scope {
        case .inbox: String(localized: "Inbox Empty")
        case .todos: String(localized: "Nothing to Do")
        case .noDueDate: String(localized: "Every To-do Has a Day")
        case .capturedToday: String(localized: "Nothing Captured Today")
        case .bowl, .smartFilter: String(localized: "Nothing Here Yet")
        }
    }

    private static func emptyTitle(_ kind: SmartFilterKind) -> String {
        switch kind {
        case .openTodos: String(localized: "No Open To-dos Here")
        case .todos: String(localized: "No To-dos Here")
        case .meetings: String(localized: "No Meetings Here")
        case .notes: String(localized: "No Notes Here")
        case .links: String(localized: "No Links Here")
        case .images: String(localized: "No Images Here")
        case .files: String(localized: "No Files Here")
        case .documents: String(localized: "No Documents Here")
        }
    }

    // MARK: The capture line ("New in Inbox")

    /// What the capture line makes of the text typed.
    enum Capture: Equatable {
        /// A note with this title.
        case note(String)
        /// An open to-do with this title (a day in it becomes its due day afterwards, `Undoable.dueFromTitle`).
        case todo(String)
        /// A web address: a link, never a to-do (links never make tasks).
        case link(String)
    }

    /// Return makes a note, ⌘Return (`asTodo`) a to-do; in To-dos and No Due Date Return makes a to-do too. A web address typed alone ("https://…", "www.…") becomes a link either way. Nothing for
    /// empty text.
    static func capture(_ text: String, asTodo: Bool, scope: RailScope) -> Capture? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if !trimmed.contains(where: \.isWhitespace),
           lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www."),
           let address = LinkImport.webAddress(from: trimmed) {
            return .link(address)
        }
        return asTodo || scope.isTodoScope ? .todo(trimmed) : .note(trimmed)
    }

    /// The bowl (`Projects.key`) the capture line puts things into: the rail's bowl when it shows one that may be
    /// changed here, else none (the Inbox).
    static func destination(_ scope: RailScope, bowls: [NoteFolder], isReadOnly: (UUID) -> Bool = { _ in false }) -> String? {
        guard case .bowl(let id) = scope, let bowl = bowls.first(where: { $0.id == id }), !bowl.isArchived, !isReadOnly(id) else { return nil }
        return Projects.key(bowl)
    }

    /// The capture line's placeholder: "New in Inbox", "New To-do in Inbox" (To-dos, No Due Date), "New in
    /// Kitchen…" (a bowl).
    static func placeholder(_ scope: RailScope, bowls: [NoteFolder], isReadOnly: (UUID) -> Bool = { _ in false }) -> String {
        let place = destination(scope, bowls: bowls, isReadOnly: isReadOnly).flatMap { key in bowls.first { Projects.key($0) == key }?.name }
            ?? String(localized: "Inbox")
        return scope.isTodoScope ? String(localized: "New To-do in \(place)") : String(localized: "New in \(place)")
    }

    /// Makes the note or to-do of a capture, saved, in `bowl` (nil: the Inbox). A link is not made here (the link
    /// import fetches its page): nil.
    @discardableResult
    static func make(_ capture: Capture, bowl: String?, in context: ModelContext, now: Date = Date()) -> Note? {
        let title: String
        let todo: Bool
        switch capture {
        case .note(let text): title = text; todo = false
        case .todo(let text): title = text; todo = true
        case .link: return nil
        }
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.source = .note
        note.createdAt = now
        note.updatedAt = now
        if todo { note.todoState = .open }
        if let bowl {
            note.projectIDs = [bowl]
            note.filedAt = now
        }
        context.insert(note)
        try? context.save()
        return note
    }
}

// MARK: - Sidebar, inspector and the window's width (Mac)

/// How the Mac's main window shares its room between the sidebar and the inspector (woday stage 6): below
/// `sharedWidth` the two are not open together, the one opened last stays; below `railWidth` the inspector in its
/// Inbox mode (the rail) folds away and comes back once the window is wide enough again (from `railWidth`, and while
/// the sidebar is open only from `sharedWidth`, so it never takes the sidebar's place by itself). Details and Record
/// keep the rule of `sharedWidth` only.
enum SideRoom {
    /// Below this window width sidebar and inspector are not open together.
    static let sharedWidth: Double = 1130
    /// Below this window width the rail folds away.
    static let railWidth: Double = 880

    enum Side: Hashable { case sidebar, inspector }

    struct State: Equatable {
        var sidebarOpen: Bool
        var inspectorOpen: Bool
        /// The rail folded away by the width (not by the user): it comes back when there is room.
        var railParked = false
    }

    /// What is open at `width`, from what is open now. `railMode`: the inspector is in its Inbox mode.
    static func settle(_ state: State, width: Double, railMode: Bool, lastOpened: Side) -> State {
        var next = state
        if !railMode { next.railParked = false }
        if railMode, next.inspectorOpen, width < railWidth {
            next.inspectorOpen = false
            next.railParked = true
        } else if railMode, next.railParked, !next.inspectorOpen, width >= railWidth, width >= sharedWidth || !next.sidebarOpen {
            next.inspectorOpen = true
            next.railParked = false
        }
        if width < sharedWidth, next.sidebarOpen, next.inspectorOpen {
            switch lastOpened {
            case .sidebar: next.inspectorOpen = false
            case .inspector: next.sidebarOpen = false
            }
        }
        return next
    }
}
