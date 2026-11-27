import EventKit
import Foundation

/// Whether Porridge may read Reminders.
enum ReminderAccess: Equatable {
    case granted
    case denied
    case notDetermined
}

/// A reminder as read from Reminders.
struct ReminderItem: Equatable {
    /// `calendarItemIdentifier` (of this device).
    var localID: String
    /// `calendarItemExternalIdentifier`: the same on every device (may be missing until it was saved).
    var externalID: String?
    var listID: String
    var title: String
    var notes: String
    var isDone: Bool
    var due: DateComponents?
    var url: URL?
    var created: Date?
    /// Its repeat rule, when it is one a to-do can have (every N days, weeks, months or years; `ReminderMapping.repeatRule`).
    var repeatRule: TodoRepeat?

    /// The external identifier, or the local one while there is none.
    var stableID: String { externalID.flatMap { $0.isEmpty ? nil : $0 } ?? localID }
}

/// Reminders as the one-time import reads them (`ReminderImport`): behind a protocol, so tests run against a stand-in
/// and never against the real Reminders. Read only: Porridge never writes into Reminders.
@MainActor
protocol ReminderStore: AnyObject {
    var access: ReminderAccess { get }
    func requestAccess() async -> Bool
    /// The open reminders of every list.
    func openReminders() async -> [ReminderItem]
}

/// Reminders through EventKit, read only (as the calendar, `CalendarAccess`).
@MainActor
final class EventKitReminderStore: ReminderStore {
    private var store = EKEventStore()

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> Bool {
        let granted = (try? await store.requestFullAccessToReminders()) ?? false
        // A store made before access was given may not see the lists: a fresh one.
        if granted { store = EKEventStore() }
        return granted
    }

    func openReminders() async -> [ReminderItem] {
        guard access == .granted else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(EventKitReminderStore.item))
            }
        }
    }

    nonisolated private static func item(_ reminder: EKReminder) -> ReminderItem {
        let rules = reminder.recurrenceRules ?? []
        var repeatRule: TodoRepeat?
        if rules.count == 1, let rule = rules.first {
            repeatRule = ReminderMapping.repeatRule(
                frequency: rule.frequency, interval: rule.interval,
                isSimple: rule.daysOfTheWeek == nil && rule.daysOfTheMonth == nil && rule.daysOfTheYear == nil
                    && rule.weeksOfTheYear == nil && rule.monthsOfTheYear == nil && rule.setPositions == nil,
                due: reminder.dueDateComponents
            )
        }
        return ReminderItem(
            localID: reminder.calendarItemIdentifier,
            externalID: reminder.calendarItemExternalIdentifier,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            title: reminder.title ?? "",
            notes: reminder.notes ?? "",
            isDone: reminder.isCompleted,
            due: reminder.dueDateComponents,
            url: reminder.url,
            created: reminder.creationDate,
            repeatRule: repeatRule
        )
    }
}
