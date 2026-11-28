#if os(iOS)
import AppIntents
import Foundation
import SwiftData
import WidgetKit

/// Puts text into the inbox without opening the app. It goes the way of the share sheet (`ShareInbox`): the app
/// takes it in as a note when it runs next, at once when it is open.
struct AddToInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Porridge Inbox"
    static let description = IntentDescription("Puts a note into the Porridge inbox without opening the app.")
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "What should go into the inbox?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to the Porridge inbox")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .result(dialog: "Nothing to add.") }
        try await MainActor.run { try WidgetSync.addToInbox(trimmed) }
        await MainActor.run { NotificationCenter.default.post(name: .porridgeShareInboxChanged, object: nil) }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.Kind.inbox)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.Kind.inboxCount)
        return .result(dialog: "Added to your inbox.")
    }
}

/// The priorities a shortcut can give a new to-do (`TodoPriority`).
enum TodoPriorityOption: String, AppEnum {
    case high, medium, low

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Priority"
    static let caseDisplayRepresentations: [TodoPriorityOption: DisplayRepresentation] = [
        .high: DisplayRepresentation(title: "High", image: .init(systemName: "exclamationmark.3")),
        .medium: DisplayRepresentation(title: "Medium", image: .init(systemName: "exclamationmark.2")),
        .low: DisplayRepresentation(title: "Low", image: .init(systemName: "exclamationmark")),
    ]

    var priority: TodoPriority {
        switch self {
        case .high: .high
        case .medium: .medium
        case .low: .low
        }
    }
}

/// The store is not open (the app could not start it for the shortcut).
enum TodoShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case storeUnavailable
    case todoNotFound
    case bowlNotFound

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .storeUnavailable: "Porridge could not open your notes. Open Porridge once and try again."
        case .todoNotFound: "This to-do is no longer open."
        case .bowlNotFound: "This bowl is no longer available. Choose another one or leave Bowl empty for the inbox."
        }
    }
}

/// Adds a to-do to the Inbox without opening the app (owner, 2026-11-28, part T7): the ways of `Todos` (`TodoShortcut`,
/// `Todos.add`), so it syncs, rings and shows in the widgets like one made in the app. A day in the title counts when
/// no Due Date is given ("Call Mom tomorrow 3pm").
struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add To-do"
    static let description = IntentDescription(
        "Adds a to-do to the Porridge inbox or a bowl without opening the app. Without a due date, a day in the title (“Call Mom tomorrow 3pm”) becomes its due date and reminder."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Title", requestValueDialog: "What do you need to do?")
    var title: String

    @Parameter(title: "Due Date", description: "The day it is due. A time other than midnight also reminds you then.")
    var dueDate: Date?

    @Parameter(title: "Priority")
    var priority: TodoPriorityOption?

    @Parameter(title: "Notes", description: "List lines (“- Milk”) become subtasks.", inputOptions: String.IntentInputOptions(multiline: true))
    var notes: String?

    @Parameter(title: "Subtasks", description: "Each item becomes a subtask.")
    var subtasks: [String]?

    @Parameter(title: "Bowl", description: "The bowl it goes into. Empty: the inbox.")
    var bowl: BowlEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$title) to Porridge") {
            \.$bowl
            \.$dueDate
            \.$priority
            \.$notes
            \.$subtasks
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // The bowl as it is now: still there, active and not seen only.
        var folder: NoteFolder?
        if let bowl {
            guard let found = BowlEntityQuery.bowls().first(where: { $0.id == bowl.id }) else { throw TodoShortcutError.bowlNotFound }
            folder = found
        }
        let request = TodoShortcut.Request(
            title: title, due: dueDate, priority: priority?.priority, notes: notes, subtasks: subtasks ?? [], bowlID: folder?.id
        )
        guard let plan = TodoShortcut.plan(request) else { return .result(value: "", dialog: "Nothing to add.") }
        guard let context = TodoShortcut.context else { throw TodoShortcutError.storeUnavailable }
        let note = Todos.add(plan, in: context)
        await TodoShortcut.didChange(context, reminder: plan.remind != nil)
        return .result(value: note.displayTitle, dialog: IntentDialog(stringLiteral: TodoShortcut.confirmation(plan, bowl: folder?.name)))
    }
}

/// A bowl a to-do can go into, for "Add To-do" (`AddTodoIntent`): chosen from a list or by its name.
struct BowlEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bowl"
    static let defaultQuery = BowlEntityQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(_ folder: NoteFolder) {
        id = folder.id
        name = folder.name
    }
}

/// The active bowls that may be changed here (`TodoShortcut.bowls`: not archived, not shared to view only), by name.
struct BowlEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [BowlEntity] {
        let wanted = Set(identifiers)
        return Self.bowls().filter { wanted.contains($0.id) }.map(BowlEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [BowlEntity] {
        let words = string.split(whereSeparator: \.isWhitespace)
        return Self.bowls().filter { bowl in
            words.allSatisfy { bowl.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }.map(BowlEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [BowlEntity] {
        Self.bowls().map(BowlEntity.init)
    }

    @MainActor
    static func bowls() -> [NoteFolder] {
        guard let context = TodoShortcut.context else { return [] }
        return TodoShortcut.bowls((try? context.fetch(FetchDescriptor<NoteFolder>())) ?? [])
    }
}

/// An open to-do, for "Complete To-do" (`CompleteTodoShortcutIntent`): chosen from a list or by its title.
struct TodoEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "To-do"
    static let defaultQuery = TodoEntityQuery()

    let id: UUID
    let title: String
    /// "Due Tomorrow", empty without a due day.
    let due: String

    var displayRepresentation: DisplayRepresentation {
        due.isEmpty ? DisplayRepresentation(title: "\(title)") : DisplayRepresentation(title: "\(title)", subtitle: "\(due)")
    }

    @MainActor
    init(_ note: Note) {
        id = note.id
        title = note.displayTitle
        due = note.todoDue.map { String(localized: "Due \(Todos.dueLabel($0))") } ?? ""
    }
}

/// The open to-dos, by due day as the To-dos page lists them; found by the words of their title and subtasks.
struct TodoEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [TodoEntity] {
        let wanted = Set(identifiers)
        return Self.open().filter { wanted.contains($0.id) }.map(TodoEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [TodoEntity] {
        TodoSearch.filter(Self.open(), query: string).map(TodoEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [TodoEntity] {
        Self.open().map(TodoEntity.init)
    }

    /// Open to-dos not deleted, not in a bowl shared to view only, by due day.
    @MainActor
    static func open() -> [Note] {
        guard let context = TodoShortcut.context else { return [] }
        let state = TodoState.open.rawValue
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.todoStateRaw == state && $0.deletedAt == nil })
        let notes = ((try? context.fetch(descriptor)) ?? []).filter { !BowlSharing.shared.isReadOnly($0) }
        return Todos.byDue(notes)
    }
}

/// Ticks an open to-do done without opening the app (owner, 2026-11-28, part T7), the way of its box
/// (`Todos.setDone`): a repeating one moves on to its next round and its round goes into the Logbook.
/// (`CompleteTodoIntent` is the widget's box, not offered in the Shortcuts app.)
struct CompleteTodoShortcutIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete To-do"
    static let description = IntentDescription("Marks an open to-do in Porridge as done without opening the app.")
    static let openAppWhenRun = false

    @Parameter(title: "To-do", requestValueDialog: "Which to-do is done?")
    var todo: TodoEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Complete \(\.$todo)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let context = TodoShortcut.context else { throw TodoShortcutError.storeUnavailable }
        guard let note = TodoEntityQuery.open().first(where: { $0.id == todo.id }) else { throw TodoShortcutError.todoNotFound }
        let wasDue = note.todoDue
        Todos.setDone(true, note, in: context)
        await TodoShortcut.didChange(context, reminder: false)
        if note.isDone { return .result(dialog: "Done: “\(note.displayTitle)”.") }
        if let next = note.todoDue, next != wasDue {
            return .result(dialog: "Done. “\(note.displayTitle)” is due again \(Todos.dueLabel(next)).")
        }
        return .result(dialog: "Done: “\(note.displayTitle)”.")
    }
}

/// The titles of the open to-dos, due ones first: from the copy the app keeps for its widgets (`WidgetSnapshot`),
/// so it works without opening the app.
struct GetOpenTodosIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Open To-dos"
    static let description = IntentDescription("Returns the titles of your open to-dos in Porridge, overdue and due first.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let titles = Self.titles(WidgetStore.snapshot(), pending: WidgetStore.pendingCompletions())
        let dialog: IntentDialog = titles.isEmpty
            ? "You have no open to-dos."
            : titles.count == 1 ? "You have 1 open to-do: \(titles[0])." : "You have \(titles.count) open to-dos."
        return .result(value: titles, dialog: dialog)
    }

    /// Open to-dos by due day; those ticked in a widget and not yet taken in are left out.
    static func titles(_ snapshot: WidgetSnapshot?, pending: [WidgetStore.Completion]) -> [String] {
        guard let snapshot else { return [] }
        let ticked = Set(pending.map(\.id))
        return snapshot.todos.filter { !ticked.contains($0.id) }.map(\.title)
    }
}

/// Opens the search with what to look for.
struct SearchPorridgeIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Porridge"
    static let description = IntentDescription("Opens Porridge and searches your notes, meetings and links.")
    static let openAppWhenRun = true

    @Parameter(title: "Search For", requestValueDialog: "What are you looking for?")
    var query: String

    static var parameterSummary: some ParameterSummary {
        Summary("Search Porridge for \(\.$query)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionCenter.request(.search(query))
        return .result()
    }
}

/// Opens the inbox.
struct OpenInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Inbox"
    static let description = IntentDescription("Opens the Porridge inbox.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionCenter.request(.openInbox)
        return .result()
    }
}

/// Opens Today.
struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today"
    static let description = IntentDescription("Opens Today in Porridge: the day's appointments and the to-dos due.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionCenter.request(.openToday)
        return .result()
    }
}

/// Opens the Bowls place.
struct OpenBowlsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Bowls"
    static let description = IntentDescription("Opens your bowls in Porridge.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionCenter.request(.openBowls)
        return .result()
    }
}

/// Opens the Chat place: ask your bowls.
struct OpenChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Chat"
    static let description = IntentDescription("Opens the chat in Porridge to ask your bowls a question.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionCenter.request(.openChat)
        return .result()
    }
}
#endif
