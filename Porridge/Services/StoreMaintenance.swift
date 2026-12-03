import Foundation
import SwiftData
import UserNotifications

/// The care the store gets once at launch, the same in both apps (the iPhone's list when it first appears, the Mac's
/// `Library.start`): old data brought up to date, recordings that were cut off rescued, empty leftovers removed, the
/// trash emptied of what ran out, the share inbox read.
@MainActor
enum StoreMaintenance {
    /// The steps run one after another as before; between two of them the main thread gets back to drawing (a pass of
    /// the run loop) and, while Today's week strip moves, waits until it rests (`DayStripMotion`). Each step is timed
    /// for the diagnostics (`StripDiagnostics.step`).
    static func atLaunch(context: ModelContext, processing: ProcessingService) async {
        let diagnostics = StripDiagnostics.shared
        await breather()
        diagnostics.step("maintenance_legacy_migration") { LegacyMigration.run(in: context) }
        await breather()
        diagnostics.step("maintenance_remove_duplicates") { LegacyMigration.removeDuplicates(in: context) }
        await breather()
        await diagnostics.step("maintenance_recover_recordings") { await RecordingJournal.recover(context: context, processing: processing) }
        await breather()
        diagnostics.step("maintenance_remove_empty_notes") { removeEmptyNotes(in: context, processing: processing) }
        await breather()
        diagnostics.step("maintenance_purge_expired") { NoteStore.purgeExpired(in: context) }
        await breather()
        diagnostics.step("maintenance_share_import") { ShareImport.importInbox(context: context, processing: processing) }
        await breather()
        diagnostics.step("maintenance_migrate_folders") { Projects.migrateFolders(in: context) }
        await breather()
        // Only bowls are archived now: notes archived by earlier versions come back.
        diagnostics.step("maintenance_clear_archived_notes") { Archive.clearArchivedNotes(in: context) }
        // Reminders are gone: what was planned for them is taken back once. Never with test data.
        if DataLocation.testFolder == nil {
            let center = UNUserNotificationCenter.current()
            let planned = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("remind-") }
            if !planned.isEmpty { center.removePendingNotificationRequests(withIdentifiers: planned) }
        }
        diagnostics.step("maintenance_nextcloud_leftovers") { removeNextcloudLeftovers() }
        // The Weekly Review is gone (owner, 2026-12-01): the Mac's saved frame of its window goes too.
        UserDefaults.standard.removeObject(forKey: weeklyReviewFrameKey)
    }

    /// The frame AppKit kept for the Weekly Review's window on the Mac (`setFrameAutosaveName("PorridgeWeeklyReview")`).
    static let weeklyReviewFrameKey = "NSWindow Frame PorridgeWeeklyReview"

    /// Lets the main thread draw before the next step (a frame), and waits while the week strip moves.
    private static func breather() async {
        try? await Task.sleep(for: .milliseconds(1))
        await DayStripMotion.shared.waitForRest()
    }

    // MARK: - The Nextcloud sync of earlier versions

    static let nextcloudDefaults = ["nextcloudServer", "nextcloudLogin", "nextcloudUserID", "nextcloudLastSync", "recordingsWiFiOnly"]
    static let nextcloudPasswordAccount = "nextcloudAppPassword"
    static let nextcloudCleanedKey = "nextcloudLeftoversRemoved"

    /// Once: what the Nextcloud sync of earlier versions left on the device (its settings, its app password in the
    /// keychain, its state folder) is removed. A `syncMode` of "nextcloud" stays and reads as iCloud (`SyncSettings.chosen`).
    /// Never on test data. The password is never read or logged, only deleted.
    static func removeNextcloudLeftovers(
        defaults: UserDefaults = .standard,
        stateFolder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NextcloudSync", isDirectory: true),
        deletePassword: (String) -> Void = { Keychain.set(nil, for: $0) },
        isTestData: Bool = CloudKeyValue.isTestData
    ) {
        guard !isTestData, !defaults.bool(forKey: nextcloudCleanedKey) else { return }
        for key in nextcloudDefaults { defaults.removeObject(forKey: key) }
        deletePassword(nextcloudPasswordAccount)
        try? FileManager.default.removeItem(at: stateFolder)
        defaults.set(true, forKey: nextcloudCleanedKey)
    }

    /// Notes left empty by earlier versions (no title, text or recording) are not worth keeping. One with work
    /// waiting or running is left alone.
    static func removeEmptyNotes(in context: ModelContext, processing: ProcessingService) {
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let empty = notes.filter { $0.isEmptyLeftover && processing.stages[$0.id] == nil }
        guard !empty.isEmpty else { return }
        empty.forEach { NoteStore.deleteForGood($0, in: context) }
        try? context.save()
    }
}
