import Foundation
import SwiftData
import UserNotifications

/// The care the store gets once at launch, the same in both apps (the iPhone's list when it first appears, the Mac's
/// `Library.start`): old data brought up to date, recordings that were cut off rescued, empty leftovers removed, the
/// trash emptied of what ran out, the share inbox read.
@MainActor
enum StoreMaintenance {
    static func atLaunch(context: ModelContext, processing: ProcessingService) async {
        LegacyMigration.run(in: context)
        LegacyMigration.removeDuplicates(in: context)
        await RecordingJournal.recover(context: context, processing: processing)
        removeEmptyNotes(in: context, processing: processing)
        NoteStore.purgeExpired(in: context)
        ShareImport.importInbox(context: context, processing: processing)
        Projects.migrateFolders(in: context)
        // Only bowls are archived now: notes archived by earlier versions come back.
        Archive.clearArchivedNotes(in: context)
        // Reminders are gone: what was planned for them is taken back once.
        let center = UNUserNotificationCenter.current()
        let planned = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("remind-") }
        if !planned.isEmpty { center.removePendingNotificationRequests(withIdentifiers: planned) }
        removeNextcloudLeftovers()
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
