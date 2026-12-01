import EventKit
import Foundation

// Apple's Reminders as a provider of the to-do sync: every list the system has (iCloud, and CalDAV or Exchange
// accounts added in the system's settings), read and written through EventKit. Behind `ReminderBackend`, so that the
// tests use a stand-in and never the real Reminders; nothing creates this provider at runtime yet.

/// Whether Porridge may read and write Reminders.
enum ReminderAccess: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
}

/// A list of Reminders.
struct ReminderListInfo: Hashable, Sendable {
    var id: String
    var title: String
    var colorHex: String?
    var isWritable: Bool
    var sourceTitle: String?
}

/// A reminder as the sync reads and writes it.
struct ReminderRecord: Hashable, Sendable {
    /// `calendarItemIdentifier` (this device); empty for one not saved yet.
    var localID: String = ""
    /// `calendarItemExternalIdentifier`: the same on every device (may be missing until it was saved).
    var externalID: String?
    var listID: String
    var title: String
    var notes: String = ""
    var isDone = false
    var due: DateComponents?
    /// 0 none, 1–9 (`TaskPriorityNumber`).
    var priority = 0
    var url: URL?
    var created: Date?
    var modified: Date?
    /// Its repeat rules as RRULE text (EventKit's rules, read); empty: none.
    var rules: [String] = []

    var stableID: String { externalID.flatMap { $0.isEmpty ? nil : $0 } ?? localID }
}

/// Reminders behind a protocol: EventKit (`EventKitReminderBackend`) or a stand-in in the tests.
@MainActor
protocol ReminderBackend: AnyObject {
    var access: ReminderAccess { get }
    func lists() -> [ReminderListInfo]
    /// Every reminder of a list, done ones too.
    func reminders(inList id: String) async -> [ReminderRecord]
    /// A reminder by its external or local id; nil: none.
    func reminder(withID id: String) -> ReminderRecord?
    /// Saves a new one (`localID` empty) or changes one: title, notes, done, due, priority, URL, list; `clearRules`
    /// takes its repeat rules away (Porridge never writes one). Returns it as saved.
    func save(_ record: ReminderRecord, clearRules: Bool) throws -> ReminderRecord
    func remove(id: String) throws
}

@MainActor
final class EventKitTaskProvider: TaskProvider {
    let accountID = SyncAccount.appleID
    let capabilities: TaskCapabilities = [.dueTime, .priority, .recurrence, .entryMark]
    let backend: ReminderBackend
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    init(backend: ReminderBackend) {
        self.backend = backend
    }

    private func checkAccess() throws {
        guard backend.access == .granted else { throw TaskProviderError.unauthorized }
    }

    func lists() async throws -> [RemoteList] {
        try checkAccess()
        return backend.lists().filter(\.isWritable).map {
            RemoteList(accountID: accountID, id: $0.id, title: $0.title, colorHex: $0.colorHex, isWritable: $0.isWritable, sourceTitle: $0.sourceTitle)
        }
    }

    /// Reminders has no changes since a point: every reading is whole.
    func changes(in list: String, since cursor: SyncCursor) async throws -> TaskChanges {
        try checkAccess()
        guard backend.lists().contains(where: { $0.id == list }) else { throw TaskProviderError.listGone }
        let tasks = await backend.reminders(inList: list).map(Self.task)
        return TaskChanges(tasks: tasks, cursor: .none, isComplete: true)
    }

    func find(_ id: String) async throws -> RemoteTask? {
        try checkAccess()
        return backend.reminder(withID: id).map(Self.task)
    }

    func create(_ write: TaskWrite, in list: String) async throws -> RemoteTask {
        try checkAccess()
        guard backend.lists().contains(where: { $0.id == list }) else { throw TaskProviderError.listGone }
        let record = Self.record(write, into: ReminderRecord(listID: list, title: ""), calendar: calendar)
        return try Self.task(saving(record, clearRules: false))
    }

    func update(_ id: String, in list: String, _ write: TaskWrite, ifMatch etag: String?) async throws -> RemoteTask {
        try checkAccess()
        guard let current = backend.reminder(withID: id) else { throw TaskProviderError.notFound }
        if let etag, Self.etag(current) != etag { throw TaskProviderError.conflict }
        let record = Self.record(write, into: current, calendar: calendar)
        return try Self.task(saving(record, clearRules: write.fields.repeatRule == nil && !current.rules.isEmpty))
    }

    func delete(_ id: String, in list: String, ifMatch etag: String?) async throws {
        try checkAccess()
        guard let current = backend.reminder(withID: id) else { throw TaskProviderError.notFound }
        if let etag, Self.etag(current) != etag { throw TaskProviderError.conflict }
        do {
            try backend.remove(id: id)
        } catch {
            throw TaskProviderError.server(0)
        }
    }

    func move(_ id: String, from list: String, to target: String, _ write: TaskWrite) async throws -> RemoteTask {
        try checkAccess()
        guard let current = backend.reminder(withID: id) else { throw TaskProviderError.notFound }
        guard backend.lists().contains(where: { $0.id == target }) else { throw TaskProviderError.listGone }
        var record = Self.record(write, into: current, calendar: calendar)
        record.listID = target
        return try Self.task(saving(record, clearRules: write.fields.repeatRule == nil && !current.rules.isEmpty))
    }

    private func saving(_ record: ReminderRecord, clearRules: Bool) throws -> ReminderRecord {
        do {
            return try backend.save(record, clearRules: clearRules)
        } catch let error as TaskProviderError {
            throw error
        } catch {
            throw TaskProviderError.server(0)
        }
    }

    // MARK: Mapping

    /// The version of a reminder: when it was last changed.
    static func etag(_ record: ReminderRecord) -> String? {
        record.modified.map { String(Int64(($0.timeIntervalSince1970 * 1000).rounded())) }
    }

    /// A reminder as a task: the notes with their ☐/☑ lines as subtasks and a web address of the reminder kept at the
    /// end of the text, the due date with its time, the priority, a repeat rule, the entry its URL names.
    static func task(_ record: ReminderRecord) -> RemoteTask {
        var notes = TaskNotes.markdown(fromPlainNotes: record.notes)
        let entry = ReminderMapping.noteID(from: record.url)
        if let url = record.url, entry == nil, !notes.contains(url.absoluteString) {
            notes += (notes.isEmpty ? "" : "\n\n") + url.absoluteString
        }
        let due = dueOf(record.due)
        var repeatRule: RemoteRepeat?
        if record.rules.count == 1, let rule = record.rules.first {
            repeatRule = TaskRRule.read(rule, due: due?.day)
        } else if !record.rules.isEmpty {
            repeatRule = .unmapped(record.rules.joined(separator: "\n"))
        }
        let fields = TaskFields(title: record.title, notes: notes, isDone: record.isDone, due: due,
                                priority: TaskPriorityNumber.priority(record.priority), repeatRule: repeatRule)
        return RemoteTask(id: record.stableID, aliases: record.localID.isEmpty || record.localID == record.stableID ? [] : [record.localID],
                          listID: record.listID, etag: etag(record), fields: fields, porridgeID: entry, createdAt: record.created)
    }

    /// A due date as the sync has it: a day, or a day with a time when the reminder has one.
    static func dueOf(_ components: DateComponents?) -> TaskDue? {
        guard let day = ReminderMapping.dueDay(from: components) else { return nil }
        if let hour = components?.hour, let minute = components?.minute {
            return .dayTime(day: day, hour: hour, minute: minute)
        }
        return .day(day)
    }

    /// Components of a due date: floating (no time zone), as Reminders keeps a due date.
    static func components(_ due: TaskDue?, calendar: Calendar) -> DateComponents? {
        guard let due, let day = TodoRepeat.Day(due.day) else { return nil }
        var components = DateComponents(calendar: Calendar(identifier: .gregorian), year: day.year, month: day.month, day: day.day)
        if case .dayTime(_, let hour, let minute) = due {
            components.hour = hour
            components.minute = minute
        }
        return components
    }

    /// The write put into a reminder: everything Porridge keeps of it, the entry's link as URL.
    static func record(_ write: TaskWrite, into record: ReminderRecord, calendar: Calendar) -> ReminderRecord {
        var result = record
        let fields = write.fields
        result.title = fields.title
        result.notes = TaskNotes.plainNotes(fields.notes)
        result.isDone = fields.isDone
        result.due = components(fields.due, calendar: calendar)
        result.priority = TaskPriorityNumber.number(fields.priority)
        result.url = ReminderMapping.url(for: write.porridgeID)
        return result
    }
}

// MARK: - EventKit

/// Reminders through EventKit. Created only where the sync runs for real (not yet): tests use a stand-in.
@MainActor
final class EventKitReminderBackend: ReminderBackend {
    private var store: EKEventStore

    init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    /// The store whose `EKEventStoreChanged` tells that Reminders changed.
    var eventStore: EKEventStore { store }

    /// Asks for full access to Reminders (only when a list is first chosen in Settings); a fresh store afterwards, as
    /// one made before access may not see the lists.
    func requestAccess() async -> Bool {
        let granted = (try? await store.requestFullAccessToReminders()) ?? false
        if granted { store = EKEventStore() }
        return granted
    }

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func lists() -> [ReminderListInfo] {
        store.calendars(for: .reminder).map {
            ReminderListInfo(id: $0.calendarIdentifier, title: $0.title, colorHex: CalendarAccess.colorHex($0.cgColor),
                             isWritable: $0.allowsContentModifications && $0.type != .subscription, sourceTitle: $0.source?.title)
        }
    }

    func reminders(inList id: String) async -> [ReminderRecord] {
        guard let list = store.calendar(withIdentifier: id) else { return [] }
        let predicate = store.predicateForReminders(in: [list])
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(EventKitReminderBackend.record))
            }
        }
    }

    func reminder(withID id: String) -> ReminderRecord? {
        item(id).map(Self.record)
    }

    private func item(_ id: String) -> EKReminder? {
        if let local = store.calendarItem(withIdentifier: id) as? EKReminder { return local }
        return store.calendarItems(withExternalIdentifier: id).compactMap { $0 as? EKReminder }
            .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }.first
    }

    func save(_ record: ReminderRecord, clearRules: Bool) throws -> ReminderRecord {
        let reminder: EKReminder
        if record.localID.isEmpty {
            reminder = EKReminder(eventStore: store)
        } else if let found = item(record.localID) ?? record.externalID.flatMap(item) {
            reminder = found
        } else {
            throw TaskProviderError.notFound
        }
        guard let list = store.calendar(withIdentifier: record.listID) else { throw TaskProviderError.listGone }
        reminder.calendar = list
        reminder.title = record.title
        reminder.notes = record.notes.isEmpty ? nil : record.notes
        reminder.isCompleted = record.isDone
        reminder.dueDateComponents = record.due
        reminder.priority = record.priority
        reminder.url = record.url
        if clearRules, let rules = reminder.recurrenceRules {
            for rule in rules { reminder.removeRecurrenceRule(rule) }
        }
        try store.save(reminder, commit: true)
        return Self.record(reminder)
    }

    func remove(id: String) throws {
        guard let reminder = item(id) else { throw TaskProviderError.notFound }
        try store.remove(reminder, commit: true)
    }

    nonisolated static func record(_ reminder: EKReminder) -> ReminderRecord {
        ReminderRecord(
            localID: reminder.calendarItemIdentifier,
            externalID: reminder.calendarItemExternalIdentifier,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            title: reminder.title ?? "",
            notes: reminder.notes ?? "",
            isDone: reminder.isCompleted,
            due: reminder.dueDateComponents,
            priority: reminder.priority,
            url: reminder.url,
            created: reminder.creationDate,
            modified: reminder.lastModifiedDate,
            rules: (reminder.recurrenceRules ?? []).map(rrule)
        )
    }

    /// An EventKit rule as RRULE text (only the parts `TaskRRule` reads; anything more makes it unmapped).
    nonisolated static func rrule(_ rule: EKRecurrenceRule) -> String {
        let freq = switch rule.frequency {
        case .daily: "DAILY"
        case .weekly: "WEEKLY"
        case .monthly: "MONTHLY"
        case .yearly: "YEARLY"
        @unknown default: "UNKNOWN"
        }
        var text = "FREQ=\(freq);INTERVAL=\(rule.interval)"
        if let days = rule.daysOfTheWeek, !days.isEmpty { text += ";BYDAY=" + days.map { String($0.dayOfTheWeek.rawValue) }.joined(separator: ",") }
        if let days = rule.daysOfTheMonth, !days.isEmpty { text += ";BYMONTHDAY=" + days.map(\.stringValue).joined(separator: ",") }
        if let months = rule.monthsOfTheYear, !months.isEmpty { text += ";BYMONTH=" + months.map(\.stringValue).joined(separator: ",") }
        if rule.daysOfTheYear?.isEmpty == false || rule.weeksOfTheYear?.isEmpty == false || rule.setPositions?.isEmpty == false {
            text += ";X-MORE=1"
        }
        if let end = rule.recurrenceEnd {
            text += end.occurrenceCount > 0 ? ";COUNT=\(end.occurrenceCount)" : ";UNTIL=1"
        }
        return text
    }
}
