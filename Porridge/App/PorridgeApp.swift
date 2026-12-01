import CloudKit
import SwiftData
import SwiftUI

/// iOS wakes the app here when model downloads ended while it was not running.
final class PorridgeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // The meeting notifications' Record and Join and the to-dos' Mark as Done and Tomorrow reach the app from a
        // cold start too: the one delegate is set before launching ends, as iOS asks (`AppNotifications`).
        AppNotifications.register()
        return true
    }

    /// The scenes get a delegate of their own: an invitation to a shared bowl arrives there.
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = PorridgeSceneDelegate.self
        return configuration
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        // The session tells iOS itself when it is done with its events.
        ModelBackgroundDownloads.shared.backgroundCompletion = completionHandler
    }
}

/// Takes invitations to shared bowls: a link opened while the app runs, or one that launched it.
final class PorridgeSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let metadata = connectionOptions.cloudKitShareMetadata else { return }
        Task { @MainActor in await BowlSharing.shared.accept(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in await BowlSharing.shared.accept(cloudKitShareMetadata) }
    }
}

@main
struct PorridgeApp: App {
    @UIApplicationDelegateAdaptor(PorridgeAppDelegate.self) private var appDelegate
    private let container: ModelContainer
    @State private var processing: ProcessingService
    @Environment(\.scenePhase) private var scenePhase

    init() {
        setvbuf(stdout, nil, _IONBF, 0)
        // The first seconds and the first drags of Today's week strip, to a small file in Caches (every build).
        MainActor.assumeIsolated { StripDiagnostics.shared.begin() }
        // Each step of the start timed for the diagnostics (`StripDiagnostics.step`).
        let diagnostics = MainActor.assumeIsolated { StripDiagnostics.shared }
        MainActor.assumeIsolated { diagnostics.step("launch_register_defaults") { AppSettings.registerDefaults() } }
        let container = MainActor.assumeIsolated { diagnostics.step("launch_container_make") { AppContainer.make() } }
        self.container = container
        let processing = MainActor.assumeIsolated { diagnostics.step("launch_processing_init") { ProcessingService(container: container) } }
        _processing = State(initialValue: processing)
        // The entries, bowls and chats, fetched once and then when something changed (`NoteStock`).
        MainActor.assumeIsolated { diagnostics.step("launch_stock_first_fetch") { NoteStock.shared = NoteStock(context: container.mainContext) } }
        // Finds the iCloud container off the main thread and moves the files of notes into it.
        MainActor.assumeIsolated { diagnostics.step("launch_cloud_files_start") { CloudFiles.start(container, processing: processing) } }
        // Shared bowls: follows the zones of the bowls this person shares and of those shared with them.
        MainActor.assumeIsolated { diagnostics.step("launch_bowl_sharing_start") { BowlSharing.shared.start(container) } }
        // "Import from Reminders" in Settings › General makes its to-dos in this store.
        MainActor.assumeIsolated { diagnostics.step("launch_reminder_import_attach") { ReminderImporter.shared.attach(container) } }
        // The to-dos' reminders ring from this store; their notification actions change it (`TodoReminderScheduler`).
        MainActor.assumeIsolated { TodoReminderScheduler.shared.attach(container.mainContext) }
        // "Add To-do" and "Complete To-do" of the Shortcuts app and Siri write to this store, also when they launch the
        // app in the background (`TodoShortcut`).
        MainActor.assumeIsolated { diagnostics.step("launch_todo_shortcut_attach") { TodoShortcut.attach(container.mainContext) } }
        // Links between entries show the current title of the entry they point to.
        MainActor.assumeIsolated {
            let context = container.mainContext
            EntryLinks.install { id in
                var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }
        }
        #if DEBUG
        MainActor.assumeIsolated {
            TestSeed.run(container)
            // What the test data added is in the lists from the first drawing.
            NoteStock.shared?.reload()
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // `porridge://` links (EntryLinkRouter): `entry/<UUID>` opens that entry (links between entries,
                // the widgets); `new`, `meeting`, `inbox`, `todos` and `search?q=…` go to `QuickActionCenter`.
                .onOpenURL { EntryLinkRouter.handle($0) }
                .environment(processing)
                .environment(ModelManager.shared)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Task { await ModelManager.shared.releaseLLM() }
                }
                .task {
                    let diagnostics = StripDiagnostics.shared
                    await diagnostics.step("task_clear_compiled_models") { await ModelManager.clearCompiledModelsAfterUpdate() }
                    diagnostics.step("task_live_recording_end_stale") { LiveRecording.endStale() }
                    diagnostics.step("task_resume_pending") { processing.resumePending() }
                    // Alerts shortly before meetings, with Record (`MeetingAlerts`).
                    diagnostics.step("task_meeting_alerts_start") { MeetingAlertScheduler.shared.start() }
                    // Local notifications of to-dos with a reminder, kept in step with the store.
                    diagnostics.step("task_todo_reminders_start") { TodoReminderScheduler.shared.start() }
                    // Which calendars show, followed between devices (`CalendarVisibility`).
                    _ = CalendarVisibilityStore.shared
                    // The to-do sync with Reminders: only while a list goes into a bowl or the Inbox (`TaskSyncCoordinator`).
                    diagnostics.step("task_todo_sync_start") { TaskSyncCoordinator.shared.start(context: container.mainContext) }
                    await diagnostics.step("task_resume_background_downloads") { await ModelManager.shared.resumeBackgroundDownloads() }
                    // Loading the model takes a while (Neural Engine compile): do it before the first dictation.
                    if TranscriptionEngine.asrInstalled || AppSettings.speechEngine == .apple {
                        try? await ModelManager.shared.ensureASR()
                    }
                }
        }
        .modelContainer(container)
        // The menu bar of an iPad (and the shortcuts of a hardware keyboard): New Note, the places, Search, Settings….
        .commands { PlaceCommands() }
        .onChange(of: scenePhase) { _, phase in
            // A big model in memory gets an app in the background ended first.
            if phase == .background { Task { await ModelManager.shared.releaseLLM() } }
            // Whatever was typed (a title, a note) is stored before the app may be ended in the background.
            if phase != .active, container.mainContext.hasChanges { try? container.mainContext.save() }
            // "Back from Later" notifications planned before "Later" was taken away do not ring.
            if phase == .active { InboxSnooze.removePlannedNotifications() }
        }
    }
}
