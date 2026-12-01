import SwiftData
import XCTest
@testable import Porridge

/// A transport that answers from fixtures written after RFC 4791/6578 in the style of Nextcloud (sabre/dav),
/// Fastmail and iCloud; no network. Answers by method and path; logs the requests.
final class FixtureTransport: CalDAVTransport, @unchecked Sendable {
    var answers: [String: DAVResponse] = [:]
    private(set) var requests: [DAVRequest] = []

    func send(_ request: DAVRequest) async throws -> DAVResponse {
        requests.append(request)
        let key = request.method + " " + request.url.absoluteString
        if let answer = answers[key] { return answer }
        return DAVResponse(status: 404)
    }

    static func xml(_ text: String, status: Int = 207) -> DAVResponse {
        DAVResponse(status: status, headers: ["content-type": "application/xml"], body: Data(text.utf8))
    }
}

/// The WebDAV/CalDAV client against fixtures: discovery, the collections of three kinds of servers, sync-collection.
final class CalDAVClientTests: XCTestCase {
    static let nextcloudHome = """
    <?xml version="1.0"?>
    <d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns" xmlns:cal="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:oc="http://owncloud.org/ns" xmlns:nc="http://nextcloud.org/ns" xmlns:x1="http://apple.com/ns/ical/">
     <d:response><d:href>/remote.php/dav/calendars/anna/</d:href>
      <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
      <d:propstat><d:prop><d:displayname/><cs:getctag/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
     </d:response>
     <d:response><d:href>/remote.php/dav/calendars/anna/personal/</d:href>
      <d:propstat><d:prop>
        <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
        <d:displayname>Personal</d:displayname>
        <cal:supported-calendar-component-set><cal:comp name="VEVENT"/><cal:comp name="VTODO"/></cal:supported-calendar-component-set>
        <cs:getctag>http://sabre.io/ns/sync/42</cs:getctag>
        <d:sync-token>http://sabre.io/ns/sync/42</d:sync-token>
        <x1:calendar-color>#0082C9</x1:calendar-color>
        <d:current-user-privilege-set><d:privilege><d:read/></d:privilege><d:privilege><d:write/></d:privilege><d:privilege><d:all/></d:privilege></d:current-user-privilege-set>
      </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
     </d:response>
     <d:response><d:href>/remote.php/dav/calendars/anna/shared-read_shared_by_bob/</d:href>
      <d:propstat><d:prop>
        <d:resourcetype><d:collection/><cal:calendar/><cs:shared/></d:resourcetype>
        <d:displayname>Bob's Errands</d:displayname>
        <cal:supported-calendar-component-set><cal:comp name="VTODO"/></cal:supported-calendar-component-set>
        <d:current-user-privilege-set><d:privilege><d:read/></d:privilege></d:current-user-privilege-set>
      </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
     </d:response>
     <d:response><d:href>/remote.php/dav/calendars/anna/inbox/</d:href>
      <d:propstat><d:prop><d:resourcetype><d:collection/><cal:schedule-inbox/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
     </d:response>
     <d:response><d:href>/remote.php/dav/calendars/anna/trashbin/</d:href>
      <d:propstat><d:prop><d:resourcetype><d:collection/><nc:trash-bin/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
     </d:response>
    </d:multistatus>
    """

    static let fastmailHome = """
    <?xml version="1.0" encoding="UTF-8"?>
    <D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:A="http://apple.com/ns/ical/" xmlns:CS="http://calendarserver.org/ns/">
      <D:response>
        <D:href>/dav/calendars/user/anna%40fastmail.com/Default/</D:href>
        <D:propstat>
          <D:prop>
            <D:resourcetype><D:collection/><C:calendar/></D:resourcetype>
            <D:displayname>Calendar</D:displayname>
            <C:supported-calendar-component-set><C:comp name="VEVENT"/></C:supported-calendar-component-set>
            <A:calendar-color>#3a429cff</A:calendar-color>
            <D:sync-token>http://example.com/ns/sync/1-5</D:sync-token>
          </D:prop>
          <D:status>HTTP/1.1 200 OK</D:status>
        </D:propstat>
      </D:response>
      <D:response>
        <D:href>/dav/calendars/user/anna%40fastmail.com/a8f3c2/</D:href>
        <D:propstat>
          <D:prop>
            <D:resourcetype><D:collection/><C:calendar/></D:resourcetype>
            <D:displayname>Errands &amp; Shopping</D:displayname>
            <C:supported-calendar-component-set><C:comp name="VTODO"/></C:supported-calendar-component-set>
            <CS:getctag>ctag-77</CS:getctag>
          </D:prop>
          <D:status>HTTP/1.1 200 OK</D:status>
        </D:propstat>
      </D:response>
    </D:multistatus>
    """

    static let icloudPrincipal = """
    <?xml version="1.0" encoding="UTF-8"?>
    <multistatus xmlns="DAV:"><response><href>/123456789/principal/</href><propstat><prop><calendar-home-set xmlns="urn:ietf:params:xml:ns:caldav"><href xmlns="DAV:">https://p42-caldav.icloud.com:443/123456789/calendars/</href></calendar-home-set></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>
    """

    func testNextcloudCollections() throws {
        let base = URL(string: "https://cloud.example.com/remote.php/dav/calendars/anna/")!
        let items = try XCTUnwrap(DAV.multistatus(Data(Self.nextcloudHome.utf8))).items
        let collections = items.compactMap { CalDAVClient.collection($0, base: base) }
        XCTAssertEqual(collections.map(\.displayName), ["Personal", "Bob's Errands"], "the home, the inbox and the trash are no calendars")
        let personal = collections[0]
        XCTAssertTrue(personal.supportsTodos && personal.supportsEvents)
        XCTAssertEqual(personal.syncToken, "http://sabre.io/ns/sync/42")
        XCTAssertEqual(personal.colorHex, "#0082C9")
        XCTAssertTrue(personal.isWritable)
        XCTAssertEqual(personal.url.absoluteString, "https://cloud.example.com/remote.php/dav/calendars/anna/personal/")
        XCTAssertFalse(collections[1].isWritable, "shared to read only")
        XCTAssertFalse(collections[1].supportsEvents)
    }

    func testFastmailCollections() throws {
        let base = URL(string: "https://caldav.fastmail.com/dav/calendars/user/anna%40fastmail.com/")!
        let items = try XCTUnwrap(DAV.multistatus(Data(Self.fastmailHome.utf8))).items
        let collections = items.compactMap { CalDAVClient.collection($0, base: base) }
        XCTAssertEqual(collections.map(\.displayName), ["Calendar", "Errands & Shopping"])
        XCTAssertFalse(collections[0].supportsTodos, "events only")
        XCTAssertEqual(collections[0].colorHex, "#3A429C", "the alpha goes")
        XCTAssertEqual(collections[1].ctag, "ctag-77")
        XCTAssertNil(collections[1].syncToken)
        XCTAssertTrue(collections[1].isWritable, "no privileges told: writable")
        XCTAssertEqual(collections[1].href, "/dav/calendars/user/anna%40fastmail.com/a8f3c2/")
    }

    func testDiscoveryFollowsWellKnownToTheHome() async throws {
        let transport = FixtureTransport()
        transport.answers["PROPFIND https://cloud.example.com/.well-known/caldav"] = DAVResponse(status: 301, headers: ["location": "/remote.php/dav/"])
        transport.answers["PROPFIND https://cloud.example.com/remote.php/dav/"] = FixtureTransport.xml("""
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/</d:href><d:propstat><d:prop><d:current-user-principal><d:href>/remote.php/dav/principals/users/anna/</d:href></d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>
        """)
        transport.answers["PROPFIND https://cloud.example.com/remote.php/dav/principals/users/anna/"] = FixtureTransport.xml("""
        <d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/remote.php/dav/principals/users/anna/</d:href><d:propstat><d:prop><cal:calendar-home-set><d:href>/remote.php/dav/calendars/anna/</d:href></cal:calendar-home-set></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>
        """)
        let client = CalDAVClient(transport: transport)
        let home = try await client.discoverHome("cloud.example.com")
        XCTAssertEqual(home.absoluteString, "https://cloud.example.com/remote.php/dav/calendars/anna/")
        XCTAssertEqual(transport.requests.first?.headers["Depth"], "0")
        XCTAssertTrue(transport.requests.allSatisfy { $0.method == "PROPFIND" }, "a redirect keeps the method")
    }

    func testICloudHomeOnAnotherHost() async throws {
        let transport = FixtureTransport()
        transport.answers["PROPFIND https://caldav.icloud.com/"] = FixtureTransport.xml("""
        <multistatus xmlns="DAV:"><response><href>/</href><propstat><prop><current-user-principal><href>/123456789/principal/</href></current-user-principal></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>
        """)
        transport.answers["PROPFIND https://caldav.icloud.com/123456789/principal/"] = FixtureTransport.xml(Self.icloudPrincipal)
        let home = try await CalDAVClient(transport: transport).discoverHome("https://caldav.icloud.com")
        XCTAssertEqual(home.absoluteString, "https://p42-caldav.icloud.com:443/123456789/calendars/")
    }

    func testDiscoveryErrors() async {
        let client = CalDAVClient(transport: FixtureTransport())
        do {
            _ = try await client.discoverHome("http://cloud.example.com")
            XCTFail("http is refused")
        } catch {
            XCTAssertEqual(error as? CalDAVError, .insecure)
        }
        do {
            _ = try await client.discoverHome("cloud.example.com")
            XCTFail("nothing found")
        } catch {
            XCTAssertEqual(error as? CalDAVError, .noCalDAV)
        }
        let locked = FixtureTransport()
        locked.answers["PROPFIND https://cloud.example.com/.well-known/caldav"] = DAVResponse(status: 401)
        do {
            _ = try await CalDAVClient(transport: locked).discoverHome("cloud.example.com")
            XCTFail("a wrong password stops at once")
        } catch {
            XCTAssertEqual(error as? CalDAVError, .unauthorized)
            XCTAssertEqual(locked.requests.count, 1)
        }
        let redirectToHTTP = FixtureTransport()
        redirectToHTTP.answers["PROPFIND https://cloud.example.com/.well-known/caldav"] = DAVResponse(status: 301, headers: ["location": "http://cloud.example.com/dav/"])
        do {
            _ = try await CalDAVClient(transport: redirectToHTTP).discoverHome("cloud.example.com")
            XCTFail("never to http")
        } catch {
            XCTAssertEqual(error as? CalDAVError, .insecure)
        }
    }

    func testErrorsOfTheNetworkAreNeverDeletions() {
        XCTAssertEqual(URLSessionCalDAVTransport.map(URLError(.serverCertificateUntrusted)), .certificate)
        XCTAssertEqual(URLSessionCalDAVTransport.map(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(CalDAVError.unauthorized.providerError, .unauthorized)
        XCTAssertEqual(CalDAVError.certificate.providerError, .offline)
        XCTAssertNotEqual(CalDAVError.offline.providerError, .notFound)
    }

    func testSyncCollectionAnswer() async throws {
        let transport = FixtureTransport()
        let url = URL(string: "https://cloud.example.com/remote.php/dav/calendars/anna/personal/")!
        transport.answers["REPORT " + url.absoluteString] = FixtureTransport.xml("""
        <d:multistatus xmlns:d="DAV:">
         <d:response><d:href>/remote.php/dav/calendars/anna/personal/new.ics</d:href><d:propstat><d:prop><d:getetag>"e2"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
         <d:response><d:href>/remote.php/dav/calendars/anna/personal/gone.ics</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>
         <d:sync-token>http://sabre.io/ns/sync/43</d:sync-token>
        </d:multistatus>
        """)
        let delta = try await CalDAVClient(transport: transport).changes(in: url, since: "http://sabre.io/ns/sync/42")
        XCTAssertEqual(delta.changed, ["/remote.php/dav/calendars/anna/personal/new.ics"])
        XCTAssertEqual(delta.deleted, ["/remote.php/dav/calendars/anna/personal/gone.ics"])
        XCTAssertEqual(delta.token, "http://sabre.io/ns/sync/43")
        let body = String(decoding: transport.requests.first?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("<d:sync-token>http://sabre.io/ns/sync/42</d:sync-token>"))
    }
}

/// The CalDAV provider and the whole sync against a CalDAV server in memory (`MemoryCalDAVServer`).
@MainActor
final class CalDAVSyncTests: XCTestCase {
    private var server: MemoryCalDAVServer!
    private var provider: CalDAVTaskProvider!
    private var context: ModelContext!
    private var folder: URL!
    private var mapping = ListMapping()
    private var bowl: NoteFolder!
    private let tasks = MemoryCalDAVServer.home + "tasks/"
    private let work = MemoryCalDAVServer.home + "work/"
    private let home = URL(string: "https://caldav.test" + MemoryCalDAVServer.home)!

    private let foreign = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Other//EN\r\nBEGIN:VTODO\r\nUID:other-1\r\nSUMMARY:From the server\r\nX-OTHER-APP:keep me\r\nCATEGORIES:Home\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\nEND:VTODO\r\nEND:VCALENDAR\r\n"

    override func setUp() async throws {
        server = MemoryCalDAVServer()
        server.addCollection("tasks", name: "Tasks")
        server.addCollection("work", name: "Work", components: ["VTODO", "VEVENT"])
        server.addCollection("events", name: "Events", components: ["VEVENT"])
        provider = CalDAVTaskProvider(accountID: "nc", client: CalDAVClient(transport: server.session(username: "test", password: "test")), home: home)
        context = try TestStore.context()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CalDAVSyncTests-\(UUID().uuidString)")
        bowl = NoteFolder(name: "Work")
        context.insert(bowl)
        try context.save()
        mapping = ListMapping()
            .setting(account: "nc", list: tasks, title: "Tasks", target: TaskSyncBowl.inbox)
            .setting(account: "nc", list: work, title: "Work", target: Projects.key(bowl))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func run(confirmed: Set<String> = []) async -> TaskSyncReport {
        await TaskSyncRun(provider: provider, local: NoteTaskLocalSide(context: context, isShared: { _ in false }),
                          links: TaskLinkStore(folder: folder, account: "nc"), mapping: mapping).run(confirmed: confirmed)
    }

    private func notes() -> [Note] { (try? context.fetch(FetchDescriptor<Note>())) ?? [] }

    @discardableResult
    private func todo(_ title: String, in folder: NoteFolder? = nil) -> Note {
        let note = Note()
        note.title = title
        note.source = .note
        note.todoState = .open
        if let folder { note.projectIDs = [Projects.key(folder)] }
        context.insert(note)
        try? context.save()
        return note
    }

    func testDiscoveryAndLists() async throws {
        let client = CalDAVClient(transport: server.session(username: "test", password: "test"))
        let found = try await client.discoverHome("caldav.test")
        XCTAssertEqual(found, home)
        let lists = try await provider.lists()
        XCTAssertEqual(lists.map(\.title), ["Tasks", "Work"], "a calendar of appointments only is no to-do list")
        let wrong = CalDAVClient(transport: server.session(username: "test", password: "nope"))
        do {
            _ = try await wrong.discoverHome("caldav.test")
            XCTFail("a wrong password")
        } catch {
            XCTAssertEqual(error as? CalDAVError, .unauthorized)
        }
    }

    func testBothWaysAndASecondRunWritesNothing() async throws {
        server.put("tasks", "other-1.ics", foreign)
        let note = todo("Send the offer", in: bowl)
        await run()
        // The server's task came in; the bowl's to-do went to Work under its own UID.
        let came = try XCTUnwrap(notes().first { $0.title == "From the server" })
        XCTAssertTrue(came.isInInbox)
        XCTAssertEqual(server.names("work"), ["porridge-\(note.id.uuidString).ics"])
        XCTAssertTrue(server.data("work", "porridge-\(note.id.uuidString).ics")?.contains("UID:porridge-\(note.id.uuidString)") == true)
        server.resetRequests()
        await run()
        await run()
        XCTAssertEqual(server.writes, [], "two runs without changes write nothing")
        // Ticked in Porridge: done on the server, and nothing else of the foreign task lost.
        came.todoState = .done
        came.todoDoneAt = Date()
        try context.save()
        await run()
        let data = try XCTUnwrap(server.data("tasks", "other-1.ics"))
        XCTAssertTrue(data.contains("STATUS:COMPLETED"))
        XCTAssertTrue(data.contains("X-OTHER-APP:keep me"))
        XCTAssertTrue(data.contains("CATEGORIES:Home"))
        XCTAssertTrue(data.contains("BEGIN:VALARM"))
        XCTAssertTrue(data.contains("UID:other-1"), "the server's UID stays")
        server.resetRequests()
        await run()
        XCTAssertEqual(server.writes, [])
    }

    func testChangedOnTheServerComesInByTheSyncToken() async throws {
        server.put("tasks", "other-1.ics", foreign)
        await run()
        // Another app renames it and keeps the rest (our mark included).
        let current = try XCTUnwrap(server.data("tasks", "other-1.ics"))
        server.put("tasks", "other-1.ics", current.replacingOccurrences(of: "SUMMARY:From the server", with: "SUMMARY:Renamed there"))
        server.resetRequests()
        await run()
        XCTAssertNotNil(notes().first { $0.title == "Renamed there" })
        XCTAssertTrue(server.writes.isEmpty)
    }

    func testAConflictIsReadAgainNotOverwritten() async throws {
        server.put("tasks", "other-1.ics", foreign)
        await run()
        let note = try XCTUnwrap(notes().first { $0.title == "From the server" })
        note.title = "Changed here"
        try context.save()
        // Between reading and writing, another app changes the task: the write gets 412.
        let changes = try await provider.changes(in: tasks, since: .none)
        let task = try XCTUnwrap(changes.tasks.first)
        server.put("tasks", "other-1.ics", foreign.replacingOccurrences(of: "X-OTHER-APP:keep me", with: "X-OTHER-APP:changed"))
        do {
            _ = try await provider.update(task.id, in: tasks, TaskWrite(fields: TaskFields(title: "Changed here"), porridgeID: note.id), ifMatch: task.etag)
            XCTFail("an old version is a conflict")
        } catch {
            XCTAssertEqual(error as? TaskProviderError, .conflict)
        }
        XCTAssertTrue(server.data("tasks", "other-1.ics")?.contains("X-OTHER-APP:changed") == true, "the other app's change stays")
        // The next run reads it again and writes over the new version, keeping what the other app wrote.
        await run()
        let data = try XCTUnwrap(server.data("tasks", "other-1.ics"))
        XCTAssertTrue(data.contains("SUMMARY:Changed here"))
        XCTAssertTrue(data.contains("X-OTHER-APP:changed"))
    }

    func testAForgottenSyncTokenReadsWholeAndDeletesNothing() async throws {
        server.put("tasks", "other-1.ics", foreign)
        todo("Mine")
        await run()
        server.forgetTokens()
        let report = await run()
        XCTAssertEqual(report.outcome, .done)
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil })
        XCTAssertEqual(server.names("tasks").count, 2)
    }

    func testManyDeletedOnTheServerPause() async throws {
        for i in 1...6 { todo("Task \(i)") }
        await run()
        for name in server.names("tasks") { server.remove("tasks", name) }
        let report = await run()
        XCTAssertEqual(report.pauses.map(\.counts), [ListPause(listID: tasks, toTrash: 6, toDelete: 0)])
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil })
    }

    func testAnUnreachableServerChangesNothing() async throws {
        todo("Keep")
        await run()
        server.failing = ["/dav/calendars/test/tasks/": 503]
        await run()
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil })
        server.failing = [:]
        server.password = "changed"
        let report = await run()
        XCTAssertEqual(report.outcome, .failed(.unauthorized))
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil })
    }

    func testMadeTwiceIsMadeOnce() async throws {
        let id = UUID()
        let write = TaskWrite(fields: TaskFields(title: "Twice"), porridgeID: id)
        let first = try await provider.create(write, in: tasks)
        let other = CalDAVTaskProvider(accountID: "nc", client: CalDAVClient(transport: server.session(username: "test", password: "test")), home: home)
        let second = try await other.create(write, in: tasks)
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(server.names("tasks").count, 1)
    }

    func testMovedToAnotherCalendarByAnotherAppTheTodoFollows() async throws {
        let note = todo("Travels")
        await run()
        let name = "porridge-\(note.id.uuidString).ics"
        let data = try XCTUnwrap(server.data("tasks", name))
        // Another app moves it: a new resource in Work, the old one gone.
        server.remove("tasks", name)
        server.put("work", "moved.ics", data)
        await run()
        XCTAssertNil(note.deletedAt, "not taken for deleted")
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)], "it follows into Work's bowl")
        XCTAssertEqual(note.taskLink?.taskID, work + "moved.ics")
    }

    func testMovedInPorridgeMovesOnTheServer() async throws {
        let note = todo("Into work")
        await run()
        note.projectIDs = [Projects.key(bowl)]
        try context.save()
        await run()
        XCTAssertTrue(server.names("tasks").isEmpty)
        XCTAssertEqual(server.names("work"), ["porridge-\(note.id.uuidString).ics"])
        server.resetRequests()
        await run()
        XCTAssertEqual(server.writes, [])
    }
}
