import EventKit
import Foundation
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The calendars of every provider in one place (owner, 2026-12-01: "Neben Apple wollen wir auch andere Anbieter
// unterstützen. Auch für Kalender."). EventKit is read as before, right when asked (`CalendarAccess`); the calendars of
// CalDAV accounts are read in the background into a cache on this device, which the same one synchronous reading
// (`CalendarAccess.appointments(from:to:)`) adds. One change notice for both: the calendar's own.

/// EventKit behind `CalendarProvider` (the calendars of the system's accounts, read as `CalendarAccess` always did).
@MainActor
final class EventKitCalendarProvider: CalendarProvider {
    let accountID = SyncAccount.appleID

    func calendars() async throws -> [RemoteCalendar] {
        CalendarAccess.eventKitCalendars().map {
            RemoteCalendar(accountID: accountID, id: $0.id, title: $0.title, colorHex: nil, isWritable: true, sourceTitle: $0.account)
        }
    }

    func appointments(in calendars: [String], from start: Date, to end: Date) async throws -> [CalendarAppointment] {
        let wanted = Set(calendars)
        return CalendarAccess.eventKitAppointments(from: start, to: end).filter { wanted.isEmpty || wanted.contains($0.calendarID) }
    }

    var canAdd: Bool { false }

    func add(_ events: [EventSuggestion], to calendar: String) async throws {
        throw TaskProviderError.server(0)
    }
}

/// What this device keeps of a CalDAV account's calendars.
struct CalendarCacheFile: Codable, Hashable, Sendable {
    struct Calendar: Codable, Hashable, Sendable {
        var id: String
        var href: String
        var title: String
        var colorHex: String?
        var isWritable: Bool
        /// The collection's version when its appointments were read (`getctag`, else `sync-token`).
        var version: String?
        var appointments: [CalendarAppointment]
    }

    var accountID: String
    var accountName: String
    var calendars: [Calendar] = []
    /// The day the window was read for (it moves at midnight).
    var windowDay: Date?
    var readAt: Date?
}

@MainActor
@Observable
final class CalendarHub {
    static let shared = CalendarHub()

    /// The window read: as `TodayCalendar` needs (−180 / +365 days).
    static var windowBack: Int { TodayCalendar.windowDaysBack }
    static var windowAhead: Int { TodayCalendar.windowDaysAhead }

    /// The caches by account.
    private(set) var caches: [String: CalendarCacheFile] = [:]
    /// Accounts that could not be read in the last refresh (offline, password): Today keeps their last state.
    private(set) var unreachable: Set<String> = []
    private(set) var isRefreshing = false

    @ObservationIgnored var folder: URL
    /// The CalDAV calendars' providers by account (nil: none, e.g. no password on this device).
    @ObservationIgnored var makeProvider: (SyncAccount) -> CalDAVCalendarProvider?
    @ObservationIgnored var accounts: () -> [SyncAccount]
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored var postsChanges = true
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var started = false

    init(folder: URL = DataLocation.applicationSupport.appendingPathComponent("CalendarCache", isDirectory: true),
         accounts: (() -> [SyncAccount])? = nil, makeProvider: ((SyncAccount) -> CalDAVCalendarProvider?)? = nil) {
        self.folder = folder
        self.accounts = accounts ?? { TaskSyncCoordinator.shared.caldavAccounts }
        self.makeProvider = makeProvider ?? { TaskSyncCoordinator.shared.calendarProvider(for: $0) }
        load()
    }

    // MARK: Reading (any thread)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var snapshot: [CalendarAppointment] = []
    nonisolated(unsafe) private static var calendarList: [(id: String, title: String, account: String)] = []

    /// The cached appointments of the CalDAV calendars between two moments (hidden calendars left out).
    nonisolated static func cachedAppointments(from start: Date, to end: Date) -> [CalendarAppointment] {
        lock.lock()
        let all = snapshot
        lock.unlock()
        // No CalDAV calendar (the usual case): nothing more to do.
        guard !all.isEmpty else { return [] }
        let hidden = CalendarVisibility.hiddenNow
        return all.filter { $0.start < end && max($0.end, $0.start.addingTimeInterval(1)) > start && !hidden.contains($0.calendarID) }
    }

    /// The CalDAV calendars known on this device (id, title, the account's name).
    nonisolated static var cachedCalendars: [(id: String, title: String, account: String)] {
        lock.lock()
        defer { lock.unlock() }
        return calendarList
    }

    /// Whether any CalDAV calendar is known: appointments can be shown without EventKit's access.
    nonisolated static var hasCalendars: Bool { !cachedCalendars.isEmpty }

    /// EventKit's appointments and the cached ones in one list: an appointment in both (the same calendar through a
    /// system account and in Porridge) once, EventKit's.
    nonisolated static func merged(eventKit: [CalendarAppointment], cached: [CalendarAppointment]) -> [CalendarAppointment] {
        guard !cached.isEmpty else { return eventKit }
        let known = Set(eventKit.map(\.key))
        return (eventKit + cached.filter { !known.contains($0.key) }).sorted { $0.start < $1.start }
    }

    private func publish(changed: Bool) {
        let all = caches.values.flatMap { $0.calendars.flatMap(\.appointments) }
        let list = caches.values.sorted { $0.accountName.localizedStandardCompare($1.accountName) == .orderedAscending }.flatMap { cache in
            cache.calendars.map { (id: $0.id, title: $0.title, account: cache.accountName) }
        }
        Self.lock.lock()
        Self.snapshot = all
        Self.calendarList = list
        Self.lock.unlock()
        if changed, postsChanges { CalendarAccess.hubChanged() }
    }

    // MARK: Cache on disk

    private func url(_ account: String) -> URL {
        let safe = account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
        return folder.appendingPathComponent("calendars-\(safe).json")
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("calendars-") {
            guard let data = try? Data(contentsOf: file), let cache = try? JSONDecoder().decode(CalendarCacheFile.self, from: data) else { continue }
            caches[cache.accountID] = cache
        }
        publish(changed: false)
    }

    private func save(_ cache: CalendarCacheFile) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url(cache.accountID), options: .atomic)
    }

    // MARK: Refreshing

    /// From launch: reads now, when the app comes to the front and every five minutes while it is in front (the Mac:
    /// while it runs). Nothing in test runs but those with a CalDAV server in memory.
    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.refresh() } }
        })
        #else
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.refresh() } }
        })
        #endif
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                #if os(iOS)
                guard UIApplication.shared.applicationState == .active else { return }
                #endif
                Task { await self?.refresh() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { await refresh() }
    }

    /// Reads every CalDAV account's calendars: a calendar whose version is the one read before keeps its
    /// appointments (unless the day moved); a server that cannot be reached keeps the last state.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        var changed = false
        let current = accounts()
        let ids = Set(current.map(\.id))
        // Accounts removed: their caches go.
        for gone in caches.keys where !ids.contains(gone) {
            forget(gone)
            changed = true
        }
        let day = Calendar.current.startOfDay(for: now())
        let start = Calendar.current.date(byAdding: .day, value: -Self.windowBack, to: day) ?? day
        let end = Calendar.current.date(byAdding: .day, value: Self.windowAhead, to: day) ?? day
        for account in current {
            guard let provider = makeProvider(account) else { continue }
            var cache = caches[account.id] ?? CalendarCacheFile(accountID: account.id, accountName: account.name)
            cache.accountName = account.name
            do {
                let collections = try await provider.eventCollections()
                var calendars: [CalendarCacheFile.Calendar] = []
                for collection in collections {
                    let id = CalDAVCalendarProvider.calendarID(account: account.id, href: collection.href)
                    let version = collection.ctag ?? collection.syncToken
                    if let known = cache.calendars.first(where: { $0.id == id }), known.version == version, version != nil, cache.windowDay == day {
                        var kept = known
                        kept.title = collection.displayName
                        kept.colorHex = collection.colorHex
                        calendars.append(kept)
                        continue
                    }
                    let appointments = try await provider.appointments(of: collection, from: start, to: end)
                    calendars.append(.init(id: id, href: collection.href, title: collection.displayName, colorHex: collection.colorHex,
                                           isWritable: collection.isWritable, version: version, appointments: appointments))
                }
                let new = CalendarCacheFile(accountID: account.id, accountName: account.name, calendars: calendars, windowDay: day, readAt: now())
                if new.calendars != cache.calendars || new.accountName != cache.accountName { changed = true }
                cache = new
                caches[account.id] = cache
                save(cache)
                unreachable.remove(account.id)
            } catch {
                unreachable.insert(account.id)
            }
        }
        publish(changed: changed)
    }

    /// An account was removed: its cache goes, and its calendars' "Show" rows with it (links of entries to its
    /// appointments stay).
    func forget(_ account: String) {
        caches[account] = nil
        try? FileManager.default.removeItem(at: url(account))
        CalendarVisibilityStore.shared.removeRows(prefix: CalDAVCalendarProvider.calendarID(account: account, href: ""))
        publish(changed: true)
    }

    /// The calendars of one account as Settings lists them.
    func calendars(of account: String) -> [(id: String, title: String)] {
        caches[account]?.calendars.map { ($0.id, $0.title) } ?? []
    }

    /// The CalDAV calendars Porridge may write to ("Add All to Calendar").
    var writableCalendars: [CalendarChoice] {
        caches.values.sorted { $0.accountName.localizedStandardCompare($1.accountName) == .orderedAscending }.flatMap { cache in
            cache.calendars.filter(\.isWritable).map { CalendarChoice(id: $0.id, title: "\($0.title) (\(cache.accountName))", color: $0.colorHex) }
        }
    }

    /// "Add All to Calendar" into a CalDAV calendar: written, then read again. Returns those already there.
    func add(_ events: [EventSuggestion], to calendarID: String, entryID: UUID) async throws -> [EventSuggestion] {
        guard let parsed = CalDAVCalendarProvider.parse(calendarID), let account = accounts().first(where: { $0.id == parsed.account }),
              let provider = makeProvider(account) else { throw TaskProviderError.listGone }
        let already = try await provider.addReturningExisting(events, to: calendarID, entryID: entryID)
        // Read again at the next refresh, whatever the version says.
        caches[account.id]?.windowDay = nil
        Task { await refresh() }
        return already
    }
}
