import AppKit
import CloudKit
import SwiftData

/// The app: the menu bar, the main windows, Settings and the dictation in the menu bar.
/// Updates come through TestFlight.
/// Closing the last window keeps Porridge running in the menu bar, so the dictation shortcut stays available.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?
    /// Shows what the sharing has to tell (`BowlSharing.notice`) whenever it is set.
    private var sharingNotices: Observing?
    /// Asks about the recordings from before (`RecordingCleanupOffer.asking`) once that is set.
    private var recordingCleanup: Observing?

    func applicationWillFinishLaunching(_ notification: Notification) {
        setvbuf(stdout, nil, _IONBF, 0)
        AppSettings.registerDefaults()
        DictationSettings.registerDefaults()
        NSApp.mainMenu = AppMenu.build()
        // The store is opened before windows are restored.
        _ = Library.shared
        // The to-dos' reminders: the one delegate of the notifications is set before launching ends, so Mark as Done
        // and Tomorrow reach the app when a notification started it (`AppNotifications`). Never with test data: the
        // notifications are those of the real app.
        if DataLocation.testFolder == nil { AppNotifications.register() }
        TodoReminderScheduler.shared.attach(Library.shared.context)
        // Links between entries show the current title of the entry they point to.
        EntryLinks.install { Library.shared.note($0) }
        // `porridge://entry/<UUID>`: the entry is shown in the window in front.
        NotificationCenter.default.addObserver(forName: .porridgeOpenEntry, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.openRequestedEntry() }
        }
        // The other `porridge://` links (new, meeting, inbox, search; todos opens Today): the same in the window in front.
        NotificationCenter.default.addObserver(forName: .porridgeQuickAction, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.runQuickAction() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        if MainWindowController.all.isEmpty {
            MainWindowController.open()
        }
        // A test run puts nothing into the menu bar (`TestDefaults`).
        if !TestDefaults.isActive { statusItem = StatusItemController() }
        // The alert a minute before a meeting, and the countdown in the menu bar.
        MeetingAlertController.shared.onTick = { [weak self] in self?.statusItem?.refreshCountdown() }
        MeetingAlertController.shared.start()
        // The offer to record when a call app takes the microphone, and to stop when it lets go of it.
        CallOfferController.shared.start()
        // Local notifications of to-dos with a reminder, kept in step with the store.
        TodoReminderScheduler.shared.start()
        // Which calendars show, followed between devices (`CalendarVisibility`).
        _ = CalendarVisibilityStore.shared
        // The local MCP server, when it is turned on in Settings.
        MCPService.shared.applySettings()
        #if DEBUG
        DebugDriver.start()
        #endif
        // The shortcuts work even when no window is open.
        GlobalShortcuts.shared.reload()
        // The undo toast, the hint of the day.
        UndoToastPanel.start()
        DailyHintFeed.start()
        // What the sharing of bowls has to tell, whenever it comes: also the answer to an invitation accepted before
        // iCloud was ready, which is opened later by `BowlSharing.start`.
        sharingNotices = Observing { AppDelegate.showSharingNotice() }
        // The recordings from before: asked once the main window is free (no onboarding, sheet, alert or recording).
        RecordingCleanup.canAskNow = {
            guard UserDefaults.standard.bool(forKey: AppSettings.onboardingDoneKey), !MeetingRecorder.isRecording,
                  NSApp.modalWindow == nil, let window = MainWindowController.frontIfAny?.window else { return false }
            return window.isVisible && window.attachedSheet == nil
        }
        recordingCleanup = Observing { AppDelegate.askRecordingCleanup() }
        Task { @MainActor in
            await Library.shared.start()
            // The to-do sync with Reminders: only while a list goes into a bowl or the Inbox (`TaskSyncCoordinator`).
            TaskSyncCoordinator.shared.start(context: Library.shared.context)
            // The calendars of CalDAV accounts, read into this Mac's cache (`CalendarHub`).
            if TaskSyncCoordinator.shared.environment.isEnabled { CalendarHub.shared.start() }
            // Loading the speech model takes a moment; do it before the first dictation. Not in a test run, which
            // leaves the models alone (`DataLocation.keepsOffModels`).
            if !DataLocation.keepsOffModels, TranscriptionEngine.asrInstalled || AppSettings.speechEngine == .apple {
                try? await ModelManager.shared.ensureASR()
            }
        }
        let window = MainWindowController.frontIfAny?.window
        if let error = AppContainer.storeError {
            Alerts.inform(
                String(localized: "Your Notes Could Not Be Opened"),
                message: String(localized: "Porridge started without them. They are still on this device, but nothing you write now is kept. Please update the app or get in touch.\n\n\(error)"),
                in: window
            )
        } else {
            Onboarding.showIfNeeded(in: window)
        }
    }

    /// Back from System Settings: a permission may have been given in the meantime.
    func applicationDidBecomeActive(_ notification: Notification) {
        if DictationController.shared.shortcutNeedsAccessibility || DictationController.shared.shortcutUnavailable {
            DictationController.shared.reloadShortcut()
        }
        if !GlobalShortcuts.shared.unavailable.isEmpty { GlobalShortcuts.shared.reload() }
        // "Back from Later" notifications planned before "Later" was taken away do not ring.
        if DataLocation.testFolder == nil { InboxSnooze.removePlannedNotifications() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A click on the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow(nil) }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Quitting during a meeting recording would cut it off: ask first, and keep what was recorded.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard MeetingRecorder.isRecording else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "A Meeting Is Being Recorded")
        alert.informativeText = String(localized: "Quitting stops the recording. What was recorded so far is kept.")
        alert.addButton(withTitle: String(localized: "Stop Recording and Quit"))
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        MeetingRecorder.stopAll()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        for controller in MainWindowController.all { controller.split.detail.noteDetail?.flushEditing() }
        Library.shared.save()
    }

    /// Files dropped on the Dock icon or opened with Porridge come in as notes.
    func application(_ application: NSApplication, open urls: [URL]) {
        // A test run takes nothing from other apps: a `porridge://` link or a file meant for the real app is not its.
        if TestDefaults.isActive {
            print("[test] ignored \(urls.count) link(s) or file(s) opened from outside")
            return
        }
        let controller = MainWindowController.front
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { Intake.addFiles(files, project: controller.state.projectForNew, state: controller.state) }
        for url in urls where url.scheme == "http" || url.scheme == "https" {
            Intake.addLink(url.absoluteString, project: controller.state.projectForNew, state: controller.state)
        }
        for url in urls where url.scheme == PorridgeURL.scheme { EntryLinkRouter.handle(url) }
    }

    /// Shows the entry an entry link asked for, when this Mac has it.
    static func openRequestedEntry() {
        guard let id = EntryLinkRouter.take(), let note = Library.shared.note(id) else { return }
        NSApp.activateUnlessTesting()
        let controller = MainWindowController.front
        controller.window?.makeKeyAndOrderFront(nil)
        controller.state.reveal(note)
    }

    /// A `porridge://` link other than an entry (made for the iPhone's widgets, but they mean the same here).
    static func runQuickAction() {
        guard let (action, fromLink) = QuickActionCenter.takeRequest() else { return }
        NSApp.activateUnlessTesting()
        let controller = MainWindowController.front
        controller.window?.makeKeyAndOrderFront(nil)
        switch action {
        case .newNote: controller.newNote(nil)
        case .startMeeting:
            // Any app or website can open a `porridge://meeting` link: Porridge is in front and asks first.
            if fromLink {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Start Recording?")
                alert.informativeText = String(localized: "A link asked Porridge to record a meeting.")
                alert.addButton(withTitle: String(localized: "Start Recording"))
                let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
                cancel.keyEquivalent = "\u{1b}"
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            controller.recordMeeting(nil)
        case .openToday: controller.showToday(nil)
        case .openInbox: controller.showInbox(nil)
        case .openBowls: controller.showBowls(nil)
        case .openChat: controller.showChat(nil)
        case .search(let query): controller.search(for: query)
        case .openNote(let id): EntryLinkRouter.request(id)
        }
    }

    /// An invitation to a shared bowl was opened: the bowl joins the sidebar. What comes of it is shown as an alert
    /// (`showSharingNotice`), also when the bowl is opened only later, once iCloud is ready.
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in
            await BowlSharing.shared.accept(metadata)
        }
    }

    /// Reads `BowlSharing.notice` (so `Observing` calls again when it changes) and shows it once as an alert.
    private static func showSharingNotice() {
        guard let notice = BowlSharing.shared.notice else { return }
        // Not while being read: shown and cleared a moment later.
        Task { @MainActor in
            guard BowlSharing.shared.notice == notice else { return }
            BowlSharing.shared.notice = nil
            Alerts.inform(String(localized: "Sharing"), message: notice, in: MainWindowController.frontIfAny?.window)
        }
    }

    private static func askRecordingCleanup() {
        guard let count = RecordingCleanupOffer.shared.asking else { return }
        // Not while being read: shown a moment later.
        Task { @MainActor in
            guard RecordingCleanupOffer.shared.asking == count else { return }
            Alerts.askRecordingCleanup(count: count, in: MainWindowController.frontIfAny?.window)
        }
    }

    // MARK: Commands

    @objc func showSettings(_ sender: Any?) {
        NSApp.activateUnlessTesting()
        SettingsWindowController.shared.showWindow(nil)
        SettingsWindowController.shared.window?.makeKeyAndOrderFront(nil)
    }

    @objc func showMainWindow(_ sender: Any?) {
        NSApp.activateUnlessTesting()
        let controller = MainWindowController.front
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// File › New Note with no window open.
    @objc func newNote(_ sender: Any?) {
        showMainWindow(nil)
        MainWindowController.front.newNote(sender)
    }
}
