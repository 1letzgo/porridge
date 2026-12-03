import Foundation
import SwiftData
import UserNotifications
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The reminder of a to-do (owner, 2026-11-28, "Baue es ein!"): a wall clock time on its due day, stored as the
/// mark `@remind` ("yyyy-MM-dd'T'HH:mm", floating local time: the same 3:00 PM in any time zone). The reminder
/// is always on the to-do's due day: setting one without a due day (or on another day) makes that day the due day,
/// moving the due day moves it along with the same time, clearing the due day clears it (`Todos.setDue`), and a
/// repeating to-do takes it to its next due day (`Todos.rollOver`). No calendar event, nothing in Reminders.
struct TodoReminder: Hashable, Sendable {
    /// "yyyy-MM-dd", as `Todos.dueKey`.
    var day: String
    var hour: Int
    var minute: Int

    init(day: String, hour: Int, minute: Int) {
        self.day = day
        self.hour = max(0, min(hour, 23))
        self.minute = max(0, min(minute, 59))
    }

    /// The stored form; nil for anything that is not "yyyy-MM-dd'T'HH:mm" with a real day and time.
    init?(_ raw: String?) {
        guard let raw, raw.count == 16 else { return nil }
        let parts = raw.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count == 2, Todos.isDueKey(String(parts[0])) else { return nil }
        let time = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard time.count == 2, time.allSatisfy({ $0.count == 2 }), let hour = Int(time[0]), let minute = Int(time[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        self.init(day: String(parts[0]), hour: hour, minute: minute)
    }

    /// The wall clock time of `date` in `calendar`'s zone, on its day.
    init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        self.init(day: Todos.dueKey(date, calendar: calendar), hour: c.hour ?? 9, minute: c.minute ?? 0)
    }

    var raw: String { day + "T" + String(format: "%02d:%02d", hour, minute) }

    /// The same time on another day.
    func on(day: String) -> TodoReminder { TodoReminder(day: day, hour: hour, minute: minute) }

    /// The moment it rings in `calendar`'s zone. A time that does not exist that day (the hour skipped when summer
    /// time begins) is the first one after it, as the calendar reckons (2:30 → 3:30).
    func date(calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute))
    }

    /// "3:00 PM" / "15:00", in the device's way of writing times.
    func timeText(calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        var noon = calendar
        noon.timeZone = calendar.timeZone
        let at = noon.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
        return formatter.string(from: at)
    }
}

/// The rules of reminders, free of views and of the notification center: what rings when, which ones are planned,
/// and the words.
enum TodoReminders {
    /// Identifiers of the to-dos' notifications: "todo-<UUID of the entry>". (The reminders of version 1.0 used
    /// "remind-"; those are taken away at launch.)
    static let prefix = "todo-"
    static let category = "todo.reminder"
    static let doneAction = "todo.done"
    static let tomorrowAction = "todo.tomorrow"
    /// userInfo: the entry's UUID, and what the notification was planned from (`Plan.fingerprint`).
    static let noteKey = "note"
    static let fingerprintKey = "fingerprint"
    /// iOS keeps at most 64 planned notifications per app: the to-dos take the next 40, the meetings keep their 20
    /// (`MeetingNotifications.maximum`).
    static let limit = 40
    /// Settings › Calendars & To-dos › To-dos › "To-do Reminders" (on unless switched off, on this device). Off plans none;
    /// the times stay stored.
    static let enabledKey = "todoRemindersEnabled"
    /// The times the menus offer ("Remind Me" ▸ 9:00 AM …), on the reminder's day.
    static let presetTimes: [(hour: Int, minute: Int)] = [(9, 0), (12, 0), (15, 0), (18, 0), (20, 0)]

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static func identifier(_ id: UUID) -> String { prefix + id.uuidString }

    static func noteID(fromIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(prefix.count)))
    }

    /// The day a new reminder goes on: the due day, today when it has none or it is past.
    static func reminderDay(for note: Note, now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = Todos.dueKey(now, calendar: calendar)
        guard let due = note.todoDue, due > today else { return today }
        return due
    }

    /// "Remind Me" ▸ the times of `presetTimes` on the reminder's day that are still ahead.
    static func presets(for note: Note, now: Date = Date(), calendar: Calendar = .current) -> [TodoReminder] {
        let day = reminderDay(for: note, now: now, calendar: calendar)
        return presetTimes.map { TodoReminder(day: day, hour: $0.hour, minute: $0.minute) }
            .filter { ($0.date(calendar: calendar) ?? .distantPast) > now }
    }

    /// The custom time's first value: the reminder there is, else 9:00 on the reminder's day, or the next full hour
    /// when that is past.
    static func suggestedDate(for note: Note, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if let date = note.todoReminder?.date(calendar: calendar) { return date }
        let nine = TodoReminder(day: reminderDay(for: note, now: now, calendar: calendar), hour: 9, minute: 0)
        if let date = nine.date(calendar: calendar), date > now { return date }
        let hour = calendar.dateInterval(of: .hour, for: now)?.end ?? now.addingTimeInterval(3600)
        return hour
    }

    /// The due day with the time, as the chip and Details say it: "Tomorrow, 3:00 PM"; nil without a reminder.
    static func label(_ note: Note, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let reminder = note.todoReminder else { return nil }
        let time = reminder.timeText(calendar: calendar, locale: locale)
        guard let due = note.todoDue else { return time }
        return Todos.dueLabel(due, now: now, calendar: calendar, locale: locale) + ", " + time
    }

    /// The time in a list row: only while it is due today ("3:00 PM"); other days show the bell alone.
    static func rowTime(_ note: Note, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let reminder = note.todoReminder, !note.isDone, reminder.day == Todos.dueKey(now, calendar: calendar) else { return nil }
        return reminder.timeText(calendar: calendar, locale: locale)
    }

    /// "15:00" for the chat and the export, the same in every language.
    static func timeText24(_ reminder: TodoReminder) -> String { String(format: "%02d:%02d", reminder.hour, reminder.minute) }

    /// The to-do rings: open, not deleted, with a reminder.
    static func rings(_ note: Note) -> Bool {
        note.isTodo && !note.isDone && !note.isDeleted && note.todoReminder != nil
    }

    /// A copy of someone else's to-do in a bowl shared with me that I may only see (or do not know yet that I may
    /// edit): its reminder is the owner's, set for them, and I could neither tick it off nor move it from the
    /// notification. It does not ring here. Where I may edit the bowl it rings as any to-do of mine.
    @MainActor static func isSilenced(_ note: Note) -> Bool {
        note.shareCopyToken != nil && BowlSharing.shared.isReadOnly(note)
    }

    // MARK: Planning

    /// One notification as it is to be planned.
    struct Plan: Equatable, Sendable {
        var id: String
        var noteID: UUID
        var title: String
        var body: String
        /// Year, month, day, hour and minute in the device's zone (a `UNCalendarNotificationTrigger`).
        var components: DateComponents
        var fireDate: Date

        /// What the notification was made from: when it changes, it is planned again.
        var fingerprint: String {
            let c = components
            return [c.year, c.month, c.day, c.hour, c.minute].map { String($0 ?? -1) }.joined(separator: "-") + "|" + title + "|" + body
        }
    }

    /// The notifications that should be planned now: for every open, not deleted to-do whose reminder is still to
    /// come, the `limit` that ring first (then by entry, so the choice is stable). `bowlNames` maps a bowl's key to
    /// its name: the notification's text names the bowl, otherwise it says "To-do". `isSilenced`: to-dos that do not
    /// ring on this device (`isSilenced(_:)`).
    static func plans(for notes: [Note], bowlNames: [String: String] = [:], now: Date = Date(), calendar: Calendar = .current,
                      limit: Int = limit, isSilenced: (Note) -> Bool = { _ in false }) -> [Plan] {
        var result: [Plan] = []
        for note in notes where rings(note) && !isSilenced(note) {
            guard let reminder = note.todoReminder, let fire = reminder.date(calendar: calendar), fire > now else { continue }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let bowl = note.projectIDs.lazy.compactMap { bowlNames[$0] }.first
            result.append(Plan(
                id: identifier(note.id), noteID: note.id, title: note.displayTitle,
                body: bowl ?? String(localized: "To-do"), components: components, fireDate: fire
            ))
        }
        result.sort { $0.fireDate != $1.fireDate ? $0.fireDate < $1.fireDate : $0.id < $1.id }
        return Array(result.prefix(max(0, limit)))
    }

    /// What to change so that the planned notifications are `wanted`: those planned that are not wanted or changed
    /// go, those wanted that are not planned as they are come. Nothing else is touched.
    static func difference(wanted: [Plan], pending: [String: String]) -> (remove: [String], add: [Plan]) {
        let wantedByID = Dictionary(wanted.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let remove = pending.compactMap { id, fingerprint in wantedByID[id]?.fingerprint == fingerprint ? nil : id }.sorted()
        let add = wanted.filter { pending[$0.id] != $0.fingerprint }
        return (remove, add)
    }
}

extension Note {
    /// The reminder of a to-do (`TodoMark.remind`); nil for a note or without one.
    var todoReminder: TodoReminder? {
        isTodo ? TodoReminder(mark(.remind)) : nil
    }
}

@MainActor
extension Todos {
    /// Sets the reminder, or takes it away (nil). It goes on its own day, which becomes the due day. The first one
    /// set asks whether Porridge may notify (`TodoReminderScheduler.reminderWasSet`).
    static func setReminder(_ reminder: TodoReminder?, _ note: Note, in context: ModelContext, scheduler: TodoReminderScheduler? = nil) {
        guard note.isTodo, !BowlSharing.shared.isReadOnly(note) else { return }
        let (oldMarks, oldDue) = (note.todoSuggestionsRaw, note.todoDueDay)
        note.setMark(.remind, reminder?.raw)
        if let reminder, note.todoDue != reminder.day { note.todoDueDay = reminder.day }
        guard note.todoSuggestionsRaw != oldMarks || note.todoDueDay != oldDue else { return }
        note.updatedAt = Date()
        if note.modelContext != nil { try? context.save() }
        if reminder != nil { (scheduler ?? .shared).reminderWasSet() }
    }

    /// "Tomorrow" of a notification: due the day after the reminder's day (at least today: a reminder of 23:50 put
    /// off at 00:10 comes again today, not the day after), the reminder with it at the same time. Without a reminder
    /// tomorrow.
    static func remindTomorrow(_ note: Note, in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) {
        guard note.isTodo, !note.isDeleted, !BowlSharing.shared.isReadOnly(note) else { return }
        let key = tomorrowKey(after: note.todoReminder?.day, now: now, calendar: calendar)
        let reminder = note.todoReminder
        setDue(key, note, in: context)
        if let reminder, note.todoReminder?.day != key {
            note.setMark(.remind, reminder.on(day: key).raw)
            note.updatedAt = Date()
            if note.modelContext != nil { try? context.save() }
        }
    }

    /// The day "Tomorrow" of a reminder of `reminderDay` puts it on: the day after, at least today.
    nonisolated static func tomorrowKey(after reminderDay: String?, now: Date, calendar: Calendar = .current) -> String {
        guard let reminderDay, let day = dueDate(reminderDay, calendar: calendar),
              let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else {
            return dueKey(for: .tomorrow, now: now, calendar: calendar)
        }
        return dueKey(max(next, calendar.startOfDay(for: now)), calendar: calendar)
    }
}

extension Todos {
    /// The reminder follows a due day changed by hand: the same time on the new day, none without a due day.
    static func moveReminder(of note: Note, toDue key: String?) {
        guard let reminder = TodoReminder(note.mark(.remind)) else { return }
        if let key, isDueKey(key) {
            if reminder.day != key { note.setMark(.remind, reminder.on(day: key).raw) }
        } else {
            note.setMark(.remind, nil)
        }
    }
}

// MARK: - The notification center

/// Whether Porridge may notify.
enum TodoNotificationPermission: Equatable, Sendable {
    case notDetermined, allowed, denied
}

/// What the planning needs of the system's notification center; tests use a stand-in, test runs an inert one.
@MainActor
protocol TodoNotificationCenter: AnyObject {
    /// The planned to-do notifications: identifier → fingerprint.
    func pending() async -> [String: String]
    /// The identifiers of to-do notifications shown and not yet dismissed.
    func delivered() async -> [String]
    func add(_ plan: TodoReminders.Plan) async
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
    func permission() async -> TodoNotificationPermission
    /// Asks once (the system's dialog); true when allowed.
    func requestPermission() async -> Bool
}

/// The system's center.
@MainActor
final class SystemTodoNotificationCenter: TodoNotificationCenter {
    private var center: UNUserNotificationCenter { .current() }

    func pending() async -> [String: String] {
        var result: [String: String] = [:]
        for request in await center.pendingNotificationRequests() where request.identifier.hasPrefix(TodoReminders.prefix) {
            result[request.identifier] = request.content.userInfo[TodoReminders.fingerprintKey] as? String ?? ""
        }
        return result
    }

    func delivered() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(TodoReminders.prefix) }
    }

    func add(_ plan: TodoReminders.Plan) async {
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.sound = .default
        content.categoryIdentifier = TodoReminders.category
        content.threadIdentifier = TodoReminders.category
        content.userInfo = [TodoReminders.noteKey: plan.noteID.uuidString, TodoReminders.fingerprintKey: plan.fingerprint]
        let trigger = UNCalendarNotificationTrigger(dateMatching: plan.components, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: plan.id, content: content, trigger: trigger))
    }

    func removePending(_ ids: [String]) {
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    func removeDelivered(_ ids: [String]) {
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    func permission() async -> TodoNotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }
}

/// Test runs (`TodoReminderScheduler.isTestRun`): nothing is planned and nothing is asked; it
/// says notifications are allowed, so no "Notifications are off" shows.
@MainActor
final class InertTodoNotificationCenter: TodoNotificationCenter {
    func pending() async -> [String: String] { [:] }
    func delivered() async -> [String] { [] }
    func add(_ plan: TodoReminders.Plan) async {}
    func removePending(_ ids: [String]) {}
    func removeDelivered(_ ids: [String]) {}
    func permission() async -> TodoNotificationPermission { .allowed }
    func requestPermission() async -> Bool { true }
}

// MARK: - The planner

/// Keeps the planned notifications of to-dos in step with the store: at launch, after every save (a change here)
/// and every import from iCloud (a change on another device), and when the app comes to the front. Only what
/// differs is changed (`TodoReminders.difference`). Each device notifies of its own accord.
@MainActor
@Observable
final class TodoReminderScheduler {
    static let shared = TodoReminderScheduler(center: isTestRun ? InertTodoNotificationCenter() : SystemTodoNotificationCenter())

    /// No system dialog and no notification in test runs (unit and UI tests, `-emptyStore`, `PORRIDGE_TEST_DATA`).
    nonisolated static let isTestRun: Bool = {
        #if DEBUG
        // `-liveTodoReminders YES`: a UI test that proves the real notifications
        // (`ProofFlowTests.testTodoReminderNotificationAndItsActions`) plans and asks as the app does outside tests.
        if UserDefaults.standard.bool(forKey: "liveTodoReminders") { return false }
        #endif
        if DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        #if DEBUG
        // UI tests start the app with `-onboardingDone` (as the import from Reminders reads it).
        if ProcessInfo.processInfo.arguments.contains("-onboardingDone") { return true }
        #endif
        return false
    }()

    /// As the center last said (the "Notifications are off" line).
    private(set) var permission: TodoNotificationPermission = .notDetermined

    @ObservationIgnored let center: TodoNotificationCenter
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var scheduled = false
    /// Whether the next pass must run even when nothing it plans from changed (the app came to the front: the
    /// permission or the delivered notifications may have changed).
    @ObservationIgnored private var forced = false
    /// What the last pass after a save planned from (`planSignature`).
    @ObservationIgnored private var lastSignature: Int?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    /// The clock and calendar (tests fix them).
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored var calendar: () -> Calendar = { .current }
    @ObservationIgnored var isEnabled: () -> Bool = { TodoReminders.isEnabled }
    /// To-dos that do not ring on this device (`TodoReminders.isSilenced`; tests set their own).
    @ObservationIgnored var isSilenced: (Note) -> Bool = { TodoReminders.isSilenced($0) }

    init(center: TodoNotificationCenter) {
        self.center = center
    }

    /// At launch (both apps): the store whose to-dos ring; also what notification actions change.
    func attach(_ context: ModelContext) {
        self.context = context
    }

    /// Follows the store and the app from now on, and plans once.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let refresh: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { TodoReminderScheduler.shared.setNeedsRefresh() }
        }
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main, using: refresh))
        // Changes the sync wrote into the store.
        observers.append(AppContainer.records.observeRemoteChanges {
            MainActor.assumeIsolated { TodoReminderScheduler.shared.setNeedsRefresh() }
        })
        #if os(iOS)
        let active: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { TodoReminderScheduler.shared.setNeedsRefresh(force: true) }
        }
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: active))
        #else
        let active: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { TodoReminderScheduler.shared.setNeedsRefresh(force: true) }
        }
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: active))
        #endif
        setNeedsRefresh(force: true)
    }

    /// Plans again shortly (many saves in a row make one pass). After a save only when something a reminder is planned
    /// from changed (`planSignature`): most saves touch no to-do with a reminder.
    func setNeedsRefresh(force: Bool = false) {
        if force { forced = true }
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            // Not while Today's week strip moves (`DayStripMotion`): the pass goes through the store on the main thread.
            await DayStripMotion.shared.waitForRest()
            scheduled = false
            let signature = StripDiagnostics.shared.measure(.reminderSignature) { planSignature() }
            guard forced || signature != lastSignature else { return }
            forced = false
            lastSignature = signature
            await StripDiagnostics.shared.measure(.reminderPass) { await refresh() }
        }
    }

    /// Changes with what the reminders are planned from: the open to-dos with a reminder (their marks, title and
    /// bowls; an edit sets `updatedAt`), the bowls' names and the setting.
    private func planSignature() -> Int {
        var hasher = Hasher()
        for note in fetchNotes() {
            hasher.combine(note.id)
            hasher.combine(note.updatedAt)
            hasher.combine(note.todoSuggestionsRaw)
            hasher.combine(note.title)
            hasher.combine(note.projectIDs)
            // What I may do in a shared bowl changes without a save of the entry.
            hasher.combine(isSilenced(note))
        }
        for (key, name) in bowlNames().sorted(by: { $0.key < $1.key }) {
            hasher.combine(key)
            hasher.combine(name)
        }
        hasher.combine(isEnabled())
        return hasher.finalize()
    }

    /// The pass: the wanted notifications against the planned ones; delivered ones of to-dos that no longer ring
    /// then (done, deleted, a note again, the reminder gone or moved ahead) are taken away.
    func refresh() async {
        guard !running else { again = true; return }
        running = true
        defer { running = false }
        repeat {
            again = false
            await pass()
        } while again
    }

    private func pass() async {
        permission = await center.permission()
        let notes = fetchNotes()
        let now = now(), calendar = calendar()
        let wanted = isEnabled() && permission == .allowed
            ? TodoReminders.plans(for: notes, bowlNames: bowlNames(), now: now, calendar: calendar, isSilenced: isSilenced) : []
        let change = TodoReminders.difference(wanted: wanted, pending: await center.pending())
        center.removePending(change.remove)
        for plan in change.add { await center.add(plan) }
        // Shown ones stay while the to-do is open and its time has come; any other goes at once.
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let stale = await center.delivered().filter { identifier in
            guard let id = TodoReminders.noteID(fromIdentifier: identifier), let note = byID[id], TodoReminders.rings(note),
                  !isSilenced(note), let fire = note.todoReminder?.date(calendar: calendar) else { return true }
            return fire > now
        }
        center.removeDelivered(stale)
    }

    /// A reminder was set (a menu, Details, a time typed in the title): the first time, Porridge asks whether it may
    /// notify. Never at launch, never in test runs.
    @discardableResult
    func reminderWasSet() -> Task<Void, Never> {
        Task { @MainActor in
            if isEnabled(), await center.permission() == .notDetermined { _ = await center.requestPermission() }
            await refresh()
        }
    }

    /// The setting was switched: on plans (asking first, when there are reminders and it was never asked), off takes
    /// the planned ones away; the times stay stored.
    func setEnabled(_ on: Bool) {
        TodoReminders.isEnabled = on
        if on, fetchNotes().contains(where: TodoReminders.rings) { reminderWasSet() } else { Task { await refresh() } }
    }

    // MARK: Actions of a notification

    /// "Mark as Done", "Tomorrow" or a tap (opens the entry); from the app in front, in the background or launched by
    /// it. The changes go the ways of `Todos`, then the notification goes and the rest is planned again.
    func handle(action: String, identifier: String) async {
        guard let id = TodoReminders.noteID(fromIdentifier: identifier) else { return }
        let note = fetchNote(id)
        if let note, let context {
            switch action {
            case TodoReminders.doneAction:
                Todos.setDone(true, note, in: context, now: now(), calendar: calendar())
            case TodoReminders.tomorrowAction:
                Todos.remindTomorrow(note, in: context, now: now(), calendar: calendar())
            case UNNotificationDismissActionIdentifier:
                break
            default:
                EntryLinkRouter.request(id)
            }
        }
        center.removeDelivered([identifier])
        await refresh()
    }

    // MARK: The store

    private func fetchNotes() -> [Note] {
        guard let context else { return [] }
        let open = TodoState.open.rawValue
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.todoStateRaw == open && $0.deletedAt == nil })
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.todoReminder != nil }
    }

    private func fetchNote(_ id: UUID) -> Note? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func bowlNames() -> [String: String] {
        guard let context else { return [:] }
        let bowls = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        return Dictionary(bowls.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
    }
}
