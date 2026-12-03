import Foundation
import SwiftData

// One run of the to-do sync for one account: read the synced lists, look up linked tasks missing from them, plan
// (`TaskSyncPlanner`), write into the provider, then into Porridge, and keep the links. Nothing starts it yet (no
// trigger, no Settings): that is the next stage.

// MARK: - Porridge's side

/// Porridge's side of a run, behind a protocol so that the run is tested with an in-memory store.
@MainActor
protocol TaskLocalSide: AnyObject {
    /// The entries that are or were to-dos, or name a task, and the bowls.
    func snapshot() -> (entries: [LocalEntry], bowls: [String: BowlState])
    /// Carries the changes out and saves once.
    func apply(_ ops: [LocalOp], now: Date)
}

/// Porridge's side on a `ModelContext`.
@MainActor
final class NoteTaskLocalSide: TaskLocalSide {
    let context: ModelContext
    private let isShared: (UUID) -> Bool

    init(context: ModelContext, isShared: ((UUID) -> Bool)? = nil) {
        self.context = context
        self.isShared = isShared ?? { BowlSharing.shared.isShared($0) }
    }

    static func bowl(of note: Note) -> String {
        note.projectIDs.first ?? TaskSyncBowl.inbox
    }

    static func entry(_ note: Note) -> LocalEntry? {
        let link = note.taskLink
        let legacy = [note.fromReminder, note.reminderLink].compactMap { $0 }.filter { !$0.isEmpty }
        guard note.todoStateRaw != nil || link != nil else { return nil }
        let state: LocalEntry.State
        if note.isDeleted {
            state = .trashed
        } else if note.isTodo {
            state = .todo(TaskFields(note: note))
        } else {
            state = .notTodo
        }
        return LocalEntry(noteID: note.id, state: state, bowl: bowl(of: note), createdAt: note.createdAt, link: link,
                          legacyTaskIDs: legacy, isExportable: note.canBeTodo)
    }

    func snapshot() -> (entries: [LocalEntry], bowls: [String: BowlState]) {
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let folders = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        var bowls: [String: BowlState] = [:]
        for folder in folders {
            bowls[Projects.key(folder)] = BowlState(isArchived: folder.isArchived, isShared: isShared(folder.id))
        }
        return (notes.compactMap(Self.entry), bowls)
    }

    func apply(_ ops: [LocalOp], now: Date) {
        guard !ops.isEmpty else { return }
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        var byID: [UUID: Note] = [:]
        for note in notes { byID[note.id] = note }
        for op in ops {
            switch op {
            case .update(let id, let fields, let changed, let roundDone):
                byID[id]?.applyTaskFields(fields, changed: changed, roundDone: roundDone, now: now)
            case .file(let id, let bowl):
                guard let note = byID[id] else { continue }
                let ids = bowl == TaskSyncBowl.inbox ? [] : Projects.assigned(bowl)
                guard note.projectIDs != ids else { continue }
                note.projectIDs = ids
                if !ids.isEmpty { note.filedAt = note.filedAt ?? now }
                note.suggestedProjectIDs = []
                note.updatedAt = now
            case .trash(let id):
                guard let note = byID[id], !note.isDeleted else { continue }
                note.deletedAt = now
                note.isPinned = false
                note.updatedAt = now
            case .create(let id, let fields, let bowl, let createdAt, let link):
                guard byID[id] == nil else { continue }
                let note = Self.makeTodo(id: id, fields: fields, bowl: bowl, createdAt: createdAt, link: link, now: now)
                context.insert(note)
                byID[id] = note
            case .setMark(let id, let mark, let expected):
                guard let note = byID[id], note.taskLink == expected || note.taskLink == mark else { continue }
                note.taskLink = mark
            }
        }
        try? context.save()
    }

    /// A to-do of a task that came in: an ordinary entry as the app makes a to-do (channel note, open), in the list's
    /// bowl, with no summary suggestions offered.
    static func makeTodo(id: UUID, fields: TaskFields, bowl: String, createdAt: Date?, link: TaskLinkMark, now: Date) -> Note {
        let note = Note()
        note.id = id
        // Goes back to the list as the task's title: English in every language, as `Note.fixedTitle`.
        note.title = fields.title.isEmpty ? "To-do" : fields.title
        note.titleIsCustom = true
        note.text = fields.notes
        note.source = .note
        note.todoState = .open
        note.createdAt = min(createdAt ?? now, now)
        note.updatedAt = now
        note.todoSuggestionsRaw = TodoSuggestions.encode([InboxSnooze.unofferedKey: "1"])
        if bowl != TaskSyncBowl.inbox {
            note.projectIDs = Projects.assigned(bowl)
            note.filedAt = now
        }
        note.applyTaskFields(fields, changed: [.due, .priority, .repeatRule], now: now)
        if fields.isDone {
            note.todoState = .done
            note.todoDoneAt = now
        }
        note.taskLink = link
        note.updatedAt = now
        return note
    }
}

// MARK: - A run

struct TaskSyncReport: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case done
        /// The account could not be used (access, password): nothing changed.
        case failed(TaskProviderError)
        /// The account has no lists while lists of it are synced: nothing changed.
        case noLists
    }

    var outcome: Outcome = .done
    var pauses: [ListPause] = []
    /// Synced lists the account does not have (any more): their to-dos stay as they are.
    var missingLists: [String] = []
    var waiting = 0
    var localChanges = 0
    var remoteChanges = 0
    /// Writes into the provider that failed (they come again next time).
    var failedWrites = 0
}

@MainActor
final class TaskSyncRun {
    let provider: TaskProvider
    let local: TaskLocalSide
    let links: TaskLinkStore
    let mapping: ListMapping
    var brake = SyncBrake()
    var matchesLegacy: Bool
    var calendar = Calendar.current
    var newID: () -> UUID = { UUID() }

    init(provider: TaskProvider, local: TaskLocalSide, links: TaskLinkStore, mapping: ListMapping) {
        self.provider = provider
        self.local = local
        self.links = links
        self.mapping = mapping
        matchesLegacy = provider.accountID == SyncAccount.appleID
    }

    /// One run. `confirmed`: lists whose paused deletions the user confirmed.
    func run(now: Date = Date(), confirmed: Set<String> = []) async -> TaskSyncReport {
        var report = TaskSyncReport()
        let account = provider.accountID
        let rows = mapping.syncedLists(account: account)
        guard !rows.isEmpty else { return report }
        var file = links.load()
        let snapshot = local.snapshot()

        // Which lists there are: none at all while lists are synced is no reason to change anything.
        let lists: [RemoteList]
        do {
            lists = try await provider.lists()
        } catch let error as TaskProviderError {
            report.outcome = .failed(error)
            return report
        } catch {
            report.outcome = .failed(.server(0))
            return report
        }
        guard !lists.isEmpty else {
            report.outcome = .noLists
            return report
        }
        let present = Set(lists.map(\.id))

        // Read the synced lists of active bowls (archived ones rest, and are not read).
        var readings: [String: ListReading] = [:]
        for row in rows {
            guard let target = row.target else { continue }
            if target != TaskSyncBowl.inbox, let bowl = snapshot.bowls[target], bowl.isArchived || bowl.isShared { continue }
            if target != TaskSyncBowl.inbox, snapshot.bowls[target] == nil { continue }
            guard present.contains(row.listID) else {
                report.missingLists.append(row.listID)
                readings[row.listID] = .unavailable
                continue
            }
            do {
                readings[row.listID] = .read(try await provider.changes(in: row.listID, since: file.cursors[row.listID] ?? .none))
            } catch TaskProviderError.unauthorized {
                report.outcome = .failed(.unauthorized)
                return report
            } catch {
                readings[row.listID] = .unavailable
            }
        }

        // Linked tasks missing from a whole reading: looked up on their own before they count as deleted.
        var lookups: [String: RemoteTask?] = [:]
        for id in TaskSyncPlanner.lookups(file: file, local: snapshot.entries, accountID: account, readings: readings) {
            do {
                lookups[id] = .some(try await provider.find(id))
            } catch TaskProviderError.unauthorized {
                report.outcome = .failed(.unauthorized)
                return report
            } catch {
                // Not known: unchanged.
            }
        }

        let input = TaskSyncPlanner.Input(
            accountID: account, capabilities: provider.capabilities, local: snapshot.entries, bowls: snapshot.bowls,
            mapping: mapping, readings: readings, lookups: lookups, file: file, today: Todos.dueKey(now, calendar: calendar),
            now: now, brake: brake, confirmed: confirmed, matchesLegacy: matchesLegacy, newID: newID
        )
        let plan = TaskSyncPlanner.plan(input)
        report.pauses = plan.pauses
        report.waiting = plan.waiting
        let before = file
        file = plan.file

        // Into the provider first; what failed keeps its old link, and its entry is left as it is this time.
        var failed = Set<UUID>()
        var failedLists = Set<String>()
        var localOps = plan.local
        for op in plan.remote {
            do {
                switch op {
                case .create(let noteID, let list, let fields):
                    let task = try await provider.create(TaskWrite(fields: fields, porridgeID: noteID), in: list)
                    let bowl = snapshot.entries.first { $0.noteID == noteID }?.bowl ?? TaskSyncBowl.inbox
                    file.links[noteID] = TaskLink(noteID: noteID, listID: list, taskID: task.id, etag: task.etag, base: fields,
                                                  remoteBase: task.fields.projected(provider.capabilities), baseBowl: bowl, syncedAt: now)
                    file.resend?.remove(noteID)
                    if file.resend?.isEmpty == true { file.resend = nil }
                    let mark = TaskLinkMark(accountID: account, listID: list, taskID: task.id)
                    let expected = snapshot.entries.first { $0.noteID == noteID }?.link
                    localOps.append(.setMark(noteID, mark, expected: expected))
                case .update(let noteID, let taskID, let list, let fields, let etag):
                    let task = try await provider.update(taskID, in: list, TaskWrite(fields: fields, porridgeID: noteID), ifMatch: etag)
                    echo(task, for: noteID, into: &file)
                    file.importing[taskID] = nil
                case .move(let noteID, let taskID, let from, let to, let fields):
                    let task = try await provider.move(taskID, from: from, to: to, TaskWrite(fields: fields, porridgeID: noteID))
                    echo(task, for: noteID, into: &file)
                    if task.id != taskID {
                        let expected = snapshot.entries.first { $0.noteID == noteID }?.link
                        localOps.append(.setMark(noteID, TaskLinkMark(accountID: account, listID: to, taskID: task.id), expected: expected))
                    }
                case .delete(_, let taskID, let list, let etag):
                    do {
                        try await provider.delete(taskID, in: list, ifMatch: etag)
                    } catch TaskProviderError.notFound {
                        // Gone already.
                    }
                }
                report.remoteChanges += 1
            } catch TaskProviderError.unauthorized {
                report.outcome = .failed(.unauthorized)
                return report
            } catch {
                report.failedWrites += 1
                failedLists.insert(op.list)
                if let noteID = op.noteID {
                    failed.insert(noteID)
                    file.links[noteID] = before.links[noteID]
                }
                if case .update(let noteID, let taskID, _, _, _) = op, before.importing[taskID] == nil {
                    // A task that came in whose mark could not be written: no entry this time.
                    file.importing[taskID] = nil
                    file.links[noteID] = nil
                }
            }
        }
        localOps.removeAll { failed.contains($0.noteID) }

        // Then into Porridge.
        local.apply(localOps, now: now)
        report.localChanges = localOps.count
        // A list with a failed write is read from where it was again next time.
        for (list, reading) in readings where !failedLists.contains(list) {
            if case .read(let changes) = reading { file.cursors[list] = changes.cursor }
        }
        links.save(file)
        return report
    }

    /// What the provider gave back is what the task is compared with next time.
    private func echo(_ task: RemoteTask, for noteID: UUID, into file: inout TaskLinkFile) {
        guard var link = file.links[noteID] else { return }
        link.taskID = task.id
        link.listID = task.listID
        link.etag = task.etag
        link.remoteBase = task.fields.projected(provider.capabilities)
        file.links[noteID] = link
    }
}
