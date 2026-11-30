import Foundation
import Observation
import SwiftData

// MARK: - The reminders imported before

/// The reminders the import has made to-dos of (their `calendarItemExternalIdentifier`, or the local identifier while
/// there is none), so that one whose to-do was deleted in Porridge does not come back with the next import, on this
/// device or another. Kept in iCloud key-value storage (key `remindersImported`, with a copy in this device's settings)
/// and merged with what other devices wrote; at most `limit` identifiers, the oldest go first. Test runs keep it in
/// memory only, never in the real storage.
@MainActor
final class ImportedReminders {
    static let shared = ImportedReminders(
        defaults: ReminderImporter.isHardDisabled ? nil : .standard,
        cloud: ReminderImporter.isHardDisabled ? nil : CloudKeyValue.store
    )
    static let storageKey = "remindersImported"
    /// About 45 bytes each: some 90 KB of the 1 MB of key-value storage at most.
    static let limit = 2000

    private(set) var ids: [String] = []
    private var lookup: Set<String> = []

    private let defaults: UserDefaults?
    private let cloud: NSUbiquitousKeyValueStore?
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults? = nil, cloud: NSUbiquitousKeyValueStore? = nil) {
        self.defaults = defaults
        self.cloud = cloud
        set(Self.decode(defaults?.array(forKey: Self.storageKey)))
        if let cloud {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.followCloud() }
            }
            cloud.synchronize()
            followCloud()
        }
    }

    func contains(_ id: String) -> Bool { lookup.contains(id) }

    /// Adds identifiers (after the ones known).
    func remember(_ new: [String]) {
        let merged = Self.merged(ids, new)
        guard merged != ids else { return }
        set(merged)
        save()
    }

    /// Takes on another device's list (what `followCloud` does; tests hand it over themselves).
    func receive(_ other: [String]) {
        remember(other)
    }

    /// `a`, then what only `b` has; the newest `limit`.
    static func merged(_ a: [String], _ b: [String]) -> [String] {
        var seen = Set(a)
        var all = a
        for id in b where !id.isEmpty && !seen.contains(id) {
            seen.insert(id)
            all.append(id)
        }
        return all.count > limit ? Array(all.suffix(limit)) : all
    }

    private func set(_ list: [String]) {
        ids = list
        lookup = Set(list)
    }

    private static func decode(_ value: [Any]?) -> [String] {
        (value ?? []).compactMap { $0 as? String }
    }

    private func save() {
        defaults?.set(ids, forKey: Self.storageKey)
        cloud?.set(ids, forKey: Self.storageKey)
    }

    private func followCloud() {
        receive(Self.decode(cloud?.array(forKey: Self.storageKey)))
    }
}

// MARK: - The mark of an imported to-do

extension Note {
    /// The reminder an imported to-do was made from (its `calendarItemExternalIdentifier`), kept in
    /// `todoSuggestionsRaw` under `@fromReminder` (no field of its own). The import skips a reminder an entry names.
    var fromReminder: String? {
        get {
            guard let raw = todoSuggestionsRaw, raw.contains(ReminderImport.fromKey) else { return nil }
            return TodoSuggestions.states(raw)[ReminderImport.fromKey]
        }
        set {
            guard fromReminder != newValue else { return }
            let wasNil = todoSuggestionsRaw == nil
            var all = TodoSuggestions.states(todoSuggestionsRaw)
            all[ReminderImport.fromKey] = newValue
            // No summary suggestions count as offered.
            if newValue != nil, wasNil { all[InboxSnooze.unofferedKey] = "1" }
            todoSuggestionsRaw = all.isEmpty ? nil : TodoSuggestions.encode(all)
        }
    }
}

// MARK: - One import

/// One import from Reminders (the button in Settings › General): every open reminder of every list that Porridge does
/// not have yet becomes a to-do in the Inbox. Reads Reminders only, never writes into it.
@MainActor
final class ReminderImport {
    nonisolated static let fromKey = "@fromReminder"
    /// To-dos made between two saves (and a look at the screen).
    static let batch = 50

    let store: ReminderStore
    let memory: ImportedReminders

    init(store: ReminderStore, memory: ImportedReminders) {
        self.store = store
        self.memory = memory
    }

    /// The reminders Porridge has: those an entry names (`@reminder` of the former sync or `@fromReminder` of an
    /// import, done, in a bowl or in Recently Deleted alike) and those imported before (`ImportedReminders`).
    static func known(notes: [Note], memory: ImportedReminders) -> (Set<String>) -> Bool {
        var named = Set<String>()
        for note in notes {
            if let link = note.reminderLink, !link.isEmpty { named.insert(link) }
            if let from = note.fromReminder, !from.isEmpty { named.insert(from) }
        }
        return { ids in ids.contains { named.contains($0) || memory.contains($0) } }
    }

    /// What an import brings, oldest first: open reminders without an entry's link (`porridge://entry/…`: made by
    /// Porridge's former sync or brought in by it) that Porridge does not have.
    static func pending(_ reminders: [ReminderItem], notes: [Note], memory: ImportedReminders) -> [ReminderItem] {
        let isKnown = known(notes: notes, memory: memory)
        var seen = Set<String>()
        return reminders
            .filter { item in
                guard !item.isDone, ReminderMapping.noteID(from: item.url) == nil else { return false }
                let ids = Set([item.stableID, item.localID] + (item.externalID.map { [$0] } ?? []))
                guard !isKnown(ids), !seen.contains(item.stableID) else { return false }
                seen.insert(item.stableID)
                return true
            }
            .sorted { ($0.created ?? .distantPast, $0.localID) < ($1.created ?? .distantPast, $1.localID) }
    }

    /// Reads Reminders (access must be there) and works out what an import brings.
    func pending(context: ModelContext) async -> [ReminderItem] {
        let reminders = await store.openReminders()
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        return Self.pending(reminders, notes: notes, memory: memory)
    }

    /// Makes the to-dos, in batches with a save each; `progress` hears how many are made. Looks again first at what
    /// Porridge has (the other device's import may have come in since). Returns how many were made.
    @discardableResult
    func run(_ items: [ReminderItem], context: ModelContext, now: Date = Date(), progress: (Int) -> Void = { _ in }) async -> Int {
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let items = Self.pending(items, notes: notes, memory: memory)
        var made = 0
        for start in stride(from: 0, to: items.count, by: Self.batch) {
            let chunk = items[start..<min(start + Self.batch, items.count)]
            for item in chunk {
                context.insert(Self.makeTodo(from: item, now: now))
            }
            memory.remember(chunk.map(\.stableID))
            try? context.save()
            made += chunk.count
            progress(made)
            await Task.yield()
        }
        return made
    }

    /// A new to-do of a reminder (not inserted yet): an ordinary entry as the app makes a to-do (channel note, open, in
    /// the Inbox), with the reminder's title, notes (checklist lines become subtasks; a web address the reminder had
    /// is kept at the end), due day and simple repeat rule, created when the reminder was. It gets no suggestions and
    /// `@fromReminder`.
    static func makeTodo(id: UUID = UUID(), from item: ReminderItem, now: Date = Date()) -> Note {
        let note = Note()
        note.id = id
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        note.title = title.isEmpty ? String(localized: "To-do") : title
        note.titleIsCustom = true
        var text = ReminderMapping.text(fromNotes: item.notes).trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = item.url, ReminderMapping.noteID(from: url) == nil {
            text += (text.isEmpty ? "" : "\n\n") + url.absoluteString
        }
        note.text = text
        note.source = .note
        note.todoState = .open
        note.todoDueDay = ReminderMapping.dueDay(from: item.due)
        note.createdAt = min(item.created ?? now, now)
        note.updatedAt = now
        note.fromReminder = item.stableID
        if note.todoDueDay != nil, let rule = item.repeatRule { note.todoRepeat = rule }
        return note
    }
}

// MARK: - The button

/// "Import from Reminders" in Settings › General (iPhone, iPad, Mac): asks for access, reads every open reminder and
/// makes to-dos in the Inbox of those Porridge does not have (`ReminderImport`). A run at a time; more than
/// `confirmAbove` asks first. Never in a test run (test data, an empty store, unit and UI tests): there the button is
/// off and the real Reminders are never read.
@MainActor
@Observable
final class ReminderImporter {
    static let shared = ReminderImporter()
    /// How the last run on this device ended: the number of to-dos it made (0: nothing new).
    static let lastCountKey = "remindersImportLastCount"
    /// More reminders than this are imported only after "Import N Reminders?".
    static let confirmAbove = 200

    /// Test runs never read the real Reminders: test data, an empty store, unit tests, and (Debug) UI tests, which
    /// start the app with settings as launch arguments (`-onboardingDone`).
    nonisolated static let isHardDisabled: Bool = {
        if DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-onboardingDone") { return true }
        #endif
        return false
    }()

    enum Status: Equatable {
        /// Ready; the footnote tells how the last run went.
        case idle
        /// A test run.
        case unavailable
        case reading
        case importing(done: Int, total: Int)
        case denied
        /// The notes could not be opened: nothing is imported.
        case storeUnavailable
    }

    /// What `prepare` found.
    enum Prepared: Equatable {
        case started
        /// Many: "Import N Reminders?" first (`confirm`, `cancel`).
        case confirm(Int)
        case stopped
    }

    private(set) var status: Status
    /// How the last run here ended (`lastCountKey`); nil before the first.
    private(set) var lastCount: Int?

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private let store = EventKitReminderStore()
    @ObservationIgnored private var waiting: [ReminderItem] = []

    private init() {
        status = Self.isHardDisabled ? .unavailable : .idle
        if !Self.isHardDisabled, UserDefaults.standard.object(forKey: Self.lastCountKey) != nil {
            lastCount = UserDefaults.standard.integer(forKey: Self.lastCountKey)
        }
    }

    /// At launch (both apps): the store the to-dos go into.
    func attach(_ container: ModelContainer) {
        self.container = container
    }

    var isRunning: Bool {
        switch status {
        case .reading, .importing: true
        default: false
        }
    }

    var canImport: Bool { !isRunning && status != .unavailable }

    /// The button: access, then what Reminders has that Porridge has not; up to `confirmAbove` are imported right
    /// away, more wait for `confirm`.
    @discardableResult
    func prepare() async -> Prepared {
        guard canImport, let container else { return .stopped }
        waiting = []
        guard AppContainer.storeError == nil else {
            status = .storeUnavailable
            return .stopped
        }
        status = .reading
        if store.access != .granted {
            guard await store.requestAccess() else {
                status = .denied
                return .stopped
            }
        }
        let engine = ReminderImport(store: store, memory: .shared)
        let items = await engine.pending(context: container.mainContext)
        if items.count > Self.confirmAbove {
            waiting = items
            status = .idle
            return .confirm(items.count)
        }
        await run(items)
        return .started
    }

    /// "Import" after "Import N Reminders?".
    func confirm() async {
        let items = waiting
        waiting = []
        guard canImport, !items.isEmpty else { return }
        await run(items)
    }

    func cancel() {
        waiting = []
    }

    private func run(_ items: [ReminderItem]) async {
        guard let container else { return }
        status = .importing(done: 0, total: items.count)
        let engine = ReminderImport(store: store, memory: .shared)
        let made = await engine.run(items, context: container.mainContext) { [weak self] done in
            self?.status = .importing(done: done, total: items.count)
        }
        lastCount = made
        UserDefaults.standard.set(made, forKey: Self.lastCountKey)
        status = .idle
    }

    // MARK: Words

    /// The status under the button: how the last run went, the progress, or why it cannot run; nil before the first.
    var statusLine: String? {
        switch status {
        case .unavailable: return String(localized: "Not available in test runs.")
        case .reading: return String(localized: "Reading Reminders…")
        case .importing(let done, let total): return String(localized: "Importing \(done) of \(total)…")
        case .denied: return Self.deniedText
        case .storeUnavailable: return String(localized: "Your notes could not be opened, so nothing was imported.")
        case .idle:
            guard let lastCount else { return nil }
            switch lastCount {
            case 0: return String(localized: "Nothing new to import.")
            case 1: return String(localized: "Imported 1 to-do.")
            default: return String(localized: "Imported \(lastCount) to-dos.")
            }
        }
    }

    /// The status is an error (shown in red).
    var statusIsError: Bool { status == .denied || status == .storeUnavailable }

    static var deniedText: String {
        #if os(macOS)
        String(localized: "Porridge has no access to Reminders. Allow it in System Settings › Privacy & Security › Reminders.")
        #else
        String(localized: "Porridge has no access to Reminders. Allow it in Settings › Apps › Porridge.")
        #endif
    }

    /// The question before many.
    static func confirmTitle(_ count: Int) -> String { String(localized: "Import \(count) Reminders?") }
    static let confirmMessage = String(localized: "Each becomes a to-do in the Inbox. Nothing changes in Reminders.")
}
