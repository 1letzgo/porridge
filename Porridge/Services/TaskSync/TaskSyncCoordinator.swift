import EventKit
import Foundation
import Observation
import SwiftData
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Starts the to-do sync: when, for which account, on which device, and what Settings shows of it (status, pauses with
// Review, the preview of a list before its first run). Runs only while at least one list goes into a bowl or the
// Inbox; without one, Reminders is never touched and never asked for. Never on a store that failed to open, never in
// a test run (`isTestRun`; unless a debug build runs it against Reminders in memory, `-taskSyncFake YES`).

/// What a list would bring before its first run: to-dos and tasks linked, tasks brought in, to-dos sent.
struct ListPreview: Hashable, Sendable {
    var link: Int
    var importing: Int
    var export: Int

    /// From a plan for the list (`TaskSyncPlanner.plan` with the list mapped), against the links before it.
    static func make(_ plan: TaskSyncPlan, before: TaskLinkFile, list: String) -> ListPreview {
        var imported = Set<UUID>()
        for op in plan.local {
            if case .create(let id, _, _, _, let link) = op, link.listID == list { imported.insert(id) }
        }
        let exported = plan.remote.filter { if case .create(_, let target, _) = $0 { target == list } else { false } }.count
        let linked = plan.file.links.values.filter { $0.listID == list && before.links[$0.noteID] == nil && !imported.contains($0.noteID) }.count
        return ListPreview(link: linked, importing: imported.count, export: exported)
    }
}

/// What Settings shows of an account's sync.
struct TaskSyncStatus: Equatable, Sendable {
    var lastSync: Date?
    var outcome: TaskSyncReport.Outcome?
    /// Synced lists of the account.
    var lists = 0
    /// Linked to-dos (on this device's knowledge).
    var todos = 0
    /// Another device syncs the account now (its name).
    var heldBy: String?
    var isRunning = false
    /// Lists whose deletions wait for Review.
    var pauses: [ListPause] = []
    var missingLists: [String] = []
    var waiting = 0
    /// A CalDAV account without its password on this device (synced from another one): "Enter Password".
    var needsPassword = false

    /// "Synced just now · 2 lists · 41 to-dos", "Syncs on Mac", "Syncing…"; nil before anything happened.
    func line(now: Date = Date()) -> String? {
        if isRunning { return String(localized: "Syncing…") }
        if let heldBy { return String(localized: "Syncs on \(heldBy)") }
        guard let lastSync else { return nil }
        let when = now.timeIntervalSince(lastSync) < 60
            ? String(localized: "just now")
            : lastSync.formatted(.relative(presentation: .named))
        let lists = lists == 1 ? String(localized: "1 list") : String(localized: "\(lists) lists")
        let todos = todos == 1 ? String(localized: "1 to-do") : String(localized: "\(todos) to-dos")
        return String(localized: "Synced \(when) · \(lists) · \(todos)")
    }
}

@MainActor
@Observable
final class TaskSyncCoordinator {
    /// Why a run is asked for; each has its delay (`Delays`).
    enum Reason: String, Sendable {
        case launch, active, save, remote, reminders, timer, mapping, confirmed, again
    }

    struct Delays: Sendable {
        var launch: Duration = .seconds(2)
        var active: Duration = .milliseconds(500)
        var save: Duration = .seconds(3)
        var remote: Duration = .seconds(3)
        var reminders: Duration = .seconds(10)
        var immediate: Duration = .milliseconds(100)
        /// A burst of saves waits at most this long from its first one.
        var maxWait: Duration = .seconds(30)
        /// Reminders' change notices this long after a run of our own that wrote are its echo.
        var echo: TimeInterval = 5
        /// Read again this often while the app is in front (the Mac: while it runs): CalDAV servers tell no changes.
        var timer: TimeInterval = 300

        func delay(_ reason: Reason) -> Duration {
            switch reason {
            case .launch: launch
            case .active: active
            case .save: save
            case .remote: remote
            case .reminders: reminders
            case .timer, .mapping, .confirmed, .again: immediate
            }
        }
    }

    /// What the coordinator works with: live, a test's stand-ins, or (debug) Reminders in memory.
    struct Environment {
        var isEnabled: Bool
        var settings: TaskSyncSettingsStore
        var deviceID: String
        var deviceName: String
        var linkFolder: URL
        /// Apple's Reminders, made only once a list is synced (no access before that).
        var makeAppleBackend: () -> ReminderBackend
        /// Reminders' access without making a store (EventKit's status).
        var appleAccessStatus: () -> ReminderAccess = {
            switch EKEventStore.authorizationStatus(for: .reminder) {
            case .fullAccess: .granted
            case .notDetermined: .notDetermined
            default: .denied
            }
        }
        var storeError: () -> String?
        var delays = Delays()
        var now: () -> Date = { Date() }
        /// Watches the app (saves, the sync, coming to the front, Reminders, the Mac's timer); tests trigger by hand.
        var observesApp = true
        /// Where the passwords of CalDAV accounts are kept (the keychain; test runs: memory).
        var secrets: SecretStore = KeychainSecretStore()
        /// A CalDAV account was added or got its password: its calendars are read (`CalendarHub`).
        var accountsChanged: () -> Void = {}
        /// A CalDAV account was removed: its calendars' cache and "Show" rows go.
        var accountRemoved: (String) -> Void = { _ in }
        /// A connection to a CalDAV server with an account's user name and password.
        var makeCalDAVTransport: (_ username: String, _ password: String) -> CalDAVTransport = {
            URLSessionCalDAVTransport(username: $0, password: $1)
        }
    }

    static let shared = TaskSyncCoordinator(environment: .live())

    /// Test runs never touch the real Reminders: test data, an empty store, unit tests, and (Debug) UI tests, which
    /// start the app with settings as launch arguments (`-onboardingDone`).
    nonisolated static let isTestRun: Bool = {
        if DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-onboardingDone") { return true }
        #endif
        return false
    }()

    private(set) var statuses: [String: TaskSyncStatus] = [:]
    /// Apple's Reminders access as last seen (`ReminderAccess`); `.notDetermined` before anything asked.
    private(set) var appleAccess: ReminderAccess = .notDetermined

    @ObservationIgnored let environment: Environment
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var backend: ReminderBackend?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var pendingSince: Date?
    @ObservationIgnored private var pendingDeadline: Date?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var rerun = false
    @ObservationIgnored private var lastOwnWrite: Date?
    /// Lists whose paused deletions the user confirmed, by account; taken by the next run.
    @ObservationIgnored private var confirmed: [String: Set<String>] = [:]
    /// Runs made (tests).
    @ObservationIgnored private(set) var runCount = 0
    /// Reasons that were asked for and not run yet (tests).
    @ObservationIgnored private(set) var scheduledReasons: [Reason] = []

    init(environment: Environment) {
        self.environment = environment
        environment.settings.onExternalChange = { [weak self] in self?.schedule(.mapping) }
    }

    var settings: TaskSyncSettingsStore { environment.settings }

    /// Lists of an account that are synced.
    func syncedLists(account: String) -> [ListMapping.Row] { settings.mapping.syncedLists(account: account) }

    /// The accounts with at least one synced list.
    var activeAccounts: [String] {
        Array(Set(settings.mapping.rows.values.filter { $0.target != nil }.map(\.accountID))).sorted()
    }

    // MARK: Starting

    /// At launch (both apps), once the store is open: follows the app from now on and runs when lists are synced.
    func start(context: ModelContext) {
        guard environment.isEnabled, self.context == nil else { return }
        self.context = context
        if environment.observesApp { observe() }
        schedule(.launch)
    }

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.localSaved() }
        })
        observers.append(AppContainer.records.observeRemoteChanges { [weak self] in
            Task { @MainActor in self?.schedule(.remote) }
        })
        // Reminders and the calendars post it alike; a change of a calendar makes a run that finds nothing new.
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] note in
            // Porridge's own calendar changes (the CalDAV cache, a calendar shown or hidden) are no change of Reminders.
            guard note.userInfo?[CalendarAccess.hubKey] == nil else { return }
            MainActor.assumeIsolated { self?.remindersChanged() }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(.active) }
        })
        // Every few minutes while the app is in front (no background refresh: CalDAV tells no changes).
        let timer = Timer(timeInterval: environment.delays.timer, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard UIApplication.shared.applicationState == .active else { return }
                self?.schedule(.timer)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        #else
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(.active) }
        })
        let timer = Timer(timeInterval: environment.delays.timer, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(.timer) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        #endif
    }

    /// A save of the store: not the run's own.
    func localSaved() {
        guard !running else { return }
        schedule(.save)
    }

    /// Reminders changed (here or synced): not the echo of a run of our own.
    func remindersChanged() {
        if running { return }
        if let lastOwnWrite, environment.now().timeIntervalSince(lastOwnWrite) < environment.delays.echo { return }
        schedule(.reminders)
    }

    // MARK: Scheduling

    /// Asks for a run after the reason's delay; a later ask moves it back (a burst of saves makes one run), but never
    /// more than `maxWait` after the first. Nothing happens while no list is synced.
    func schedule(_ reason: Reason) {
        guard environment.isEnabled, context != nil, !activeAccounts.isEmpty else { return }
        scheduledReasons.append(reason)
        let now = environment.now()
        let first = pendingSince ?? now
        let delay = environment.delays.delay(reason)
        var deadline = now.addingTimeInterval(delay.seconds)
        deadline = min(deadline, first.addingTimeInterval(environment.delays.maxWait.seconds))
        if let pendingDeadline, reason == .reminders || reason == .timer, pendingDeadline < deadline {
            // A slow reason never puts back a run already due sooner.
            deadline = pendingDeadline
        }
        pendingSince = first
        pendingDeadline = deadline
        pending?.cancel()
        let wait = max(0, deadline.timeIntervalSince(now))
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.fire()
        }
    }

    private func fire() async {
        pending = nil
        pendingSince = nil
        pendingDeadline = nil
        scheduledReasons = []
        await runAll()
    }

    /// Runs every account with synced lists now: the scheduled run (`schedule`), tests and the Mac's debug driver.
    func runAll() async {
        if running {
            rerun = true
            return
        }
        running = true
        for account in activeAccounts { await run(account: account) }
        running = false
        if rerun {
            rerun = false
            schedule(.again)
        }
    }

    // MARK: A run

    private func provider(for account: String) -> TaskProvider? {
        guard account == SyncAccount.appleID else { return caldavProvider(account) }
        guard let backend = appleBackend() else { return nil }
        return EventKitTaskProvider(backend: backend)
    }

    private func appleBackend() -> ReminderBackend? {
        if let backend { return backend }
        // Only once a list is synced: before that, Reminders is not touched.
        guard !syncedLists(account: SyncAccount.appleID).isEmpty else { return nil }
        let made = environment.makeAppleBackend()
        backend = made
        return made
    }

    private func run(account: String) async {
        guard let context else { return }
        var status = statuses[account] ?? TaskSyncStatus()
        status.lists = syncedLists(account: account).count
        defer { statuses[account] = status }
        guard environment.storeError() == nil else { return }
        if account != SyncAccount.appleID {
            status.needsPassword = self.account(account) != nil && !hasPassword(account)
        }
        guard let provider = provider(for: account) else { return }
        if account == SyncAccount.appleID, let backend {
            appleAccess = backend.access
            // Never asked here: only choosing a list in Settings asks (`setList`).
            guard backend.access == .granted else {
                status.outcome = .failed(.unauthorized)
                return
            }
        }
        let now = environment.now()
        guard settings.claimLease(account: account, device: environment.deviceID, name: environment.deviceName, now: now) else {
            status.heldBy = settings.lease(account: account)?.name ?? String(localized: "Another Device")
            return
        }
        status.heldBy = nil
        status.isRunning = true
        statuses[account] = status
        let links = TaskLinkStore(folder: environment.linkFolder, account: account)
        let run = TaskSyncRun(provider: provider, local: NoteTaskLocalSide(context: context), links: links, mapping: settings.mapping)
        let taken = confirmed[account] ?? []
        let report = await run.run(now: now, confirmed: taken)
        runCount += 1
        // A confirmation holds for one run.
        confirmed[account] = nil
        if report.remoteChanges > 0 { lastOwnWrite = environment.now() }
        status.isRunning = false
        status.outcome = report.outcome
        status.pauses = report.pauses
        status.missingLists = report.missingLists
        status.waiting = report.waiting
        status.todos = links.load().links.count
        if report.outcome == .done { status.lastSync = now }
    }

    // MARK: Settings

    /// Sets where a list goes (nil: not synced). The first list of Apple's account asks for Reminders, once; refused,
    /// the list stays chosen and the status says why nothing syncs. Returns whether the account can be read.
    @discardableResult
    func setList(account: String, list: String, title: String, target: String?, primary: Bool = false) async -> Bool {
        settings.setMapping(settings.mapping.setting(account: account, list: list, title: title, target: target, primary: primary,
                                                     now: environment.now()))
        if target == nil, syncedLists(account: account).isEmpty {
            settings.releaseLease(account: account, device: environment.deviceID)
        }
        guard target != nil else { return true }
        let granted = await ensureAccess(account: account)
        schedule(.mapping)
        return granted
    }

    /// Asks for access where it was not asked yet (only for a synced account).
    func ensureAccess(account: String) async -> Bool {
        guard account == SyncAccount.appleID, let backend = appleBackend() else { return true }
        if backend.access == .notDetermined {
            if let eventKit = backend as? EventKitReminderBackend {
                _ = await eventKit.requestAccess()
            }
        }
        appleAccess = backend.access
        return backend.access == .granted
    }

    /// "Allow Access…" in Settings: asks for full access to Reminders now (the user's tap), without choosing a list.
    @discardableResult
    func requestRemindersAccess() async -> Bool {
        let backend = self.backend ?? environment.makeAppleBackend()
        self.backend = backend
        if backend.access == .notDetermined, let eventKit = backend as? EventKitReminderBackend {
            _ = await eventKit.requestAccess()
        }
        appleAccess = backend.access
        return backend.access == .granted
    }

    /// Reminders' access as it stands, without asking and without making a store.
    var remindersAccess: ReminderAccess {
        backend?.access ?? environment.appleAccessStatus()
    }

    /// Whether this run is against Reminders in memory (`-taskSyncFake`).
    var isFake: Bool {
        #if DEBUG
        Self.memoryBackend != nil
        #else
        false
        #endif
    }

    /// The lists of an account for Settings; nil without access (nothing is asked here).
    func lists(account: String) async -> [RemoteList]? {
        guard account == SyncAccount.appleID else {
            guard let provider = caldavProvider(account) else { return nil }
            do {
                return try await provider.lists()
            } catch let error as TaskProviderError {
                statuses[account, default: TaskSyncStatus()].outcome = .failed(error)
                return nil
            } catch {
                return nil
            }
        }
        let backend = self.backend ?? (appleAccessIsGranted ? environment.makeAppleBackend() : nil)
        guard let backend, backend.access == .granted else { return nil }
        self.backend = backend
        return try? await EventKitTaskProvider(backend: backend).lists()
    }

    /// Whether Reminders may be read now, without asking (and without making a store before a list is synced).
    var appleAccessIsGranted: Bool {
        if let backend { return backend.access == .granted }
        return environment.appleAccessStatus() == .granted
    }

    /// What a list would bring if it went into `target` now, before its first run.
    func preview(account: String, list: String, target: String) async -> ListPreview? {
        guard let context else { return nil }
        let provider: TaskProvider
        if account == SyncAccount.appleID {
            guard appleAccessIsGranted else { return nil }
            let backend = self.backend ?? environment.makeAppleBackend()
            self.backend = backend
            provider = EventKitTaskProvider(backend: backend)
        } else {
            guard let caldav = caldavProvider(account) else { return nil }
            provider = caldav
        }
        guard let changes = try? await provider.changes(in: list, since: .none) else { return nil }
        let local = NoteTaskLocalSide(context: context).snapshot()
        let mapping = ListMapping().setting(account: account, list: list, title: list, target: target, now: environment.now())
        let file = TaskLinkStore(folder: environment.linkFolder, account: account).load()
        let input = TaskSyncPlanner.Input(
            accountID: account, capabilities: provider.capabilities, local: local.entries, bowls: local.bowls, mapping: mapping,
            readings: [list: .read(changes)], file: file, today: Todos.dueKey(environment.now()), now: environment.now(),
            brake: SyncBrake(minimum: Int.max), matchesLegacy: account == SyncAccount.appleID
        )
        return ListPreview.make(TaskSyncPlanner.plan(input), before: file, list: list)
    }

    // MARK: CalDAV accounts

    @ObservationIgnored private var caldavProviders: [String: CalDAVTaskProvider] = [:]

    /// The CalDAV accounts in use, by name.
    var caldavAccounts: [SyncAccount] { settings.accounts.active.filter { $0.kind == .caldav } }

    func account(_ id: String) -> SyncAccount? {
        settings.accounts.accounts[id].flatMap { $0.isRemoved ? nil : $0 }
    }

    /// Whether this device has the account's password (it syncs between devices only through iCloud Keychain).
    func hasPassword(_ id: String) -> Bool {
        environment.secrets.secret(TaskSecrets.password(account: id))?.isEmpty == false
    }

    /// The calendars (`VEVENT`) of a CalDAV account, for `CalendarHub`; nil without its password on this device.
    func calendarProvider(for account: SyncAccount) -> CalDAVCalendarProvider? {
        guard account.kind == .caldav, !account.isRemoved, let home = account.serverURL, let user = account.username,
              let password = environment.secrets.secret(TaskSecrets.password(account: account.id)), !password.isEmpty else { return nil }
        return CalDAVCalendarProvider(accountID: account.id, accountName: account.name,
                                      client: CalDAVClient(transport: environment.makeCalDAVTransport(user, password)), home: home, user: user)
    }

    private func caldavProvider(_ id: String) -> CalDAVTaskProvider? {
        if let known = caldavProviders[id] { return known }
        guard let account = account(id), account.kind == .caldav, let home = account.serverURL, let user = account.username,
              let password = environment.secrets.secret(TaskSecrets.password(account: id)), !password.isEmpty else { return nil }
        let provider = CalDAVTaskProvider(accountID: id, client: CalDAVClient(transport: environment.makeCalDAVTransport(user, password)), home: home)
        caldavProviders[id] = provider
        return provider
    }

    /// "Check Connection": finds the calendar home of the address with these credentials (nothing is kept).
    func checkCalDAV(server: String, username: String, password: String) async -> Result<URL, CalDAVError> {
        let client = CalDAVClient(transport: environment.makeCalDAVTransport(username, password))
        do {
            let home = try await client.discoverHome(server)
            let collections = try await client.collections(home: home)
            guard collections.contains(where: \.supportsTodos) || !collections.isEmpty else { return .failure(.noCalDAV) }
            return .success(home)
        } catch let error as CalDAVError {
            return .failure(error)
        } catch {
            return .failure(.invalidResponse)
        }
    }

    /// "Add": checks the connection, then keeps the account (without its password, which goes into the keychain).
    func addCalDAVAccount(name: String, server: String, username: String, password: String) async -> Result<SyncAccount, CalDAVError> {
        switch await checkCalDAV(server: server, username: username, password: password) {
        case .failure(let error):
            return .failure(error)
        case .success(let home):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let account = SyncAccount(
                id: UUID().uuidString, kind: .caldav, name: trimmed.isEmpty ? (home.host ?? "CalDAV") : trimmed,
                serverURL: home, username: username, changedAt: environment.now()
            )
            environment.secrets.setSecret(password, for: TaskSecrets.password(account: account.id))
            var accounts = settings.accounts
            accounts.accounts[account.id] = account
            settings.setAccounts(accounts)
            environment.accountsChanged()
            return .success(account)
        }
    }

    /// "Enter Password" on a device without it (or after it changed): checked against the account's calendars.
    func setPassword(_ password: String, account id: String) async -> CalDAVError? {
        guard let account = account(id), let home = account.serverURL, let user = account.username else { return .noCalDAV }
        let client = CalDAVClient(transport: environment.makeCalDAVTransport(user, password))
        do {
            _ = try await client.collections(home: home)
        } catch let error as CalDAVError {
            return error
        } catch {
            return .invalidResponse
        }
        environment.secrets.setSecret(password, for: TaskSecrets.password(account: id))
        caldavProviders[id] = nil
        statuses[id]?.needsPassword = false
        schedule(.mapping)
        environment.accountsChanged()
        return nil
    }

    /// "Remove Account": its lists stop syncing and the links end; the tasks on the server and the to-dos in Porridge
    /// both stay as they are. The password leaves the keychain; other devices follow through iCloud.
    func removeAccount(_ id: String) {
        guard id != SyncAccount.appleID, var account = settings.accounts.accounts[id] else { return }
        let now = environment.now()
        var mapping = settings.mapping
        for row in mapping.rows.values where row.accountID == id && row.target != nil {
            mapping = mapping.setting(account: id, list: row.listID, title: row.listTitle, target: nil, now: now)
        }
        settings.setMapping(mapping)
        if let context {
            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            for note in notes where note.taskLink?.accountID == id { note.taskLink = nil }
            try? context.save()
        }
        TaskLinkStore(folder: environment.linkFolder, account: id).remove()
        environment.secrets.setSecret(nil, for: TaskSecrets.password(account: id))
        settings.releaseLease(account: id, device: environment.deviceID)
        account.isRemoved = true
        account.changedAt = now
        var accounts = settings.accounts
        accounts.accounts[id] = account
        settings.setAccounts(accounts)
        caldavProviders[id] = nil
        statuses[id] = nil
        environment.accountRemoved(id)
    }

    // MARK: Review

    /// "Delete": the paused deletions of the list go ahead in the next run.
    func confirmPause(account: String, list: String) {
        confirmed[account, default: []].insert(list)
        schedule(.confirmed)
    }

    /// "Keep": nothing of the paused list is deleted. To-dos whose tasks were deleted in the list are sent again;
    /// to-dos deleted in Porridge come back from Recently Deleted (their tasks are still there).
    func keepPaused(account: String, list: String) {
        guard let context, let pause = statuses[account]?.pauses.first(where: { $0.listID == list }) else { return }
        let store = TaskLinkStore(folder: environment.linkFolder, account: account)
        var file = store.load()
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        var byID: [UUID: Note] = [:]
        for note in notes { byID[note.id] = note }
        for item in pause.items {
            guard let id = item.noteID, let note = byID[id] else { continue }
            switch item.side {
            case .todo:
                file.links[id] = nil
                // Sent again, a done one too (it was in the list before; test run on afc0fe8).
                file.resend = (file.resend ?? []).union([id])
                if note.taskLink?.accountID == account { note.taskLink = nil }
            case .task:
                if note.isDeleted { NoteStore.restore(note, in: context) }
            }
        }
        store.save(file)
        try? context.save()
        statuses[account]?.pauses.removeAll { $0.listID == list }
        schedule(.confirmed)
    }
}

private extension Duration {
    var seconds: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

// MARK: - The live environment

extension TaskSyncCoordinator.Environment {
    static let deviceIDKey = "taskSyncDeviceID"

    /// This device's id for leases: made once, kept in this device's settings (never synced).
    static func deviceID(_ defaults: UserDefaults = .standard) -> String {
        if let id = defaults.string(forKey: deviceIDKey), !id.isEmpty { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: deviceIDKey)
        return id
    }

    @MainActor
    static var deviceName: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }

    @MainActor
    static func live() -> Self {
        #if DEBUG
        if TaskSyncCoordinator.isTestRun, UserDefaults.standard.bool(forKey: "taskSyncFake") { return fake() }
        #endif
        return Self(
            isEnabled: !TaskSyncCoordinator.isTestRun,
            settings: TaskSyncSettingsStore(defaults: .standard, cloud: TaskSyncCoordinator.isTestRun ? nil : CloudKeyValue.store),
            deviceID: deviceID(),
            deviceName: deviceName,
            linkFolder: DataLocation.applicationSupport.appendingPathComponent("TaskSync", isDirectory: true),
            makeAppleBackend: { EventKitReminderBackend() },
            storeError: { AppContainer.storeError },
            accountsChanged: { Task { @MainActor in await CalendarHub.shared.refresh() } },
            accountRemoved: { id in CalendarHub.shared.forget(id) }
        )
    }

    #if DEBUG
    /// Reminders in memory, for test runs (`-taskSyncFake YES`): its own settings and link folder, emptied at every
    /// launch; `-taskSyncSeed <prefix>` maps "Reminders" to the Inbox and adds the reminder "<prefix> from Reminders";
    /// `-taskSyncSeedWork <title>` adds two reminders to "Work".
    @MainActor
    static func fake() -> Self {
        let suite = "de.letzgo.porridge.taskSyncFake"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TaskSyncFake", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        let backend = MemoryReminderBackend()
        let settings = TaskSyncSettingsStore(defaults: defaults, cloud: nil)
        if let prefix = UserDefaults.standard.string(forKey: "taskSyncSeed"), !prefix.isEmpty {
            settings.setMapping(ListMapping().setting(account: SyncAccount.appleID, list: "R-inbox", title: "Reminders", target: TaskSyncBowl.inbox))
            backend.add(title: "\(prefix) from Reminders", notes: "☐ first step")
        }
        // `-taskSyncSeedWork <title>`: two reminders in "Work", "<title> A" and "<title> B", no list chosen yet.
        if let title = UserDefaults.standard.string(forKey: "taskSyncSeedWork"), !title.isEmpty {
            backend.add(title: "\(title) A", list: "R-work", notes: "☐ first step")
            backend.setDue("\(title) A", Todos.dueKey(Date().addingTimeInterval(86400)))
            backend.add(title: "\(title) B", list: "R-work")
        }
        TaskSyncCoordinator.memoryBackend = backend
        var environment = Self(
            isEnabled: true, settings: settings, deviceID: "test-device", deviceName: deviceName, linkFolder: folder,
            makeAppleBackend: { backend }, appleAccessStatus: { backend.access }, storeError: { AppContainer.storeError }
        )
        // Never the keychain in a test run.
        environment.secrets = MemorySecretStore()
        environment.accountsChanged = { Task { @MainActor in await CalendarHub.shared.refresh() } }
        environment.accountRemoved = { id in CalendarHub.shared.forget(id) }
        // `-taskSyncFakeCalDAV YES`: a CalDAV server in memory at caldav.test (user "test", password "test") with the
        // to-do calendars "Tasks" (one task in it) and "Work" (with a daily "Code Review" at 15:00), and "Events" with
        // appointments only ("CalDAV Standup" today at 10:00, weekly).
        if UserDefaults.standard.bool(forKey: "taskSyncFakeCalDAV") {
            let server = MemoryCalDAVServer()
            server.addCollection("tasks", name: "Tasks", color: "#1BADF8")
            server.addCollection("work", name: "Work", components: ["VTODO", "VEVENT"])
            server.addCollection("events", name: "Events", components: ["VEVENT"])
            // An appointment today 10:00–11:00 in "Events", weekly, and one every day at 15:00 in "Work".
            let today = Calendar.current.startOfDay(for: Date())
            let stamp: (Int) -> String = { hour in
                let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: today) ?? today
                let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                return String(format: "%04d%02d%02dT%02d%02d00", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
            }
            server.put("events", "standup.ics", "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\nBEGIN:VEVENT\r\nUID:caldav-standup\r\nSUMMARY:CalDAV Standup\r\nDTSTART:\(stamp(10))\r\nDTEND:\(stamp(11))\r\nRRULE:FREQ=WEEKLY\r\nLOCATION:Room 4\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
            server.put("work", "review.ics", "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\nBEGIN:VEVENT\r\nUID:caldav-review\r\nSUMMARY:Code Review\r\nDTSTART:\(stamp(15))\r\nDURATION:PT30M\r\nRRULE:FREQ=DAILY;COUNT=10\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
            server.put("tasks", "seed.ics", "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\nBEGIN:VTODO\r\nUID:seed-1\r\nSUMMARY:From CalDAV\r\nDESCRIPTION:☐ first step\r\nSTATUS:NEEDS-ACTION\r\nX-OTHER-APP:keep me\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\nEND:VTODO\r\nEND:VCALENDAR\r\n")
            TaskSyncCoordinator.memoryCalDAV = server
            // `-taskSyncFakeCalDAVNoPassword YES`: its account "Test Cloud" is there already, without a password on
            // this device (as one added on another device): its page asks for it (Enter Password).
            if UserDefaults.standard.bool(forKey: "taskSyncFakeCalDAVNoPassword") {
                var accounts = settings.accounts
                accounts.accounts["fake-caldav"] = SyncAccount(
                    id: "fake-caldav", kind: .caldav, name: "Test Cloud",
                    serverURL: URL(string: "https://caldav.test" + MemoryCalDAVServer.home), username: "test", changedAt: Date()
                )
                settings.setAccounts(accounts)
            }
            environment.makeCalDAVTransport = { server.session(username: $0, password: $1) }
        }
        return environment
    }
    #endif
}

#if DEBUG
extension TaskSyncCoordinator {
    /// The Reminders in memory of a `-taskSyncFake` run (the Mac's debug driver changes them).
    @MainActor static var memoryBackend: MemoryReminderBackend?
    /// The CalDAV server in memory of a `-taskSyncFakeCalDAV` run.
    @MainActor static var memoryCalDAV: MemoryCalDAVServer?
}
#endif
