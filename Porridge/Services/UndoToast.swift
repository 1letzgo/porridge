import Foundation
import Observation
import SwiftData

/// The one undo toast of the app (iOS and Mac): after something was deleted, moved or cleared, a short line with
/// "Undo" stays for a few seconds. Only the latest action can be undone this way; a new one replaces the toast.
/// Where a window has an `UndoManager` (the Mac), the same action is registered there too, so ⌘Z undoes it.
@MainActor
@Observable
final class UndoToast {
    static let shared = UndoToast()

    /// How long a toast stays.
    static let duration: TimeInterval = 8

    struct Offer: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let systemImage: String

        static func == (a: Offer, b: Offer) -> Bool { a.id == b.id }
    }

    private(set) var current: Offer?

    @ObservationIgnored private var undoAction: (() -> Void)?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    /// The manager the current action was also registered with, and its token there.
    @ObservationIgnored private weak var undoManager: UndoManager?
    @ObservationIgnored private var token: UndoToken?
    /// The name of the current action's step (for `keepStep(in:)`).
    @ObservationIgnored private var stepName: String?
    /// The Mac gives the undo manager of the window in front; iOS has none (the toast is the way back).
    @ObservationIgnored var undoManagerProvider: (@MainActor () -> UndoManager?)?

    private final class UndoToken: NSObject {}

    init() {}

    /// Shows the toast. `undo` runs once at most: from the toast, or from the undo manager.
    func offer(_ message: String, systemImage: String = "arrow.uturn.backward", undo: @escaping () -> Void) {
        retire()
        let offer = Offer(message: message, systemImage: systemImage)
        current = offer
        undoAction = undo
        if let manager = undoManagerProvider?() {
            register(message, in: manager)
        }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.duration))
            guard !Task.isCancelled else { return }
            self?.expire(offer.id)
        }
    }

    private func register(_ message: String, in manager: UndoManager) {
        let token = UndoToken()
        manager.registerUndo(withTarget: token) { [weak self] _ in
            MainActor.assumeIsolated { self?.runUndo(fromManager: true) }
        }
        manager.setActionName(message)
        self.token = token
        stepName = message
        undoManager = manager
    }

    /// `manager` was emptied (an editor went away or loaded another text, `NoteTextCoordinator.forgetOwnUndoSteps`, `forgetUndo`): the action not yet undone keeps
    /// its step there, so ⌘Z still undoes it on the Mac.
    func keepStep(in manager: UndoManager) {
        guard undoAction != nil, undoManager === manager, let stepName else { return }
        guard manager.groupsByEvent else {
            // A manager that groups by hand (tests): a group of its own.
            manager.beginUndoGrouping()
            register(stepName, in: manager)
            manager.endUndoGrouping()
            return
        }
        // Emptied in the middle of an event, the manager's group of that event is gone while it still means to close
        // it: the step goes in with the next turn of the run loop, in a group of its own (registered right away, the
        // group never closed and ⌘Z raised an exception).
        let token = self.token
        DispatchQueue.main.async { [weak self, weak manager] in
            MainActor.assumeIsolated {
                guard let self, let manager, self.token === token, self.undoAction != nil, self.undoManager === manager else { return }
                self.register(stepName, in: manager)
            }
        }
    }

    /// The toast's "Undo".
    func undo() {
        runUndo(fromManager: false)
    }

    /// Closes the toast; the action stays done (⌘Z still undoes it on the Mac).
    func dismiss() {
        expiry?.cancel()
        expiry = nil
        current = nil
    }

    /// Keeps the toast while the pointer rests on it (the Mac), then gives it its time again.
    func hold(_ held: Bool) {
        guard let offer = current else { return }
        expiry?.cancel()
        expiry = nil
        guard !held else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.expire(offer.id)
        }
    }

    private func expire(_ id: UUID) {
        guard current?.id == id else { return }
        current = nil
        expiry = nil
    }

    private func runUndo(fromManager: Bool) {
        let action = undoAction
        undoAction = nil
        if !fromManager, let token { undoManager?.removeAllActions(withTarget: token) }
        token = nil
        stepName = nil
        undoManager = nil
        dismiss()
        action?()
    }

    /// A new toast replaces the old one: the old action is not offered on the toast any more, but stays in the
    /// undo manager where it was registered.
    private func retire() {
        expiry?.cancel()
        expiry = nil
        undoAction = nil
        token = nil
        undoManager = nil
        current = nil
    }
}

/// What of a note an undoable action may change, taken before and after it. Undo puts back only the fields the
/// action changed, so an edit made in between (on this device or another) is kept.
struct NoteSnapshot: Equatable {
    var projectIDs: [String]
    var filedAt: Date?
    var suggestedProjectIDs: [String]
    var deletedAt: Date?
    var isPinned: Bool
    var labels: [String]
    var attachmentsData: Data?
    var todoStateRaw: String?
    var todoDoneAt: Date?
    var todoDueDay: String?
    /// Holds the repeat rule of a to-do (`Note.todoRepeat`).
    var todoSuggestionsRaw: String?
    /// The text: ticking a to-do done ticks its subtasks too.
    var text: String

    init(_ note: Note) {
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
    }

    /// Writes back the fields that differ between `before` (self) and `after` onto the note. Returns whether
    /// anything changed.
    @discardableResult
    func restore(onto note: Note, changedFrom after: NoteSnapshot) -> Bool {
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
        // The text only while nobody wrote in it since: typing is never taken back.
        if text != after.text, note.text == after.text {
            note.text = text
            changed = true
        }
        return changed
    }
}

@MainActor
extension Todos {
    /// The box of a list row: ticks or unticks the to-do. Where the list shows only open to-dos (Today, To-dos) a to-do ticked
    /// done leaves the list, so it comes with the undo toast (`Undoable.done`); where it shows only done ones (the
    /// Logbook) one unticked leaves it the same way (`Undoable.notDone`).
    static func tick(_ note: Note, leavesList: Bool, in context: ModelContext) {
        if leavesList, !note.isDone {
            Undoable.done([note], in: context)
        } else if leavesList {
            Undoable.notDone([note], in: context)
        } else {
            setDone(!note.isDone, note, in: context)
        }
    }
}

/// Actions on notes that can be taken back from the toast: delete, move to a bowl or the inbox, changes to several
/// at once, clearing what a document is, removing a tag. Each one does what the plain call did before and then
/// offers its undo.
@MainActor
enum Undoable {
    /// Runs `change` on `notes` and offers to undo it when it changed anything.
    static func run(_ message: String, systemImage: String = "arrow.uturn.backward", notes: [Note], in context: ModelContext,
                    toast: UndoToast = .shared, _ change: () -> Void) {
        let before = notes.map { ($0, NoteSnapshot($0)) }
        change()
        let changes = before.compactMap { note, old -> (Note, NoteSnapshot, NoteSnapshot)? in
            let new = NoteSnapshot(note)
            return new == old ? nil : (note, old, new)
        }
        guard !changes.isEmpty else { return }
        toast.offer(message, systemImage: systemImage) {
            let now = Date()
            var any = false
            for (note, old, new) in changes where note.modelContext != nil {
                if old.restore(onto: note, changedFrom: new) {
                    note.updatedAt = now
                    any = true
                }
            }
            if any { try? context.save() }
        }
    }

    /// Ticks to-dos done where they then leave the list (Today, triage, the selection bar): "Done: “…”" with Undo. A
    /// repeating one moves on to its next round, and Undo brings it back to this one (subtasks unticked again).
    static func done(_ notes: [Note], in context: ModelContext, toast: UndoToast = .shared) {
        let todos = notes.filter { $0.isTodo && !$0.isDone && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        guard !todos.isEmpty else { return }
        let message = todos.count == 1 ? String(localized: "Done: “\(todos[0].displayTitle)”") : String(localized: "\(todos.count) to-dos done")
        run(message, systemImage: "checkmark.square", notes: todos, in: context, toast: toast) {
            todos.forEach { Todos.setDone(true, $0, in: context) }
        }
    }

    /// Opens done to-dos again where they then leave the list (the Logbook): "Not done: “…”" with Undo, which ticks
    /// them done again with their own day and subtasks.
    static func notDone(_ notes: [Note], in context: ModelContext, toast: UndoToast = .shared) {
        let todos = notes.filter { $0.isTodo && $0.isDone && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        guard !todos.isEmpty else { return }
        let message = todos.count == 1 ? String(localized: "Not done: “\(todos[0].displayTitle)”") : String(localized: "\(todos.count) to-dos not done")
        run(message, systemImage: "square", notes: todos, in: context, toast: toast) {
            todos.forEach { Todos.setDone(false, $0, in: context) }
        }
    }

    /// Sets the due day of several to-dos at once, or takes it away (nil): "Due date set for 3 to-dos" with Undo,
    /// which puts back each one's own day (the selection bar, a menu for several). One to-do alone changes without a
    /// toast, as from its chip.
    static func due(_ key: String?, _ notes: [Note], in context: ModelContext, toast: UndoToast = .shared) {
        let todos = notes.filter { $0.isTodo && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        guard !todos.isEmpty else { return }
        guard todos.count > 1 else { return Todos.setDue(key, todos[0], in: context) }
        let message = key == nil ? String(localized: "Due date cleared for \(todos.count) to-dos")
            : String(localized: "Due date set for \(todos.count) to-dos")
        run(message, systemImage: "calendar", notes: todos, in: context, toast: toast) {
            todos.forEach { Todos.setDue(key, $0, in: context) }
        }
    }

    /// Moves to-dos to a day from Today's cards ("Move to Today", "Move to Tomorrow", "Pick a Day"): their due day is
    /// set as anywhere (`Todos.setDue`: a reminder moves along at its time, a repeating one counts from the new day),
    /// with one toast "Moved 2 to-dos to tomorrow" (for one "Due Tomorrow") whose Undo puts back each one's own day.
    /// A nil key (a drop on the agenda's "No Date", `DayDrop`) takes the due day away: "No Due Date".
    static func moveDue(_ key: String?, _ notes: [Note], in context: ModelContext, now: Date = TodayClock.now, toast: UndoToast = .shared) {
        let todos = notes.filter { $0.isTodo && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        guard !todos.isEmpty else { return }
        let message = key.map { TodayPlan.moveMessage($0, count: todos.count, now: now) } ?? TodayPlan.clearMessage(count: todos.count)
        run(message, systemImage: "calendar", notes: todos, in: context, toast: toast) {
            todos.forEach { Todos.setDue(key, $0, in: context) }
        }
    }

    /// Sets the priority of several to-dos at once, or takes it away (nil): "Priority set for 3 to-dos" with Undo,
    /// which puts back each one's own (the selection bar's More, a menu for several on the Mac). One to-do alone
    /// changes without a toast, as from its row's menu.
    static func priority(_ priority: TodoPriority?, _ notes: [Note], in context: ModelContext, toast: UndoToast = .shared) {
        let todos = notes.filter { $0.isTodo && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        guard !todos.isEmpty else { return }
        guard todos.count > 1 else { return Todos.setPriority(priority, todos[0], in: context) }
        let message = priority == nil ? String(localized: "Priority cleared for \(todos.count) to-dos")
            : String(localized: "Priority set for \(todos.count) to-dos")
        run(message, systemImage: "exclamationmark", notes: todos, in: context, toast: toast) {
            todos.forEach { Todos.setPriority(priority, $0, in: context) }
        }
    }

    /// A to-do's title was confirmed (Return, or the field left after typing): a day at its end or start ("Call Mom
    /// tomorrow", `TodoDateParser`) becomes its due day and leaves the title, with the toast "Due Tomorrow" whose Undo
    /// puts back the title as typed and no due day; that title is then not read again (`TodoMark.keptTitle`). Only for
    /// an open to-do without a due day; a time typed with it becomes its reminder (`TodoMark.remind`). Returns whether it changed.
    @discardableResult
    static func dueFromTitle(_ note: Note, in context: ModelContext, now: Date = Date(), calendar: Calendar = .current,
                             locale: Locale = .current, toast: UndoToast = .shared) -> Bool {
        guard note.isTodo, !note.isDone, !note.isDeleted, note.todoDue == nil, note.canBeTodo,
              !BowlSharing.shared.isReadOnly(note) else { return false }
        let typed = note.title
        guard note.mark(.keptTitle) != typed,
              let found = TodoDateParser.parse(typed, now: now, calendar: calendar, locale: locale) else { return false }
        let oldDue = note.todoDueDay
        note.title = found.title
        note.titleIsCustom = true
        note.todoDueDay = found.dueDay
        note.setMark(.remind, found.remind)
        note.updatedAt = now
        if note.modelContext != nil { try? context.save() }
        // A time typed with the day is a reminder: the first one asks whether Porridge may notify.
        if found.remind != nil { TodoReminderScheduler.shared.reminderWasSet() }

        let label = Todos.dueLabel(found.dueDay, now: now, calendar: calendar, locale: locale)
        let message: String
        if let hour = found.hour, let minute = found.minute,
           let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            message = String(localized: "Due \(label) at \(formatter.string(from: time))")
        } else {
            message = String(localized: "Due \(label)")
        }
        let shortened = found.title, day = found.dueDay, remind = found.remind
        toast.offer(message, systemImage: "calendar") {
            // Only what this changed and nobody changed since.
            if note.title == shortened { note.title = typed }
            if note.todoDueDay == day { note.todoDueDay = oldDue }
            if let remind, note.mark(.remind) == remind { note.setMark(.remind, nil) }
            note.setMark(.keptTitle, typed)
            note.updatedAt = Date()
            if note.modelContext != nil { try? context.save() }
        }
        return true
    }

    /// Moves notes to Recently Deleted.
    static func trash(_ notes: [Note], in context: ModelContext) {
        let saved = notes.filter { $0.modelContext != nil && !$0.isDeleted }
        guard !saved.isEmpty else { return }
        run(deletedMessage(saved), systemImage: "trash", notes: saved, in: context) {
            saved.forEach { NoteStore.trash($0, in: context) }
        }
    }

    /// Into one bowl (in place of the one they are in), or back to the inbox (nil).
    static func move(_ notes: [Note], toBowl bowl: String?, named name: String?, in context: ModelContext) {
        // Not into a bowl shared with me to view only, and not out of one.
        if let bowl, BowlSharing.shared.isReadOnly(UUID(uuidString: bowl)) { return }
        let notes = notes.filter { !BowlSharing.shared.isReadOnly($0) }
        guard !notes.isEmpty else { return }
        run(movedMessage(count: notes.count, to: name), systemImage: bowl == nil ? "tray" : "folder", notes: notes, in: context) {
            if let bowl, notes.count == 1, let note = notes.first {
                Inbox.file(note, into: bowl, in: context)
            } else {
                Documents.apply(.move(toBowl: bowl), to: notes, in: context)
            }
        }
    }

    /// Takes the note out of the bowl; out of its only one, it is back in the inbox.
    static func remove(_ project: NoteFolder, from note: Note, in context: ModelContext) {
        guard !BowlSharing.shared.isReadOnly(project.id), !BowlSharing.shared.isReadOnly(note) else { return }
        run(String(localized: "Removed from “\(project.name)”"), systemImage: "tray", notes: [note], in: context) {
            Projects.remove(project, from: note, in: context)
        }
    }

    /// The bowl menu's toggle: into the bowl, or out of it when it is in it already.
    static func toggle(_ project: NoteFolder, on note: Note, in context: ModelContext) {
        guard !BowlSharing.shared.isReadOnly(project.id), !BowlSharing.shared.isReadOnly(note) else { return }
        if note.projectIDs.contains(Projects.key(project)) {
            remove(project, from: note, in: context)
        } else {
            move([note], toBowl: Projects.key(project), named: project.name, in: context)
        }
    }

    /// A change for several selected entries at once (`Documents.apply`).
    static func apply(_ change: Documents.BulkChange, to notes: [Note], bowlName: String? = nil, in context: ModelContext) {
        let message: String
        switch change {
        case .move(let bowl):
            move(notes, toBowl: bowl, named: bowlName, in: context)
            return
        case .kind(let kind):
            message = kind.map { String(localized: "Kind set to \($0.title)") } ?? String(localized: "Kind removed")
        case .sender(let sender):
            message = (sender?.isEmpty ?? true) ? String(localized: "Sender removed") : String(localized: "Sender set")
        }
        run(message, systemImage: "doc", notes: notes, in: context) {
            Documents.apply(change, to: notes, in: context)
        }
    }

    /// The cross on a document's chip: what it is, taken away.
    static func clearDocument(_ note: Note, in context: ModelContext) {
        run(String(localized: "Document info cleared"), systemImage: "doc", notes: [note], in: context) {
            Documents.clear(note, in: context)
        }
    }

    /// Takes a tag of the tag field off the note.
    static func removeTag(_ tag: String, from note: Note, in context: ModelContext) {
        run(String(localized: "Removed #\(tag)"), systemImage: "number", notes: [note], in: context) {
            note.labels.removeAll { $0.lowercased() == tag.lowercased() }
            note.updatedAt = Date()
            try? context.save()
        }
    }

    // MARK: Messages

    static func deletedMessage(_ notes: [Note]) -> String {
        if notes.count == 1, let note = notes.first {
            return String(localized: "Deleted “\(note.displayTitle)”")
        }
        return String(localized: "Deleted \(notes.count) entries")
    }

    static func movedMessage(count: Int, to name: String?) -> String {
        let place = name ?? String(localized: "Inbox")
        return count == 1 ? String(localized: "Moved to “\(place)”") : String(localized: "Moved \(count) entries to “\(place)”")
    }
}
