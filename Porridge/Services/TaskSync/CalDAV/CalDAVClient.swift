import Foundation

/// A calendar collection of a CalDAV account.
struct CalDAVCollection: Hashable, Sendable {
    /// The collection's path as the server names it ("/remote.php/dav/calendars/anna/tasks/"): the list's id.
    var href: String
    var url: URL
    var displayName: String
    var supportsTodos: Bool
    var supportsEvents: Bool
    var ctag: String?
    var syncToken: String?
    var colorHex: String?
    var isWritable: Bool
}

/// A calendar resource: its path, version and text.
struct CalDAVResource: Hashable, Sendable {
    var href: String
    var etag: String?
    var data: String
}

/// The WebDAV and CalDAV requests the sync needs (RFC 4918, 4791, 6578, 6764): discovery, the collections, their
/// changes, reading, writing and deleting resources. Redirects are followed here, HTTPS only, the method kept.
final class CalDAVClient: @unchecked Sendable {
    let transport: CalDAVTransport

    init(transport: CalDAVTransport) {
        self.transport = transport
    }

    // MARK: Requests

    func send(_ request: DAVRequest) async throws -> DAVResponse {
        var request = request
        for _ in 0..<5 {
            let response = try await transport.send(request)
            guard [301, 302, 303, 307, 308].contains(response.status), let location = response.header("location"),
                  let next = URL(string: location, relativeTo: request.url)?.absoluteURL else {
                return response
            }
            guard next.scheme?.lowercased() == "https" else { throw CalDAVError.insecure }
            request.url = next
        }
        throw CalDAVError.invalidResponse
    }

    /// Throws for an HTTP error status (401: unauthorized, 404, 412: conflict, 5xx).
    static func check(_ response: DAVResponse) throws {
        switch response.status {
        case 200..<300: return
        case 401: throw CalDAVError.unauthorized
        case 404, 410: throw CalDAVError.notFound
        case 412: throw CalDAVError.conflict
        default: throw CalDAVError.server(response.status)
        }
    }

    private func xml(_ method: String, _ url: URL, depth: String?, _ body: String) async throws -> DAVResponse {
        var headers = ["Content-Type": "application/xml; charset=utf-8"]
        if let depth { headers["Depth"] = depth }
        return try await send(DAVRequest(method: method, url: url, headers: headers, body: Data(body.utf8)))
    }

    private func multistatus(_ response: DAVResponse) throws -> (items: [DAV.Item], syncToken: String?) {
        try Self.check(response)
        guard let result = DAV.multistatus(response.body) else { throw CalDAVError.invalidResponse }
        return result
    }

    static func resolve(_ href: String, against base: URL) -> URL? {
        URL(string: href, relativeTo: base)?.absoluteURL
    }

    // MARK: Discovery

    /// The address typed in Settings as an HTTPS URL: "cloud.example.com" becomes "https://cloud.example.com/"; an
    /// "http://" address is refused.
    static func serverURL(_ input: String) throws -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CalDAVError.noCalDAV }
        if text.lowercased().hasPrefix("http://") { throw CalDAVError.insecure }
        if !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard var components = URLComponents(string: text), components.host?.isEmpty == false else { throw CalDAVError.noCalDAV }
        if components.path.isEmpty { components.path = "/" }
        guard let url = components.url else { throw CalDAVError.noCalDAV }
        return url
    }

    /// The account's calendar home (`calendar-home-set`) from what was typed: the address itself, its
    /// `/.well-known/caldav` (RFC 6764), then the principal. A wrong password, a bad certificate or no connection
    /// stop at once; only "nothing here" tries the next address.
    func discoverHome(_ input: String) async throws -> URL {
        let url = try Self.serverURL(input)
        let wellKnown = Self.resolve("/.well-known/caldav", against: url)
        let candidates = (url.path == "/" ? [wellKnown, url] : [url, wellKnown]).compactMap { $0 }
        for candidate in candidates {
            do {
                if let principal = try await principal(at: candidate), let home = try await home(of: principal) {
                    return home
                }
            } catch CalDAVError.notFound, CalDAVError.invalidResponse, CalDAVError.server(_), CalDAVError.noCalDAV {
                continue
            }
        }
        throw CalDAVError.noCalDAV
    }

    /// `current-user-principal` of an address.
    func principal(at url: URL) async throws -> URL? {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>
        """
        let response = try await xml("PROPFIND", url, depth: "0", body)
        let items = try multistatus(response).items
        guard let href = items.lazy.compactMap({ $0.prop("current-user-principal")?.child("href")?.trimmedText }).first else { return nil }
        return Self.resolve(href, against: url)
    }

    /// `calendar-home-set` of a principal.
    func home(of principal: URL) async throws -> URL? {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><c:calendar-home-set/></d:prop></d:propfind>
        """
        let response = try await xml("PROPFIND", principal, depth: "0", body)
        let items = try multistatus(response).items
        guard let href = items.lazy.compactMap({ $0.prop("calendar-home-set", DAV.caldav)?.child("href")?.trimmedText }).first else { return nil }
        return Self.resolve(href, against: principal)
    }

    static let collectionProps = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:a="http://apple.com/ns/ical/">
      <d:prop><d:resourcetype/><d:displayname/><c:supported-calendar-component-set/><cs:getctag/><d:sync-token/><a:calendar-color/><d:current-user-privilege-set/></d:prop>
    </d:propfind>
    """

    /// The calendar collections of a home: name, kinds of components, versions, color, whether Porridge may write.
    func collections(home: URL) async throws -> [CalDAVCollection] {
        let response = try await xml("PROPFIND", home, depth: "1", Self.collectionProps)
        return try multistatus(response).items.compactMap { Self.collection($0, base: home) }
    }

    /// One collection's versions (`getctag`, `sync-token`).
    func state(of url: URL) async throws -> (ctag: String?, syncToken: String?) {
        let response = try await xml("PROPFIND", url, depth: "0", Self.collectionProps)
        let item = try multistatus(response).items.first
        let ctag = item?.prop("getctag", DAV.calendarServer)?.trimmedText
        let token = item?.prop("sync-token")?.trimmedText
        return (ctag.flatMap { $0.isEmpty ? nil : $0 }, token.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func collection(_ item: DAV.Item, base: URL) -> CalDAVCollection? {
        guard let type = item.prop("resourcetype"), type.child("calendar", DAV.caldav) != nil,
              let url = resolve(item.href, against: base) else { return nil }
        let comps = item.prop("supported-calendar-component-set", DAV.caldav)?.all("comp", DAV.caldav)
            .compactMap { $0.attributes["name"]?.uppercased() }
        let supportsTodos = comps.map { $0.contains("VTODO") } ?? true
        let supportsEvents = comps.map { $0.contains("VEVENT") } ?? true
        var isWritable = true
        if let privileges = item.prop("current-user-privilege-set") {
            let names = Set(privileges.descendants("privilege").flatMap { $0.children.map(\.name) })
            isWritable = !names.isDisjoint(with: ["write", "write-content", "all", "bind"])
        }
        let color = item.prop("calendar-color", DAV.apple)?.trimmedText
        let name = item.prop("displayname")?.trimmedText ?? ""
        let fallback = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        return CalDAVCollection(
            href: item.href, url: url, displayName: name.isEmpty ? fallback : name,
            supportsTodos: supportsTodos, supportsEvents: supportsEvents,
            ctag: item.prop("getctag", DAV.calendarServer)?.trimmedText,
            syncToken: item.prop("sync-token")?.trimmedText,
            colorHex: color.flatMap { $0.hasPrefix("#") && $0.count >= 7 ? String($0.prefix(7)).uppercased() : nil },
            isWritable: isWritable
        )
    }

    // MARK: Reading tasks

    /// Every `VTODO` resource of a collection (`calendar-query`), with its version and text.
    func todos(in collection: URL) async throws -> [CalDAVResource] {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:calendar-data/></d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VTODO"/></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        let response = try await xml("REPORT", collection, depth: "1", body)
        return try multistatus(response).items.compactMap(Self.resource)
    }

    /// What changed since a sync token (RFC 6578): changed members and deleted ones, and the new token. Throws
    /// `invalidToken` when the server no longer knows the token.
    func changes(in collection: URL, since token: String) async throws -> (changed: [String], deleted: [String], token: String?) {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:sync-collection xmlns:d="DAV:"><d:sync-token>\(DAV.escape(token))</d:sync-token><d:sync-level>1</d:sync-level><d:prop><d:getetag/></d:prop></d:sync-collection>
        """
        let response = try await xml("REPORT", collection, depth: nil, body)
        if response.status == 401 { throw CalDAVError.unauthorized }
        if (400..<500).contains(response.status) { throw SyncTokenError.invalid }
        let result = try multistatus(response)
        var changed: [String] = []
        var deleted: [String] = []
        for item in result.items {
            // The collection itself may be listed: not a member.
            if item.href.hasSuffix("/") { continue }
            if let status = item.status, status == 404 || status == 410 { deleted.append(item.href) } else { changed.append(item.href) }
        }
        return (changed, deleted, result.syncToken)
    }

    enum SyncTokenError: Error { case invalid }

    /// The `VEVENT` resources of a collection overlapping a window (`calendar-query` with `time-range`), repeating
    /// ones rolled out by the server where it can (`expand`; one that cannot sends the series, rolled out here).
    func events(in collection: URL, from start: Date, to end: Date, expand: Bool = true) async throws -> [CalDAVResource] {
        let range = "start=\"\(ICalendar.utcStamp(start))\" end=\"\(ICalendar.utcStamp(end))\""
        let data = expand ? "<c:calendar-data><c:expand \(range)/></c:calendar-data>" : "<c:calendar-data/>"
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/>\(data)</d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"><c:time-range \(range)/></c:comp-filter></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        let response = try await xml("REPORT", collection, depth: "1", body)
        if expand, (400..<500).contains(response.status), response.status != 401 {
            // A server that refuses `expand`: the series, rolled out here.
            return try await events(in: collection, from: start, to: end, expand: false)
        }
        return try multistatus(response).items.compactMap(Self.resource)
    }

    /// Resources by their paths (`calendar-multiget`).
    func resources(_ hrefs: [String], in collection: URL) async throws -> [CalDAVResource] {
        guard !hrefs.isEmpty else { return [] }
        let list = hrefs.map { "<d:href>\(DAV.escape($0))</d:href>" }.joined()
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-multiget xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><d:getetag/><c:calendar-data/></d:prop>\(list)</c:calendar-multiget>
        """
        let response = try await xml("REPORT", collection, depth: "1", body)
        return try multistatus(response).items.compactMap(Self.resource)
    }

    static func resource(_ item: DAV.Item) -> CalDAVResource? {
        guard let data = item.prop("calendar-data", DAV.caldav)?.text, !data.isEmpty else { return nil }
        return CalDAVResource(href: item.href, etag: item.prop("getetag")?.trimmedText, data: data)
    }

    /// One resource; nil when it is not there.
    func get(_ url: URL) async throws -> CalDAVResource? {
        let response = try await send(DAVRequest(method: "GET", url: url))
        if response.status == 404 || response.status == 410 { return nil }
        try Self.check(response)
        return CalDAVResource(href: url.path, etag: response.header("etag"), data: String(decoding: response.body, as: UTF8.self))
    }

    // MARK: Writing

    /// Writes a resource. `ifMatch`: only over that version; `createOnly`: only when there is none yet
    /// (`If-None-Match: *`). Returns the new version when the server tells it.
    func put(_ url: URL, _ data: String, ifMatch: String? = nil, createOnly: Bool = false) async throws -> String? {
        var headers = ["Content-Type": "text/calendar; charset=utf-8"]
        if let ifMatch { headers["If-Match"] = ifMatch }
        if createOnly { headers["If-None-Match"] = "*" }
        let response = try await send(DAVRequest(method: "PUT", url: url, headers: headers, body: Data(data.utf8)))
        try Self.check(response)
        return response.header("etag")
    }

    func delete(_ url: URL, ifMatch: String? = nil) async throws {
        var headers: [String: String] = [:]
        if let ifMatch { headers["If-Match"] = ifMatch }
        let response = try await send(DAVRequest(method: "DELETE", url: url, headers: headers))
        try Self.check(response)
    }
}
