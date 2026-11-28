import Foundation
import UserNotifications

/// The one delegate of the app's notification center (iOS and Mac): an app has a single delegate, so it hands each
/// notification to its owner by its identifier. "meeting-…" goes to `MeetingNotifications` (iOS; Record and Join,
/// unchanged), "todo-…" to `TodoReminderScheduler` (Mark as Done, Tomorrow, a tap opens the entry). Set before
/// launching ends (`PorridgeAppDelegate`, the Mac's `AppDelegate.applicationWillFinishLaunching`), so actions reach
/// the app from a cold start or a launch in the background too.
@MainActor
enum AppNotifications {
    private static let delegate = Delegate()

    /// The categories of both kinds, and the delegate. Asks for nothing.
    static func register() {
        let center = UNUserNotificationCenter.current()
        var categories: Set<UNNotificationCategory> = [todoCategory]
        #if os(iOS)
        categories.formUnion(MeetingNotifications.categories)
        #endif
        center.setNotificationCategories(categories)
        center.delegate = delegate
    }

    /// A to-do's reminder: "Mark as Done" and "Tomorrow" work without opening the app; a tap opens the to-do.
    static var todoCategory: UNNotificationCategory {
        #if os(iOS)
        let done = UNNotificationAction(identifier: TodoReminders.doneAction, title: String(localized: "Mark as Done"), options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark.square"))
        let tomorrow = UNNotificationAction(identifier: TodoReminders.tomorrowAction, title: String(localized: "Tomorrow"), options: [],
                                            icon: UNNotificationActionIcon(systemImageName: "sunrise"))
        #else
        let done = UNNotificationAction(identifier: TodoReminders.doneAction, title: String(localized: "Mark as Done"), options: [])
        let tomorrow = UNNotificationAction(identifier: TodoReminders.tomorrowAction, title: String(localized: "Tomorrow"), options: [])
        #endif
        return UNNotificationCategory(identifier: TodoReminders.category, actions: [done, tomorrow], intentIdentifiers: [])
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        /// Shown while the app is in front too: meetings as a banner with sound (as before), to-dos also in the list.
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
            let id = notification.request.identifier
            #if os(iOS)
            if id.hasPrefix(MeetingNotifications.prefix) { return [.banner, .sound] }
            #endif
            if id.hasPrefix(TodoReminders.prefix) { return [.banner, .list, .sound] }
            return []
        }

        /// With the completion handler, called on the main thread: the `async` form of this method finished, and so
        /// called UIKit's handler, on a thread of the cooperative pool, and UIKit stopped the app at that (an assertion
        /// in `_updateSnapshotAndStateRestorationWithAction`): "Mark as Done" from a to-do's notification ended the
        /// app in the background (found running in the simulator, 2026-11-28).
        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                                withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
            let action = response.actionIdentifier
            let id = response.notification.request.identifier
            nonisolated(unsafe) let info = response.notification.request.content.userInfo
            Task { @MainActor in
                if id.hasPrefix(TodoReminders.prefix) {
                    await TodoReminderScheduler.shared.handle(action: action, identifier: id)
                } else {
                    #if os(iOS)
                    MeetingNotifications.handle(action: action, userInfo: info)
                    #else
                    _ = info
                    #endif
                }
                completionHandler()
            }
        }
    }
}
