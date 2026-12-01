#if DEBUG
import Foundation

/// A CalDAV server in memory behind `CalDAVTransport`, for tests and test runs (`-taskSyncFakeCalDAV YES`): host
/// `caldav.test`, `/.well-known/caldav` redirecting to the principal, a calendar home with collections, PROPFIND,
/// REPORT (calendar-query, calendar-multiget, sync-collection with tokens it can forget), GET, PUT and DELETE with
/// `If-Match` and `If-None-Match`, Basic authentication. Never on the network.
final class MemoryCalDAVServer: CalDAVTransport, @unchecked Sendable {
    struct Collection {
        var name: String
        var components: [String]
        var color: String?
        var items: [String: (data: String, etag: String)] = [:]
        /// (token, name, deleted)
        var log: [(Int, String, Bool)] = []
        var writable = true
    }

    let host: String
    var username = "test"
    var password = "test"
    var supportsSyncToken = true
    /// Tokens up to this one are forgotten (sync-collection answers 403 for them).
    var forgottenUpTo = 0
    /// Requests by method and path (tests).
    private(set) var requests: [String] = []
    /// Answers with this status for requests whose path contains the key (tests: errors).
    var failing: [String: Int] = [:]

    private let lock = NSLock()
    private var collections: [String: Collection] = [:]
    private var token = 1
    private var etagCounter = 0

    static let principal = "/dav/principals/test/"
    static let home = "/dav/calendars/test/"

    init(host: String = "caldav.test") {
        self.host = host
    }

    // MARK: Setting it up (tests)

    func addCollection(_ id: String, name: String, components: [String] = ["VTODO"], color: String? = nil, writable: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        collections[id] = Collection(name: name, components: components, color: color, writable: writable)
    }

    /// Puts a resource as another app would.
    func put(_ collection: String, _ name: String, _ data: String) {
        lock.lock(); defer { lock.unlock() }
        store(collection, name, data)
    }

    func remove(_ collection: String, _ name: String) {
        lock.lock(); defer { lock.unlock() }
        guard collections[collection]?.items[name] != nil else { return }
        collections[collection]?.items[name] = nil
        token += 1
        collections[collection]?.log.append((token, name, true))
    }

    func data(_ collection: String, _ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return collections[collection]?.items[name]?.data
    }

    func names(_ collection: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return (collections[collection]?.items.keys).map { Array($0).sorted() } ?? []
    }

    func forgetTokens() {
        lock.lock(); defer { lock.unlock() }
        forgottenUpTo = token
    }

    /// A connection as an account makes it: its user name and password go with every request.
    func session(username: String, password: String) -> CalDAVTransport {
        MemoryCalDAVSession(server: self, authorization: "Basic " + Data("\(username):\(password)".utf8).base64EncodedString())
    }

    func resetRequests() {
        lock.lock(); defer { lock.unlock() }
        requests = []
    }

    /// Writes (PUT, DELETE) since the last `resetRequests`.
    var writes: [String] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.hasPrefix("PUT") || $0.hasPrefix("DELETE") }
    }

    private func store(_ collection: String, _ name: String, _ data: String) {
        etagCounter += 1
        collections[collection]?.items[name] = (data, "\"e\(etagCounter)\"")
        token += 1
        collections[collection]?.log.append((token, name, false))
    }

    // MARK: Transport

    func send(_ request: DAVRequest) async throws -> DAVResponse {
        lock.lock(); defer { lock.unlock() }
        guard request.url.host == host else { throw CalDAVError.offline }
        guard request.url.scheme == "https" else { throw CalDAVError.insecure }
        let path = request.url.path(percentEncoded: true)
        requests.append("\(request.method) \(path)")
        if let status = failing.first(where: { path.contains($0.key) })?.value { return DAVResponse(status: status) }
        let expected = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        guard request.headers["Authorization"] == expected else { return DAVResponse(status: 401) }
        if path == "/.well-known/caldav" || path == "/.well-known/caldav/" {
            return DAVResponse(status: 301, headers: ["location": Self.principal])
        }
        let body = request.body.map { String(decoding: $0, as: UTF8.self) } ?? ""
        switch request.method {
        case "PROPFIND": return propfind(path, depth: request.headers["Depth"] ?? "0", body: body)
        case "REPORT": return report(path, body: body)
        case "GET": return get(path)
        case "PUT": return put(path, request)
        case "DELETE": return delete(path, request)
        default: return DAVResponse(status: 405)
        }
    }

    private func split(_ path: String) -> (collection: String, name: String)? {
        guard path.hasPrefix(Self.home) else { return nil }
        let rest = path.dropFirst(Self.home.count).split(separator: "/").map(String.init)
        guard rest.count == 2 else { return nil }
        return (rest[0], rest[1])
    }

    private func collectionID(_ path: String) -> String? {
        guard path.hasPrefix(Self.home) else { return nil }
        let rest = path.dropFirst(Self.home.count).split(separator: "/").map(String.init)
        return rest.count == 1 ? rest[0] : nil
    }

    private func multistatus(_ responses: [String], token: String? = nil) -> DAVResponse {
        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<d:multistatus xmlns:d=\"DAV:\" xmlns:cal=\"urn:ietf:params:xml:ns:caldav\" xmlns:cs=\"http://calendarserver.org/ns/\" xmlns:x1=\"http://apple.com/ns/ical/\">"
        xml += responses.joined()
        if let token { xml += "<d:sync-token>\(token)</d:sync-token>" }
        xml += "</d:multistatus>"
        return DAVResponse(status: 207, headers: ["content-type": "application/xml"], body: Data(xml.utf8))
    }

    private func ok(_ href: String, _ props: String) -> String {
        "<d:response><d:href>\(href)</d:href><d:propstat><d:prop>\(props)</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
    }

    private func collectionProps(_ id: String, _ c: Collection) -> String {
        let comps = c.components.map { "<cal:comp name=\"\($0)\"/>" }.joined()
        var props = "<d:resourcetype><d:collection/><cal:calendar/></d:resourcetype><d:displayname>\(DAV.escape(c.name))</d:displayname>"
        props += "<cal:supported-calendar-component-set>\(comps)</cal:supported-calendar-component-set>"
        props += "<cs:getctag>ctag-\(c.log.last?.0 ?? 0)</cs:getctag>"
        if supportsSyncToken { props += "<d:sync-token>https://caldav.test/sync/\(token)</d:sync-token>" }
        if let color = c.color { props += "<x1:calendar-color>\(color)FF</x1:calendar-color>" }
        let privileges = c.writable ? "<d:privilege><d:read/></d:privilege><d:privilege><d:write/></d:privilege>" : "<d:privilege><d:read/></d:privilege>"
        props += "<d:current-user-privilege-set>\(privileges)</d:current-user-privilege-set>"
        return props
    }

    private func propfind(_ path: String, depth: String, body: String) -> DAVResponse {
        if path == "/" || path == Self.principal {
            var props = "<d:current-user-principal><d:href>\(Self.principal)</d:href></d:current-user-principal>"
            if path == Self.principal { props += "<cal:calendar-home-set><d:href>\(Self.home)</d:href></cal:calendar-home-set>" }
            return multistatus([ok(path, props)])
        }
        if path == Self.home {
            var responses = [ok(Self.home, "<d:resourcetype><d:collection/></d:resourcetype>")]
            if depth == "1" {
                for (id, c) in collections.sorted(by: { $0.key < $1.key }) { responses.append(ok(Self.home + id + "/", collectionProps(id, c))) }
            }
            return multistatus(responses)
        }
        if let id = collectionID(path), let c = collections[id] {
            return multistatus([ok(path, collectionProps(id, c))])
        }
        return DAVResponse(status: 404)
    }

    private func resourceXML(_ href: String, _ item: (data: String, etag: String)) -> String {
        ok(href, "<d:getetag>\(item.etag)</d:getetag><cal:calendar-data>\(DAV.escape(item.data))</cal:calendar-data>")
    }

    private func report(_ path: String, body: String) -> DAVResponse {
        guard let id = collectionID(path), let c = collections[id] else { return DAVResponse(status: 404) }
        if body.contains("sync-collection") {
            guard supportsSyncToken else { return DAVResponse(status: 403) }
            let given = body.components(separatedBy: "<d:sync-token>").dropFirst().first?.components(separatedBy: "</d:sync-token>").first ?? ""
            guard let number = Int(given.split(separator: "/").last ?? ""), number > forgottenUpTo else { return DAVResponse(status: 403) }
            var latest: [String: Bool] = [:]
            for (t, name, deleted) in c.log where t > number { latest[name] = deleted }
            let responses = latest.sorted { $0.key < $1.key }.map { name, deleted -> String in
                let href = path + name
                if deleted { return "<d:response><d:href>\(href)</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>" }
                return ok(href, "<d:getetag>\(c.items[name]?.etag ?? "")</d:getetag>")
            }
            return multistatus(responses, token: "https://caldav.test/sync/\(token)")
        }
        if body.contains("calendar-multiget") {
            let hrefs = body.components(separatedBy: "<d:href>").dropFirst().compactMap { $0.components(separatedBy: "</d:href>").first }
            let responses = hrefs.compactMap { href -> String? in
                guard let name = href.split(separator: "/").last.map(String.init), let item = c.items[name] else { return nil }
                return resourceXML(href, item)
            }
            return multistatus(responses)
        }
        // calendar-query: the VTODOs, or the VEVENTs (whole: this server does not expand, the client rolls series out).
        let kind = body.contains("name=\"VEVENT\"") ? "BEGIN:VEVENT" : "BEGIN:VTODO"
        let responses = c.items.sorted { $0.key < $1.key }.filter { $0.value.data.contains(kind) }.map { resourceXML(path + $0.key, $0.value) }
        return multistatus(responses)
    }

    private func get(_ path: String) -> DAVResponse {
        guard let (id, name) = split(path), let item = collections[id]?.items[name] else { return DAVResponse(status: 404) }
        return DAVResponse(status: 200, headers: ["etag": item.etag, "content-type": "text/calendar"], body: Data(item.data.utf8))
    }

    private func put(_ path: String, _ request: DAVRequest) -> DAVResponse {
        guard let (id, name) = split(path), let c = collections[id] else { return DAVResponse(status: 409) }
        guard c.writable else { return DAVResponse(status: 403) }
        let existing = c.items[name]
        if request.headers["If-None-Match"] == "*", existing != nil { return DAVResponse(status: 412) }
        if let match = request.headers["If-Match"], existing?.etag != match { return DAVResponse(status: 412) }
        store(id, name, String(decoding: request.body ?? Data(), as: UTF8.self))
        return DAVResponse(status: existing == nil ? 201 : 204, headers: ["etag": collections[id]?.items[name]?.etag ?? ""])
    }

    private func delete(_ path: String, _ request: DAVRequest) -> DAVResponse {
        guard let (id, name) = split(path), let existing = collections[id]?.items[name] else { return DAVResponse(status: 404) }
        if let match = request.headers["If-Match"], existing.etag != match { return DAVResponse(status: 412) }
        collections[id]?.items[name] = nil
        token += 1
        collections[id]?.log.append((token, name, true))
        return DAVResponse(status: 204)
    }
}
/// Secrets in memory, for tests and test runs: never the keychain.
final class MemorySecretStore: SecretStore {
    private var values: [String: String] = [:]
    func secret(_ account: String) -> String? { values[account] }
    func setSecret(_ value: String?, for account: String) { values[account] = value.flatMap { $0.isEmpty ? nil : $0 } }
}

/// A connection to the server in memory with an account's credentials.
final class MemoryCalDAVSession: CalDAVTransport, @unchecked Sendable {
    let server: MemoryCalDAVServer
    let authorization: String

    init(server: MemoryCalDAVServer, authorization: String) {
        self.server = server
        self.authorization = authorization
    }

    func send(_ request: DAVRequest) async throws -> DAVResponse {
        var request = request
        request.headers["Authorization"] = authorization
        return try await server.send(request)
    }
}
#endif
