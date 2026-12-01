import Foundation

// The heart of the to-do sync: what one run changes on which side. Pure: it reads what Porridge has and what the
// provider has, and returns the changes (`TaskSyncPlan`); `TaskSyncRun` carries them out. The rules (DESIGN.md,
// "To-do sync"):
// - each linked to-do is compared field by field with what both sides last agreed on; where only one side changed,
//   that side's value goes over; where both changed, Porridge wins, ticks of subtasks made in the list join;
// - deleted on one side, deleted on the other (Porridge: into Recently Deleted); many at once in a list stop the
//   list's deletions until they are confirmed (`SyncBrake`); an error of the account is never a deletion;
// - a to-do moved to another bowl moves to that bowl's list, into a bowl without a list its task is deleted; a task
//   moved to another list moves its to-do into that list's bowl, into a list that is not synced it is let go;
// - only open to-dos come and go the first time; done ones stay in their bowl; entries that are no to-do, saved links
//   and files, meetings and entries of shared bowls never become tasks; the lists of archived bowls rest;
// - Porridge keeps the rhythm of repeating to-dos: a rule is taken from a task only when it comes in, never written.

/// The fields compared one by one.
enum TaskField: String, CaseIterable, Codable, Hashable, Sendable {
    case title, notes, isDone, due, priority, repeatRule
}

/// An entry as the sync sees it.
struct LocalEntry: Hashable, Sendable {
    enum State: Hashable, Sendable {
        case todo(TaskFields)
        /// In Recently Deleted.
        case trashed
        /// Turned back into a note (or never a to-do).
        case notTodo
    }

    var noteID: UUID
    var state: State
    /// `TaskSyncBowl.inbox` or the bowl's key.
    var bowl: String
    var createdAt: Date
    /// The task the entry names (`@task`).
    var link: TaskLinkMark?
    /// Reminders an older version linked or imported it from (`@reminder`, `@fromReminder`).
    var legacyTaskIDs: [String] = []
    /// It may be a task at all: not a saved link or file, not a meeting.
    var isExportable = true

    var fields: TaskFields? {
        if case .todo(let fields) = state { return fields }
        return nil
    }
}

/// A bowl as the sync sees it. The Inbox is always there and active.
struct BowlState: Hashable, Sendable {
    var isArchived = false
    /// Shared with others (owner or participant): such bowls are not synced.
    var isShared = false
}

/// How one list could be read.
enum ListReading: Hashable, Sendable {
    case read(TaskChanges)
    /// Not read (the list is gone, the server did not answer): its tasks count as unchanged, nothing is deleted.
    case unavailable
}

/// The brake on deletions: this many in one list at once (at least `minimum`, and `absolute` or more, or more than
/// `fraction` of its linked to-dos) stop that list's deletions until the user confirms them.
struct SyncBrake: Hashable, Sendable {
    var minimum = 2
    var absolute = 5
    var fraction = 0.2

    func holds(_ count: Int, linked: Int) -> Bool {
        guard count >= minimum else { return false }
        return count >= absolute || Double(count) > fraction * Double(max(linked, 1))
    }
}

/// A list whose deletions wait.
struct ListPause: Hashable, Sendable {
    var listID: String
    /// To-dos that would go into Recently Deleted.
    var toTrash: Int
    /// Tasks that would be deleted.
    var toDelete: Int
    /// What would be deleted, for Review: the to-dos first, then the tasks, each by title.
    var items: [PausedItem] = []

    /// Without the items (what tests and the status compare).
    var counts: ListPause { ListPause(listID: listID, toTrash: toTrash, toDelete: toDelete) }
}

/// One deletion waiting in a paused list.
struct PausedItem: Hashable, Sendable {
    enum Side: Hashable, Sendable {
        /// The to-do would go into Recently Deleted (its task was deleted in the list).
        case todo
        /// The task would be deleted (its to-do was deleted in Porridge, or moved out).
        case task
    }

    var side: Side
    var title: String
    var noteID: UUID?
}

enum LocalOp: Hashable, Sendable {
    /// Writes these fields of the to-do; `roundDone`: a repeating one moves on to its next round.
    case update(UUID, TaskFields, changed: Set<TaskField>, roundDone: Bool)
    /// Into a bowl or the Inbox.
    case file(UUID, bowl: String)
    case trash(UUID)
    /// A new to-do (an open task that came in).
    case create(UUID, TaskFields, bowl: String, createdAt: Date?, link: TaskLinkMark)
    /// Sets `@task` (nil: takes it away), only while the entry has `expected`.
    case setMark(UUID, TaskLinkMark?, expected: TaskLinkMark?)

    var noteID: UUID {
        switch self {
        case .update(let id, _, _, _), .file(let id, _), .trash(let id), .create(let id, _, _, _, _), .setMark(let id, _, _): id
        }
    }
}

enum RemoteOp: Hashable, Sendable {
    case create(noteID: UUID, list: String, TaskFields)
    case update(noteID: UUID, taskID: String, list: String, TaskFields, etag: String?)
    case move(noteID: UUID, taskID: String, from: String, to: String, TaskFields)
    /// `noteID` nil: a second task of one to-do.
    case delete(noteID: UUID?, taskID: String, list: String, etag: String?)

    var noteID: UUID? {
        switch self {
        case .create(let id, _, _), .update(let id, _, _, _, _), .move(let id, _, _, _, _): id
        case .delete(let id, _, _, _): id
        }
    }

    /// The list it writes into (a move: the one it leaves).
    var list: String {
        switch self {
        case .create(_, let list, _), .update(_, _, let list, _, _), .move(_, _, let list, _, _), .delete(_, _, let list, _): list
        }
    }
}

struct TaskSyncPlan: Hashable, Sendable {
    var local: [LocalOp] = []
    var remote: [RemoteOp] = []
    /// The links after the run as planned (`TaskSyncRun` puts in what the provider gave back).
    var file = TaskLinkFile()
    var pauses: [ListPause] = []
    /// Tasks that name an entry not here yet (made on another device, still on its way through iCloud).
    var waiting = 0

    var isEmpty: Bool { local.isEmpty && remote.isEmpty }
}

enum TaskSyncPlanner {
    struct Input {
        var accountID: String
        var capabilities: TaskCapabilities
        var local: [LocalEntry]
        var bowls: [String: BowlState]
        var mapping: ListMapping
        /// The synced lists of the account as read now (lists of archived bowls are not read).
        var readings: [String: ListReading]
        /// Linked tasks missing from a complete reading, as looked up on their own (`TaskSyncPlanner.lookups`): found
        /// in another list, or nil: gone. A task missing and not looked up counts as unchanged.
        var lookups: [String: RemoteTask?] = [:]
        var file: TaskLinkFile
        /// "yyyy-MM-dd" in the device's calendar.
        var today: String
        var now: Date
        var brake = SyncBrake()
        /// Lists whose deletions the user confirmed after a pause.
        var confirmed: Set<String> = []
        /// Match `@fromReminder` / `@reminder` (Apple's account).
        var matchesLegacy = false
        /// Ids of new entries (tests pass their own).
        var newID: () -> UUID = { UUID() }
    }

    // MARK: Fields

    struct Merge: Hashable {
        var fields: TaskFields
        /// Fields that change in Porridge.
        var toLocal: Set<TaskField>
        var toRemote: Bool
        /// A repeating to-do was ticked in the list: its next round.
        var roundDone: Bool
    }

    private static func value(_ f: TaskField, _ x: TaskFields) -> AnyHashable? {
        switch f {
        case .title: x.title
        case .notes: x.notes
        case .isDone: x.isDone
        case .due: x.due
        case .priority: x.priority
        case .repeatRule: x.repeatRule
        }
    }

    private static func set(_ f: TaskField, from source: TaskFields, into target: inout TaskFields) {
        switch f {
        case .title: target.title = source.title
        case .notes: target.notes = source.notes
        case .isDone: target.isDone = source.isDone
        case .due: target.due = source.due
        case .priority: target.priority = source.priority
        case .repeatRule: target.repeatRule = source.repeatRule
        }
    }

    /// The fields a provider with these capabilities compares (the repeat rule never: Porridge keeps the rhythm).
    static func comparedFields(_ capabilities: TaskCapabilities) -> [TaskField] {
        var fields: [TaskField] = [.title, .notes, .isDone, .due]
        if capabilities.contains(.priority) { fields.append(.priority) }
        return fields
    }

    /// Three-way, field by field: `local` against `base`, `remote` against `remoteBase` (both nil: a first link, where
    /// equal fields only link, Porridge wins the others, and done wins over open).
    static func merge(local: TaskFields, remote: TaskFields, base: TaskFields?, remoteBase: TaskFields?,
                      capabilities: TaskCapabilities, today: String) -> Merge {
        let caps = capabilities
        let mine = local.projected(caps), theirs = remote.projected(caps)
        var merged = local
        var toLocal = Set<TaskField>()
        var toRemote = false
        for field in comparedFields(caps) {
            let l = value(field, mine), r = value(field, theirs)
            guard let base, let remoteBase else {
                guard l != r else { continue }
                if field == .isDone, remote.isDone {
                    merged.isDone = true
                    toLocal.insert(.isDone)
                } else {
                    toRemote = true
                }
                continue
            }
            let localChanged = l != value(field, base.projected(caps))
            let remoteChanged = r != value(field, remoteBase.projected(caps))
            switch (localChanged, remoteChanged) {
            case (false, false):
                continue
            case (true, false):
                toRemote = true
            case (false, true):
                takeRemote(field, remote: remote, into: &merged, caps: caps)
                toLocal.insert(field)
            case (true, true):
                if l == r { continue }
                // Porridge wins; ticks of subtasks made in the list join.
                toRemote = true
                if field == .notes {
                    let joined = TaskNotes.canonical(Todos.mergeTicks(base: base.notes, winner: local.notes, loser: remote.notes))
                    if joined != local.notes {
                        merged.notes = joined
                        toLocal.insert(.notes)
                    }
                }
            }
        }
        // A repeating to-do ticked in the list moves on (it is never done in Porridge).
        var roundDone = false
        if toLocal.contains(.isDone), merged.isDone, !local.isDone, let next = local.rolledOver(today: today) {
            merged = next
            toLocal = [.isDone, .due, .notes]
            toRemote = true
            roundDone = true
        }
        // A rule the task still has while the to-do has its own goes (Porridge keeps the rhythm, `remotePayload`).
        if caps.contains(.recurrence), local.repeatRule != nil, remote.repeatRule != nil { toRemote = true }
        return Merge(fields: merged, toLocal: toLocal, toRemote: toRemote, roundDone: roundDone)
    }

    /// The value of the task taken into the to-do; where the provider keeps less (no time), what the to-do has stays.
    private static func takeRemote(_ field: TaskField, remote: TaskFields, into merged: inout TaskFields, caps: TaskCapabilities) {
        if field == .due, !caps.contains(.dueTime), case .dayTime(_, let h, let m)? = merged.due, let day = remote.due?.day {
            merged.due = .dayTime(day: day, hour: h, minute: m)
            return
        }
        set(field, from: remote, into: &merged)
    }

    /// What is written into a task: the to-do's fields, without a repeat rule where the to-do has its own (Porridge
    /// keeps the rhythm and never writes rules) and otherwise with the rule the task has, untouched.
    static func remotePayload(_ fields: TaskFields, current: TaskFields?) -> TaskFields {
        var payload = fields
        payload.repeatRule = fields.repeatRule != nil ? nil : current?.repeatRule
        return payload
    }

    // MARK: Lookups

    /// Linked tasks missing from a complete reading: `TaskSyncRun` looks each up on its own before the plan, so that
    /// a task moved to a list that is not read is not taken for deleted.
    static func lookups(file: TaskLinkFile, local: [LocalEntry], accountID: String, readings: [String: ListReading]) -> [String] {
        var seen = Set<String>()
        var complete = Set<String>()
        for (list, reading) in readings {
            guard case .read(let changes) = reading else { continue }
            for task in changes.tasks { seen.formUnion(task.allIDs) }
            seen.formUnion(changes.deletedIDs)
            if changes.isComplete { complete.insert(list) }
        }
        var ids = Set<String>()
        for link in file.links.values where complete.contains(link.listID) && !seen.contains(link.taskID) {
            ids.insert(link.taskID)
        }
        for entry in local {
            if let mark = entry.link, mark.accountID == accountID, complete.contains(mark.listID), !seen.contains(mark.taskID) {
                ids.insert(mark.taskID)
            }
        }
        return ids.sorted()
    }

    // MARK: The plan

    private enum RemoteState {
        case present(RemoteTask)
        case gone
        /// Not read, not known to be gone: unchanged.
        case unknown
    }

    private struct Pair {
        var noteID: UUID
        var taskID: String
        var listID: String
        var link: TaskLink?
    }

    static func plan(_ input: Input) -> TaskSyncPlan {
        var plan = TaskSyncPlan()
        var file = input.file
        let account = input.accountID
        let caps = input.capabilities

        // Lists: synced into a bowl that is there (the Inbox, a bowl not shared); archived bowls rest.
        func bowlIsActive(_ bowl: String) -> Bool {
            if bowl == TaskSyncBowl.inbox { return true }
            guard let state = input.bowls[bowl] else { return false }
            return !state.isArchived && !state.isShared
        }
        func bowlIsResting(_ bowl: String) -> Bool { input.bowls[bowl]?.isArchived == true && input.bowls[bowl]?.isShared != true }
        var listBowl: [String: String] = [:]
        var restingLists = Set<String>()
        for row in input.mapping.syncedLists(account: account) {
            guard let target = row.target else { continue }
            if bowlIsActive(target) { listBowl[row.listID] = target } else if bowlIsResting(target) { restingLists.insert(row.listID) }
        }
        var readLists = Set<String>()
        var completeLists = Set<String>()
        var remoteByID: [String: RemoteTask] = [:]
        var aliasToID: [String: String] = [:]
        var deletedIDs = Set<String>()
        for (list, reading) in input.readings where listBowl[list] != nil {
            guard case .read(let changes) = reading else { continue }
            readLists.insert(list)
            if changes.isComplete { completeLists.insert(list) }
            deletedIDs.formUnion(changes.deletedIDs)
            for task in changes.tasks {
                remoteByID[task.id] = task
                for id in task.allIDs { aliasToID[id] = task.id }
            }
        }
        func remoteState(_ taskID: String, list: String) -> RemoteState {
            if let task = remoteByID[aliasToID[taskID] ?? taskID] { return .present(task) }
            if deletedIDs.contains(taskID) { return .gone }
            if let looked = input.lookups[taskID] {
                if let task = looked { return .present(task) }
                return .gone
            }
            return .unknown
        }

        // Entries.
        var entries: [UUID: LocalEntry] = [:]
        for entry in input.local { entries[entry.noteID] = entry }
        func isActiveTodo(_ entry: LocalEntry) -> Bool {
            entry.fields != nil && entry.isExportable && bowlIsActive(entry.bowl)
        }

        // 1. Two entries naming one task (two devices brought it in at once): the older stays, the other goes into
        //    Recently Deleted without its mark.
        var byMark: [String: [LocalEntry]] = [:]
        for entry in input.local where entry.fields != nil {
            if let mark = entry.link, mark.accountID == account, !mark.isReleased { byMark[mark.taskID, default: []].append(entry) }
        }
        var droppedEntries = Set<UUID>()
        for (_, named) in byMark where named.count > 1 {
            let sorted = named.sorted { ($0.createdAt, $0.noteID.uuidString) < ($1.createdAt, $1.noteID.uuidString) }
            for extra in sorted.dropFirst() where bowlIsActive(extra.bowl) || extra.bowl == TaskSyncBowl.inbox {
                plan.local.append(.setMark(extra.noteID, nil, expected: extra.link))
                plan.local.append(.trash(extra.noteID))
                file.links[extra.noteID] = nil
                droppedEntries.insert(extra.noteID)
            }
        }

        // 2. Pairs of an entry and a task: links of this device, `@task` marks, the entry's mark on a task, older
        //    links of the Reminders sync and import.
        var pairs: [Pair] = []
        var pairedNotes = Set<UUID>()
        var pairedTasks = Set<String>()
        func addPair(_ noteID: UUID, _ taskID: String, _ list: String, _ link: TaskLink?) {
            let id = aliasToID[taskID] ?? taskID
            guard !pairedNotes.contains(noteID), !pairedTasks.contains(id) else { return }
            pairs.append(Pair(noteID: noteID, taskID: id, listID: list, link: link))
            pairedNotes.insert(noteID)
            pairedTasks.insert(id)
        }
        for link in file.links.values.sorted(by: { $0.noteID.uuidString < $1.noteID.uuidString }) where !droppedEntries.contains(link.noteID) {
            addPair(link.noteID, link.taskID, link.listID, link)
        }
        for entry in input.local.sorted(by: { $0.noteID.uuidString < $1.noteID.uuidString }) where !droppedEntries.contains(entry.noteID) {
            if let mark = entry.link, mark.accountID == account, !mark.isReleased { addPair(entry.noteID, mark.taskID, mark.listID, nil) }
        }
        // Tasks carrying an entry's mark.
        let tasksByAge = remoteByID.values.sorted { ($0.createdAt ?? .distantPast, $0.id) < ($1.createdAt ?? .distantPast, $1.id) }
        for task in tasksByAge {
            guard let owner = task.porridgeID else { continue }
            if pairedTasks.contains(task.id) { continue }
            if pairedNotes.contains(owner) {
                // The to-do's own task is gone and this one carries its mark: it was moved (a CalDAV task moved to
                // another calendar is a new resource there). The to-do follows it instead of going.
                if let index = pairs.firstIndex(where: { $0.noteID == owner }) {
                    let pair = pairs[index]
                    if case .gone = remoteState(pair.taskID, list: pair.link?.listID ?? pair.listID) {
                        pairedTasks.remove(pair.taskID)
                        pairs[index].taskID = task.id
                        pairs[index].listID = task.listID
                        pairedTasks.insert(task.id)
                        continue
                    }
                }
                // A second task of one to-do (two devices made it): it goes.
                plan.remote.append(.delete(noteID: nil, taskID: task.id, list: task.listID, etag: task.etag))
                pairedTasks.insert(task.id)
                continue
            }
            if entries[owner] != nil, !droppedEntries.contains(owner) {
                addPair(owner, task.id, task.listID, nil)
            } else if file.importing[task.id] == owner, !task.fields.isDone {
                // Its entry was to be made when a run broke off: made now.
                importTask(task, as: owner, bowl: listBowl[task.listID], account: account, into: &plan, file: &file, caps: caps, now: input.now)
                pairedTasks.insert(task.id)
            } else {
                plan.waiting += 1
                pairedTasks.insert(task.id)
            }
        }
        if input.matchesLegacy {
            for entry in input.local where !pairedNotes.contains(entry.noteID) && entry.fields != nil {
                for legacy in entry.legacyTaskIDs {
                    guard let id = aliasToID[legacy], let task = remoteByID[id], !pairedTasks.contains(id), task.porridgeID == nil else { continue }
                    addPair(entry.noteID, id, task.listID, nil)
                    break
                }
            }
        }

        // 3. The same to-do on both sides, not linked yet: an open to-do and an open task of the same title and due
        //    day in a list of its bowl.
        var unlinkedTasks: [String: [RemoteTask]] = [:]
        for task in tasksByAge where !pairedTasks.contains(task.id) && task.porridgeID == nil && !task.fields.isDone {
            unlinkedTasks[matchKey(task.fields, bowl: listBowl[task.listID] ?? ""), default: []].append(task)
        }
        let unlinkedEntries = input.local
            .filter { !pairedNotes.contains($0.noteID) && !droppedEntries.contains($0.noteID) && isActiveTodo($0)
                && ($0.fields?.isDone == false || input.file.resend?.contains($0.noteID) == true) }
            // Let go while it stays in the bowl it was let go in.
            .filter { entry in !(entry.link.map { $0.isReleased && $0.accountID == account && $0.taskID == entry.bowl } ?? false) }
            .sorted { ($0.createdAt, $0.noteID.uuidString) < ($1.createdAt, $1.noteID.uuidString) }
        for entry in unlinkedEntries {
            guard let fields = entry.fields else { continue }
            let key = matchKey(fields, bowl: entry.bowl)
            guard var candidates = unlinkedTasks[key], !candidates.isEmpty else { continue }
            let task = candidates.removeFirst()
            unlinkedTasks[key] = candidates
            addPair(entry.noteID, task.id, task.listID, nil)
        }

        // 4. Each pair.
        var deletions: [String: (trash: [LocalOp], delete: [RemoteOp], linked: Int)] = [:]
        var linkedPerList: [String: Int] = [:]
        for pair in pairs { linkedPerList[pair.link?.listID ?? pair.listID, default: 0] += 1 }
        for pair in pairs {
            let entry = entries[pair.noteID]
            let homeList = pair.link?.listID ?? pair.listID
            // Lists that rest or are not read: nothing happens to their to-dos now.
            if restingLists.contains(homeList) { continue }
            if let bowl = entry?.bowl, bowl != TaskSyncBowl.inbox, input.bowls[bowl]?.isArchived == true { continue }
            let state = remoteState(pair.taskID, list: homeList)
            if case .unknown = state, !readLists.contains(homeList) {
                if listBowl[homeList] == nil, pair.link != nil {
                    // The list is no longer synced: let go of the link (the to-do stays as it is, the task too).
                    releaseLink(pair, entry: entry, plan: &plan, file: &file, account: account)
                }
                continue
            }
            switch (entry, state) {
            case (_, .gone):
                file.links[pair.noteID] = nil
                if let entry, entry.fields != nil {
                    var bucket = deletions[homeList] ?? ([], [], linkedPerList[homeList] ?? 0)
                    bucket.trash.append(.trash(entry.noteID))
                    deletions[homeList] = bucket
                    plan.local.append(.setMark(entry.noteID, nil, expected: entry.link))
                }
            case (nil, .present(let task)), (.some(_), .present(let task)) where entry?.fields == nil:
                // The entry is gone, in Recently Deleted or no to-do any more: its task goes.
                file.links[pair.noteID] = nil
                var bucket = deletions[task.listID] ?? ([], [], linkedPerList[task.listID] ?? 0)
                bucket.delete.append(.delete(noteID: pair.noteID, taskID: task.id, list: task.listID, etag: task.etag))
                deletions[task.listID] = bucket
            case (nil, .unknown), (.some(_), .unknown) where entry?.fields == nil:
                guard let link = pair.link else { continue }
                file.links[pair.noteID] = nil
                var bucket = deletions[link.listID] ?? ([], [], linkedPerList[link.listID] ?? 0)
                bucket.delete.append(.delete(noteID: pair.noteID, taskID: link.taskID, list: link.listID, etag: link.etag))
                deletions[link.listID] = bucket
            case (.some(let entry), _):
                guard let fields = entry.fields else { continue }
                let task: RemoteTask
                switch state {
                case .present(let t): task = t
                default:
                    // Unchanged in a list read in parts: the task is as the link remembers it.
                    guard let link = pair.link else { continue }
                    task = RemoteTask(id: link.taskID, listID: link.listID, etag: link.etag, fields: link.remoteBase, porridgeID: entry.noteID)
                }
                let outcome = linked(entry: entry, fields: fields, task: task, link: pair.link, listBowl: listBowl,
                                     mapping: input.mapping, account: account, caps: caps, today: input.today, now: input.now,
                                     bowlIsActive: bowlIsActive)
                plan.local += outcome.local
                if let op = outcome.delete {
                    var bucket = deletions[task.listID] ?? ([], [], linkedPerList[task.listID] ?? 0)
                    bucket.delete.append(op)
                    deletions[task.listID] = bucket
                }
                plan.remote += outcome.remote
                file.links[entry.noteID] = outcome.link
            }
        }

        // The brake: many deletions in one list at once wait for the user's word; their links stay as they were.
        for (list, bucket) in deletions.sorted(by: { $0.key < $1.key }) {
            let count = bucket.trash.count + bucket.delete.count
            if input.brake.holds(count, linked: bucket.linked), !input.confirmed.contains(list) {
                var items: [PausedItem] = []
                for op in bucket.trash {
                    let title = entries[op.noteID]?.fields?.title ?? input.file.links[op.noteID]?.base.title ?? ""
                    items.append(PausedItem(side: .todo, title: title, noteID: op.noteID))
                }
                for op in bucket.delete {
                    guard case .delete(let noteID, let taskID, _, _) = op else { continue }
                    let title = remoteByID[taskID]?.fields.title ?? noteID.flatMap { input.file.links[$0]?.remoteBase.title }
                        ?? noteID.flatMap { entries[$0]?.fields?.title } ?? ""
                    items.append(PausedItem(side: .task, title: title, noteID: noteID))
                }
                plan.pauses.append(ListPause(listID: list, toTrash: bucket.trash.count, toDelete: bucket.delete.count, items: items))
                let held = Set(bucket.trash.map(\.noteID) + bucket.delete.compactMap(\.noteID))
                plan.local.removeAll { held.contains($0.noteID) }
                for id in held { file.links[id] = input.file.links[id] }
            } else {
                plan.local += bucket.trash
                plan.remote += bucket.delete
            }
        }

        // 5. Open to-dos not linked, in a bowl whose new to-dos go into a list of this account: new tasks.
        for entry in unlinkedEntries where !pairedNotes.contains(entry.noteID) {
            guard let fields = entry.fields, let row = input.mapping.primaryList(forBowl: entry.bowl),
                  row.accountID == account, readLists.contains(row.listID) else { continue }
            plan.remote.append(.create(noteID: entry.noteID, list: row.listID, remotePayload(fields, current: nil)))
        }

        // 6. Open tasks not linked: new to-dos in their list's bowl.
        for task in tasksByAge where !pairedTasks.contains(task.id) && task.porridgeID == nil && !task.fields.isDone {
            guard let bowl = listBowl[task.listID] else { continue }
            importTask(task, as: input.newID(), bowl: bowl, account: account, into: &plan, file: &file, caps: caps, now: input.now)
        }

        plan.file = file
        return plan
    }

    /// The key two unlinked sides are matched by: the bowl, the title without case and the due day.
    private static func matchKey(_ fields: TaskFields, bowl: String) -> String {
        bowl + "|" + fields.title.lowercased() + "|" + (fields.due?.day ?? "")
    }

    private static func releaseLink(_ pair: Pair, entry: LocalEntry?, plan: inout TaskSyncPlan, file: inout TaskLinkFile, account: String) {
        file.links[pair.noteID] = nil
        if let entry, let mark = entry.link, mark.accountID == account {
            plan.local.append(.setMark(entry.noteID, nil, expected: mark))
        }
    }

    /// A task that came in: a to-do in the list's bowl, with the task's simple repeat rule, and the entry's mark
    /// written into the task first (`TaskSyncRun` makes the entry only once that is saved).
    private static func importTask(_ task: RemoteTask, as noteID: UUID, bowl: String?, account: String, into plan: inout TaskSyncPlan,
                                   file: inout TaskLinkFile, caps: TaskCapabilities, now: Date) {
        guard let bowl else { return }
        var fields = task.fields
        if fields.repeatRule?.todoRepeat == nil || fields.due == nil { fields.repeatRule = nil }
        let mark = TaskLinkMark(accountID: account, listID: task.listID, taskID: task.id)
        plan.local.append(.create(noteID, fields, bowl: bowl, createdAt: task.createdAt, link: mark))
        plan.remote.append(.update(noteID: noteID, taskID: task.id, list: task.listID, remotePayload(fields, current: task.fields), etag: task.etag))
        file.importing[task.id] = noteID
        file.links[noteID] = TaskLink(noteID: noteID, listID: task.listID, taskID: task.id, etag: task.etag,
                                      base: fields, remoteBase: task.fields.projected(caps), baseBowl: bowl, syncedAt: now)
    }

    private struct Outcome {
        var local: [LocalOp] = []
        var remote: [RemoteOp] = []
        var delete: RemoteOp?
        var link: TaskLink?
    }

    /// One linked to-do and its task, both there.
    private static func linked(entry: LocalEntry, fields: TaskFields, task: RemoteTask, link: TaskLink?, listBowl: [String: String],
                               mapping: ListMapping, account: String, caps: TaskCapabilities, today: String, now: Date,
                               bowlIsActive: (String) -> Bool) -> Outcome {
        var outcome = Outcome()
        // Where it belongs.
        let baseBowl = link?.baseBowl ?? entry.bowl
        let movedHere = entry.bowl != baseBowl
        let taskBowl = listBowl[task.listID]
        var targetList = task.listID
        var bowl = entry.bowl
        if movedHere || !bowlIsActive(entry.bowl) {
            // Moved in Porridge: to its bowl's list; into a bowl without one (or a shared one) its task goes.
            if taskBowl == entry.bowl, bowlIsActive(entry.bowl) {
                // Already in a list of that bowl.
            } else if bowlIsActive(entry.bowl), let row = mapping.primaryList(forBowl: entry.bowl), row.accountID == account {
                targetList = row.listID
            } else {
                outcome.delete = .delete(noteID: entry.noteID, taskID: task.id, list: task.listID, etag: task.etag)
                outcome.local.append(.setMark(entry.noteID, nil, expected: entry.link))
                outcome.link = nil
                return outcome
            }
        } else if let taskBowl {
            // Moved in the list app (or the list now goes elsewhere): the to-do follows.
            if taskBowl != entry.bowl {
                bowl = taskBowl
                outcome.local.append(.file(entry.noteID, bowl: taskBowl))
            }
        } else {
            // Into a list that is not synced: let go, and not sent again while it stays in this bowl.
            outcome.local.append(.setMark(entry.noteID, .released(account: account, bowl: entry.bowl), expected: entry.link))
            outcome.link = nil
            return outcome
        }

        let merge = merge(local: fields, remote: task.fields, base: link?.base, remoteBase: link?.remoteBase, capabilities: caps, today: today)
        if !merge.toLocal.isEmpty {
            outcome.local.append(.update(entry.noteID, merge.fields, changed: merge.toLocal, roundDone: merge.roundDone))
        }
        let finalMark = TaskLinkMark(accountID: account, listID: targetList, taskID: task.id)
        if entry.link != finalMark {
            outcome.local.append(.setMark(entry.noteID, finalMark, expected: entry.link))
        }
        let payload = remotePayload(merge.fields, current: task.fields)
        let needsMark = caps.contains(.entryMark) && task.porridgeID != entry.noteID
        if targetList != task.listID {
            outcome.remote.append(.move(noteID: entry.noteID, taskID: task.id, from: task.listID, to: targetList, payload))
        } else if merge.toRemote || needsMark {
            outcome.remote.append(.update(noteID: entry.noteID, taskID: task.id, list: task.listID, payload, etag: task.etag))
        }
        outcome.link = TaskLink(noteID: entry.noteID, listID: targetList, taskID: task.id, etag: task.etag, base: merge.fields,
                                remoteBase: task.fields.projected(caps), baseBowl: bowl, syncedAt: now)
        return outcome
    }
}
