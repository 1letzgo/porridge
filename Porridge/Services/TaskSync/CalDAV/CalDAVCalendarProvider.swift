import Foundation

/// The calendars (`VEVENT` collections) of a CalDAV account as a `CalendarProvider`: their appointments over a window
/// (in slices, rolled out by the server or here), and "Add All to Calendar…" writing one resource per appointment.
@MainActor
final class CalDAVCalendarProvider: CalendarProvider {
    let accountID: String
    let accountName: String
    let client: CalDAVClient
    let home: URL
    let user: String?
    var zone: TimeZone = .current
    /// Days read per request.
    static let slice = 120

    private var collections: [String: CalDAVCollection] = [:]

    init(accountID: String, accountName: String, client: CalDAVClient, home: URL, user: String?) {
        self.accountID = accountID
        self.accountName = accountName
        self.client = client
        self.home = home
        self.user = user
    }

    /// The app's id of a collection: `caldav:<account>:<path>` (the visibility and the meeting alerts keep it).
    static func calendarID(account: String, href: String) -> String { "caldav:" + account + ":" + href }

    /// The account and path of an app's calendar id; nil for EventKit's.
    static func parse(_ id: String) -> (account: String, href: String)? {
        guard id.hasPrefix("caldav:") else { return nil }
        let rest = id.dropFirst(7)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        return (String(rest[..<colon]), String(rest[rest.index(after: colon)...]))
    }

    /// The collections with appointments, with their versions.
    func eventCollections() async throws -> [CalDAVCollection] {
        let found = try await client.collections(home: home).filter(\.supportsEvents)
        collections = Dictionary(found.map { ($0.href, $0) }, uniquingKeysWith: { a, _ in a })
        return found
    }

    func calendars() async throws -> [RemoteCalendar] {
        do {
            return try await eventCollections().map {
                RemoteCalendar(accountID: accountID, id: Self.calendarID(account: accountID, href: $0.href), title: $0.displayName,
                               colorHex: $0.colorHex, isWritable: $0.isWritable, sourceTitle: accountName)
            }
        } catch let error as CalDAVError {
            throw error.providerError
        }
    }

    /// The appointments of one collection between two moments, read in slices.
    func appointments(of collection: CalDAVCollection, from start: Date, to end: Date) async throws -> [CalendarAppointment] {
        let source = CalDAVEvents.Source(calendarID: Self.calendarID(account: accountID, href: collection.href),
                                         calendarName: collection.displayName, colorHex: collection.colorHex, user: user)
        var result: [CalendarAppointment] = []
        var seen = Set<String>()
        var from = start
        while from < end {
            let to = min(end, from.addingTimeInterval(Double(Self.slice) * 86400))
            let resources = try await client.events(in: collection.url, from: from, to: to)
            for appointment in CalDAVEvents.appointments(resources, source: source, from: from, to: to, zone: zone)
            where seen.insert(appointment.key).inserted {
                result.append(appointment)
            }
            from = to
        }
        return result
    }

    func appointments(in calendars: [String], from start: Date, to end: Date) async throws -> [CalendarAppointment] {
        if collections.isEmpty { _ = try await eventCollections() }
        var result: [CalendarAppointment] = []
        for id in calendars {
            guard let parsed = Self.parse(id), parsed.account == accountID, let collection = collections[parsed.href] else { continue }
            do {
                result += try await appointments(of: collection, from: start, to: end)
            } catch let error as CalDAVError {
                throw error.providerError
            }
        }
        return result
    }

    var canAdd: Bool { true }

    /// Writes the appointments into a calendar of the account, one resource each under a name from its stable UID
    /// (`SummaryEvents.ics`), only where there is none yet (`If-None-Match: *`). Returns those already there. An error
    /// takes away what this call wrote, so nothing is half done.
    @discardableResult
    func addReturningExisting(_ events: [EventSuggestion], to calendar: String, entryID: UUID) async throws -> [EventSuggestion] {
        if collections.isEmpty { _ = try await eventCollections() }
        guard let parsed = Self.parse(calendar), let collection = collections[parsed.href] else { throw TaskProviderError.listGone }
        var written: [URL] = []
        var already: [EventSuggestion] = []
        do {
            for event in events {
                let text = SummaryEvents.ics([event], entryID: entryID).replacingOccurrences(of: "METHOD:PUBLISH\r\n", with: "")
                let name = "porridge-\(entryID.uuidString)-\(SummaryEvents.stableHash(event.key)).ics"
                guard let url = CalDAVClient.resolve(collection.href + (collection.href.hasSuffix("/") ? "" : "/") + name, against: home) else { continue }
                do {
                    _ = try await client.put(url, text, createOnly: true)
                    written.append(url)
                } catch CalDAVError.conflict {
                    already.append(event)
                }
            }
        } catch {
            for url in written { try? await client.delete(url) }
            if let error = error as? CalDAVError { throw error.providerError }
            throw error
        }
        return already
    }

    func add(_ events: [EventSuggestion], to calendar: String) async throws {
        _ = try await addReturningExisting(events, to: calendar, entryID: UUID())
    }
}
