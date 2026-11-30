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
