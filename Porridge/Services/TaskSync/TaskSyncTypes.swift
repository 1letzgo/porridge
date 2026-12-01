import Foundation

// The to-do sync with lists of other apps (owner, 2026-12-01: "wir wollen todos wieder two way sync statt nur one way
// import. Aber in Settings festgelegen welche todo Liste in welche bowl geht, inkl inbox."). A to-do stays an ordinary
// entry (`Note`); a list of a provider (Apple's Reminders, a CalDAV server) is linked to a bowl or the Inbox in
// Settings, and its tasks and the bowl's open to-dos are kept alike in both directions. See DESIGN.md, "To-do sync".
// This file: the provider-neutral types and the protocols a provider implements.

// MARK: - Accounts

/// Where lists and calendars come from.
enum AccountKind: String, Codable, Sendable, CaseIterable {
    /// Apple's Reminders and Calendar through EventKit, with every account the system has (iCloud, CalDAV and
    /// Exchange accounts added in the system's settings). One per device, id `SyncAccount.appleID`.
    case apple
    /// A CalDAV server added in Porridge (URL, user name, app password in the keychain).
    case caldav
}

/// An account as Settings lists it, without its secret (that lives in the keychain, `TaskSecrets`). Synced through
/// iCloud key-value storage (`SyncAccountStore`), merged account by account; a removed one stays as a tombstone.
struct SyncAccount: Codable, Hashable, Identifiable, Sendable {
    static let appleID = "apple"

    var id: String
    var kind: AccountKind
    /// "Reminders", "Nextcloud", "Fastmail"…
    var name: String
    /// CalDAV: the address the user typed (or the principal found from it).
    var serverURL: URL?
    var username: String?
    var changedAt: Date
    /// Removed: a tombstone, so that another device does not bring it back.
    var isRemoved = false

    static func apple(now: Date = Date(timeIntervalSince1970: 0)) -> SyncAccount {
        SyncAccount(id: appleID, kind: .apple, name: "Reminders", changedAt: now)
    }
}

// MARK: - Fields of a task

/// When a task is due: a day ("yyyy-MM-dd", as `Todos.dueKey`), or a day with a wall clock time (floating: the same
/// time wherever the device is; a to-do's reminder, `TodoReminder`).
enum TaskDue: Codable, Hashable, Sendable {
    case day(String)
    case dayTime(day: String, hour: Int, minute: Int)

    var day: String {
        switch self {
        case .day(let day), .dayTime(let day, _, _): day
        }
    }

    /// Only the day (for a provider without times).
    var dayOnly: TaskDue { .day(day) }
}

/// A task's repeat rule as the provider has it.
enum RemoteRepeat: Codable, Hashable, Sendable {
    /// A rule a to-do can have (`TodoRepeat.raw`: "week:2", "month:1:31").
    case simple(String)
    /// Any other rule (chosen weekdays, an end, …) as RRULE text: never taken over, never written.
    case unmapped(String)

    var todoRepeat: TodoRepeat? {
        if case .simple(let raw) = self { return TodoRepeat(raw: raw) }
        return nil
    }
}

/// What a to-do and a task have in common, in one normalized form (`TaskFields.init` normalizes), so that the same
/// to-do read from Porridge and from a provider compares equal however each side writes it: the title trimmed, the
/// notes as Porridge's Markdown with "- [ ]" / "- [x]" subtasks (`TaskNotes.canonical`), the priority as a
/// `TodoPriority` raw value.
struct TaskFields: Codable, Hashable, Sendable {
    var title: String
    var notes: String
    var isDone: Bool
    var due: TaskDue?
    /// `TodoPriority.rawValue`; nil = none.
    var priority: String?
    var repeatRule: RemoteRepeat?

    init(title: String, notes: String = "", isDone: Bool = false, due: TaskDue? = nil, priority: String? = nil,
         repeatRule: RemoteRepeat? = nil) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = TaskNotes.canonical(notes)
        self.isDone = isDone
        self.due = due.flatMap { Todos.isDueKey($0.day) ? $0 : nil }
        self.priority = priority.flatMap { TodoPriority(rawValue: $0)?.rawValue }
        self.repeatRule = repeatRule
    }

    /// As a provider with these capabilities can keep it: what it cannot hold is left out, so that it is neither
    /// compared nor taken from it.
    func projected(_ capabilities: TaskCapabilities) -> TaskFields {
        var copy = self
        if !capabilities.contains(.dueTime) { copy.due = due?.dayOnly }
        if !capabilities.contains(.priority) { copy.priority = nil }
        if !capabilities.contains(.recurrence) { copy.repeatRule = nil }
        return copy
    }
}

/// What a provider can keep of a task.
struct TaskCapabilities: OptionSet, Hashable, Sendable {
    let rawValue: Int
    /// A due date with a time of day.
    static let dueTime = TaskCapabilities(rawValue: 1 << 0)
    static let priority = TaskCapabilities(rawValue: 1 << 1)
    /// Repeat rules (read; Porridge never writes one, `TaskSyncPlanner`).
    static let recurrence = TaskCapabilities(rawValue: 1 << 2)
    /// The provider takes the id of a new task from Porridge, so that two devices making it make one
    /// (CalDAV: the UID and `If-None-Match: *`).
    static let clientChosenID = TaskCapabilities(rawValue: 1 << 3)
    /// The task keeps which entry it belongs to (`RemoteTask.porridgeID`; EventKit: the URL).
    static let entryMark = TaskCapabilities(rawValue: 1 << 4)
}

// MARK: - Lists and tasks

/// A list of tasks of an account.
struct RemoteList: Codable, Hashable, Identifiable, Sendable {
    var accountID: String
    var id: String
    var title: String
    /// "#1BADF8".
    var colorHex: String?
    var isWritable: Bool = true
    /// The account the list is in, as the system names it ("iCloud", "Exchange").
    var sourceTitle: String?
}

/// A task as the provider has it.
struct RemoteTask: Codable, Hashable, Sendable {
    /// The provider's id, the same on every device (EventKit: `calendarItemExternalIdentifier`).
    var id: String
    /// Other ids the task is known by (EventKit: the device's `calendarItemIdentifier`): an old `@fromReminder` may
    /// name one of them.
    var aliases: [String] = []
    var listID: String
    /// The version as the provider tells it (CalDAV `getetag`); nil where there is none.
    var etag: String?
    var fields: TaskFields
    /// The entry it belongs to, as the provider keeps it (EventKit: the URL `porridge://entry/<UUID>`).
    var porridgeID: UUID?
    var createdAt: Date?

    var allIDs: [String] { [id] + aliases }
}

/// What Porridge writes into a task: its fields and the entry it belongs to.
struct TaskWrite: Hashable, Sendable {
    var fields: TaskFields
    var porridgeID: UUID
}

/// Where the last reading of a list stopped (a CalDAV sync token); `.none` reads it whole.
enum SyncCursor: Codable, Hashable, Sendable {
    case none
    case token(String)
}

/// What changed in a list since a cursor.
struct TaskChanges: Hashable, Sendable {
    /// The tasks changed or new since the cursor; with `isComplete` every task of the list.
    var tasks: [RemoteTask]
    /// Tasks deleted since the cursor (only from a provider that reports them; a complete reading needs none).
    var deletedIDs: Set<String> = []
    var cursor: SyncCursor = .none
    /// Every task of the list is in `tasks`: one that is linked and missing was deleted.
    var isComplete: Bool
}

enum TaskProviderError: Error, Equatable {
    /// No access, a password that is wrong or a token gone: never a reason to delete anything.
    case unauthorized
    /// The list is not there (deleted, or the account gone): its tasks are not deleted in Porridge for that.
    case listGone
    /// The task is not there.
    case notFound
    /// The task changed since it was read (`ifMatch` did not match).
    case conflict
    case offline
    case server(Int)
}

/// A provider of task lists: Apple's Reminders (`EventKitTaskProvider`), later a CalDAV server. Everything is
/// asynchronous and may throw `TaskProviderError`; the sync (`TaskSyncRun`) never reads an error as a deletion.
@MainActor
protocol TaskProvider: AnyObject {
    var accountID: String { get }
    var capabilities: TaskCapabilities { get }
    /// The writable lists of the account.
    func lists() async throws -> [RemoteList]
    /// What changed in a list since `cursor` (`.none`: all of it).
    func changes(in list: String, since cursor: SyncCursor) async throws -> TaskChanges
    /// A task by its id, wherever it is in the account (also in a list that is not synced); nil: there is none.
    func find(_ id: String) async throws -> RemoteTask?
    /// A new task; where the provider takes ids from Porridge (`clientChosenID`), a second call for the same entry
    /// returns the task already made.
    func create(_ write: TaskWrite, in list: String) async throws -> RemoteTask
    /// Writes the fields (and the entry's mark). `ifMatch`: only while the task is at that version.
    func update(_ id: String, in list: String, _ write: TaskWrite, ifMatch etag: String?) async throws -> RemoteTask
    func delete(_ id: String, in list: String, ifMatch etag: String?) async throws
    /// Moves a task into another list of the account.
    func move(_ id: String, from list: String, to target: String, _ write: TaskWrite) async throws -> RemoteTask
}

// MARK: - Calendars

/// A calendar of an account, as Settings will list it.
struct RemoteCalendar: Codable, Hashable, Identifiable, Sendable {
    var accountID: String
    var id: String
    var title: String
    var colorHex: String?
    var isWritable: Bool
    var sourceTitle: String?
}

/// A provider of calendars (EventKit today through `CalendarAccess`; a CalDAV server later). Appointments are the
/// app's `CalendarAppointment`, so Today, the widget, the bowls and `AppointmentLinks` stay as they are: a provider
/// other than EventKit keeps `seriesID` the iCalendar UID, which EventKit's `calendarItemExternalIdentifier` is for a
/// CalDAV calendar, so one calendar read both ways gives the same keys.
@MainActor
protocol CalendarProvider: AnyObject {
    var accountID: String { get }
    func calendars() async throws -> [RemoteCalendar]
    func appointments(in calendars: [String], from start: Date, to end: Date) async throws -> [CalendarAppointment]
    /// Whether `add` can write (Add All to Calendar).
    var canAdd: Bool { get }
    /// Adds appointments, all or none; only after the user's confirmation (Add All to Calendar).
    func add(_ events: [EventSuggestion], to calendar: String) async throws
}
