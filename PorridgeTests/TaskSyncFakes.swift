import Foundation
@testable import Porridge

/// A provider of task lists in memory, standing in for Reminders or a CalDAV server: lists, tasks with versions, the
/// entry's mark, every call logged. `alter` changes what it keeps of a write (a provider that stores a little
/// differently); `failing` makes calls fail.
@MainActor
final class FakeTaskProvider: TaskProvider {
    let accountID: String
    var capabilities: TaskCapabilities
    var listIDs: [String]
    private(set) var tasks: [String: RemoteTask] = [:]
    private(set) var calls: [String] = []
    /// Calls by name ("changes", "create", "update", …) that throw this error.
    var failing: [String: TaskProviderError] = [:]
    var alter: (TaskFields) -> TaskFields = { $0 }
    private var counter = 0
    private var version = 0

    init(account: String = "fake", lists: [String] = ["L-inbox", "L-work"],
         capabilities: TaskCapabilities = [.dueTime, .priority, .recurrence, .entryMark]) {
        accountID = account
        listIDs = lists
        self.capabilities = capabilities
    }

    /// Writes made since the last `resetCalls` (reads not counted).
    var writes: [String] { calls.filter { !$0.hasPrefix("lists") && !$0.hasPrefix("changes") && !$0.hasPrefix("find") } }

    func resetCalls() { calls = [] }

    // MARK: The list app's side (as the user would change it there)

    @discardableResult
    func add(_ fields: TaskFields, in list: String, id: String? = nil, porridgeID: UUID? = nil, created: Date? = nil) -> RemoteTask {
        counter += 1
        let task = RemoteTask(id: id ?? "T\(counter)", listID: list, etag: nextTag(), fields: fields, porridgeID: porridgeID,
                              createdAt: created ?? Date(timeIntervalSince1970: 1_700_000_000 + Double(counter)))
        tasks[task.id] = task
        return task
    }

    func edit(_ id: String, _ change: (inout RemoteTask) -> Void) {
        guard var task = tasks[id] else { return }
        change(&task)
        task.fields = TaskFields(title: task.fields.title, notes: task.fields.notes, isDone: task.fields.isDone,
                                 due: task.fields.due, priority: task.fields.priority, repeatRule: task.fields.repeatRule)
        task.etag = nextTag()
        tasks[id] = task
    }

    func remove(_ id: String) { tasks[id] = nil }

    func task(titled title: String) -> RemoteTask? { tasks.values.first { $0.fields.title == title } }

    private func nextTag() -> String {
        version += 1
        return "v\(version)"
    }

    private func check(_ name: String) throws {
        calls.append(name)
        if let error = failing[name] { throw error }
    }

    // MARK: TaskProvider

    func lists() async throws -> [RemoteList] {
        try check("lists")
        return listIDs.map { RemoteList(accountID: accountID, id: $0, title: $0) }
    }

    func changes(in list: String, since cursor: SyncCursor) async throws -> TaskChanges {
        try check("changes \(list)")
        if let error = failing["changes"] { throw error }
        guard listIDs.contains(list) else { throw TaskProviderError.listGone }
        let inList = tasks.values.filter { $0.listID == list }.sorted { $0.id < $1.id }
        return TaskChanges(tasks: inList, cursor: .token("c\(version)"), isComplete: true)
    }

    func find(_ id: String) async throws -> RemoteTask? {
        try check("find \(id)")
        return tasks[id]
    }

    func create(_ write: TaskWrite, in list: String) async throws -> RemoteTask {
        try check("create")
        if let error = failing["create \(write.fields.title)"] { throw error }
        return add(alter(write.fields), in: list, porridgeID: write.porridgeID)
    }

    func update(_ id: String, in list: String, _ write: TaskWrite, ifMatch etag: String?) async throws -> RemoteTask {
        try check("update \(id)")
        guard var task = tasks[id] else { throw TaskProviderError.notFound }
        if let etag, task.etag != etag { throw TaskProviderError.conflict }
        task.fields = alter(write.fields)
        task.porridgeID = write.porridgeID
        task.etag = nextTag()
        tasks[id] = task
        return task
    }

    func delete(_ id: String, in list: String, ifMatch etag: String?) async throws {
        try check("delete \(id)")
        guard tasks[id] != nil else { throw TaskProviderError.notFound }
        tasks[id] = nil
    }

    func move(_ id: String, from list: String, to target: String, _ write: TaskWrite) async throws -> RemoteTask {
        try check("move \(id)")
        guard var task = tasks[id] else { throw TaskProviderError.notFound }
        task.listID = target
        task.fields = alter(write.fields)
        task.porridgeID = write.porridgeID
        task.etag = nextTag()
        tasks[id] = task
        return task
    }
}
