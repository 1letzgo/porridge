import Foundation

/// The to-do lists of a CalDAV account (`VTODO` collections) as a provider of the to-do sync. A task's id is its
/// resource's path; a task Porridge makes is `<collection>/porridge-<UUID>.ics` with that UID, written only when there
/// is none yet (`If-None-Match: *`), so two devices make one. Changes are written over the version read
/// (`If-Match`); everything Porridge does not keep of a task stays as it was (`CalDAVTodo`). Changes are read with
/// the collection's sync token (RFC 6578), else its ctag, else whole.
@MainActor
final class CalDAVTaskProvider: TaskProvider {
    let accountID: String
    let capabilities: TaskCapabilities = [.dueTime, .priority, .recurrence, .clientChosenID, .entryMark]
    let client: CalDAVClient
    let home: URL
    var zone: TimeZone = .current
    var now: () -> Date = { Date() }

    private var collections: [String: CalDAVCollection] = [:]
    /// The resources read in this run, by path: written back over with what Porridge changes.
    private var read: [String: (etag: String?, calendar: ICalComponent)] = [:]

    init(accountID: String, client: CalDAVClient, home: URL) {
        self.accountID = accountID
        self.client = client
        self.home = home
    }

    private func attempt<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as CalDAVError {
            throw error.providerError
        }
    }

    // MARK: Lists

    /// The collections that hold to-dos.
    func lists() async throws -> [RemoteList] {
        let found = try await attempt { try await client.collections(home: home) }.filter(\.supportsTodos)
        collections = Dictionary(found.map { ($0.href, $0) }, uniquingKeysWith: { a, _ in a })
        return found.map {
            RemoteList(accountID: accountID, id: $0.href, title: $0.displayName, colorHex: $0.colorHex, isWritable: $0.isWritable)
        }
    }

    private func collection(_ list: String) async throws -> CalDAVCollection {
        if let known = collections[list] { return known }
        _ = try await lists()
        guard let found = collections[list] else { throw TaskProviderError.listGone }
        return found
    }

    // MARK: Reading

    func changes(in list: String, since cursor: SyncCursor) async throws -> TaskChanges {
        let collection = try await collection(list)
        if case .token(let token) = cursor {
            if token.hasPrefix("sync:") {
                do {
                    let delta = try await client.changes(in: collection.url, since: String(token.dropFirst(5)))
                    let resources = try await client.resources(delta.changed, in: collection.url)
                    let tasks = resources.compactMap { task($0, list: list) }
                    return TaskChanges(tasks: tasks, deletedIDs: Set(delta.deleted), cursor: delta.token.map { .token("sync:" + $0) } ?? .none,
                                       isComplete: false)
                } catch CalDAVClient.SyncTokenError.invalid {
                    // The server forgot the token: read the list whole (nothing counts as deleted for that).
                } catch let error as CalDAVError {
                    throw error.providerError
                }
            } else if token.hasPrefix("ctag:") {
                let state = try await attempt { try await client.state(of: collection.url) }
                if let ctag = state.ctag, "ctag:" + ctag == token {
                    return TaskChanges(tasks: [], cursor: cursor, isComplete: false)
                }
            }
        }
        return try await whole(collection, list: list)
    }

    private func whole(_ collection: CalDAVCollection, list: String) async throws -> TaskChanges {
        let state = try await attempt { try await client.state(of: collection.url) }
        let resources = try await attempt { try await client.todos(in: collection.url) }
        let tasks = resources.compactMap { task($0, list: list) }
        let cursor: SyncCursor = state.syncToken.map { .token("sync:" + $0) } ?? state.ctag.map { .token("ctag:" + $0) } ?? .none
        return TaskChanges(tasks: tasks, cursor: cursor, isComplete: true)
    }

    /// A resource as a task (nil for one without a `VTODO`); kept for writing back.
    private func task(_ resource: CalDAVResource, list: String) -> RemoteTask? {
        guard let calendar = ICalendar.parse(resource.data), let todo = CalDAVTodo.todo(in: calendar) else { return nil }
        read[resource.href] = (resource.etag, calendar)
        let created = todo.property("CREATED").flatMap { ICalendar.readDate($0, in: TimeZone(identifier: "UTC")!) }
        return RemoteTask(
            id: resource.href, listID: list, etag: resource.etag, fields: CalDAVTodo.fields(todo, zone: zone),
            porridgeID: CalDAVTodo.porridgeID(todo), createdAt: created.flatMap(Self.date)
        )
    }

    private static func date(_ due: TaskDue) -> Date? {
        guard let day = TodoRepeat.Day(due.day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var c = DateComponents(year: day.year, month: day.month, day: day.day)
        if case .dayTime(_, let h, let m) = due { c.hour = h; c.minute = m }
        return calendar.date(from: c)
    }

    private func url(_ href: String) -> URL? { CalDAVClient.resolve(href, against: home) }

    /// The collection a path lies in.
    private static func parent(_ href: String) -> String {
        var parts = href.split(separator: "/", omittingEmptySubsequences: false)
        if parts.last?.isEmpty == true { parts.removeLast() }
        parts.removeLast()
        return parts.joined(separator: "/") + "/"
    }

    func find(_ id: String) async throws -> RemoteTask? {
        guard let url = url(id) else { return nil }
        guard var resource = try await attempt({ try await client.get(url) }) else { return nil }
        resource.href = id
        return task(resource, list: Self.parent(id))
    }

    // MARK: Writing

    func create(_ write: TaskWrite, in list: String) async throws -> RemoteTask {
        let collection = try await collection(list)
        let name = CalDAVTodo.uidPrefix + write.porridgeID.uuidString + ".ics"
        let href = collection.href.hasSuffix("/") ? collection.href + name : collection.href + "/" + name
        guard let url = url(href) else { throw TaskProviderError.server(0) }
        let data = ICalendar.serialize(CalDAVTodo.newCalendar(write, now: now()))
        do {
            let etag = try await client.put(url, data, createOnly: true)
            return try await written(href, list: list, data: data, etag: etag, url: url)
        } catch CalDAVError.conflict {
            // Already made (another device was first): that one.
            guard var resource = try await attempt({ try await client.get(url) }) else { throw TaskProviderError.conflict }
            resource.href = href
            guard let task = task(resource, list: list) else { throw TaskProviderError.conflict }
            return task
        } catch let error as CalDAVError {
            throw error.providerError
        }
    }

    /// What was written, as the server keeps it: our text when it told the new version, else read back.
    private func written(_ href: String, list: String, data: String, etag: String?, url: URL) async throws -> RemoteTask {
        if let etag, let task = task(CalDAVResource(href: href, etag: etag, data: data), list: list) { return task }
        guard var resource = try await attempt({ try await client.get(url) }) else { throw TaskProviderError.notFound }
        resource.href = href
        guard let task = task(resource, list: list) else { throw TaskProviderError.notFound }
        return task
    }

    /// The resource as it is now: the one read in this run when it is that version, else read again.
    private func current(_ id: String, ifMatch: String?) async throws -> (etag: String?, calendar: ICalComponent, url: URL) {
        guard let url = url(id) else { throw TaskProviderError.notFound }
        if let known = read[id], ifMatch == nil || known.etag == ifMatch { return (known.etag, known.calendar, url) }
        guard let resource = try await attempt({ try await client.get(url) }), let calendar = ICalendar.parse(resource.data) else {
            throw TaskProviderError.notFound
        }
        if let ifMatch, let etag = resource.etag, etag != ifMatch { throw TaskProviderError.conflict }
        return (resource.etag, calendar, url)
    }

    func update(_ id: String, in list: String, _ write: TaskWrite, ifMatch etag: String?) async throws -> RemoteTask {
        let current = try await current(id, ifMatch: etag)
        let data = ICalendar.serialize(CalDAVTodo.updating(current.calendar, with: write, now: now()))
        let newTag = try await attempt { try await client.put(current.url, data, ifMatch: current.etag) }
        return try await written(id, list: Self.parent(id), data: data, etag: newTag, url: current.url)
    }

    func delete(_ id: String, in list: String, ifMatch etag: String?) async throws {
        guard let url = url(id) else { throw TaskProviderError.notFound }
        try await attempt { try await client.delete(url, ifMatch: etag) }
        read[id] = nil
    }

    /// Into another collection: written there under the same name, then deleted here.
    func move(_ id: String, from list: String, to target: String, _ write: TaskWrite) async throws -> RemoteTask {
        let current = try await current(id, ifMatch: nil)
        let collection = try await collection(target)
        let name = id.split(separator: "/").last.map(String.init) ?? (CalDAVTodo.uidPrefix + write.porridgeID.uuidString + ".ics")
        let href = collection.href.hasSuffix("/") ? collection.href + name : collection.href + "/" + name
        guard let url = url(href) else { throw TaskProviderError.server(0) }
        let data = ICalendar.serialize(CalDAVTodo.updating(current.calendar, with: write, now: now()))
        let etag = try await attempt { try await client.put(url, data, createOnly: true) }
        do {
            try await client.delete(current.url, ifMatch: nil)
        } catch CalDAVError.notFound {
            // Gone already.
        } catch let error as CalDAVError {
            throw error.providerError
        }
        read[id] = nil
        return try await written(href, list: target, data: data, etag: etag, url: url)
    }
}
