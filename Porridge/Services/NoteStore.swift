import Foundation
import SwiftData

/// Moving notes to "Recently Deleted", restoring and deleting them.
enum NoteStore {
    /// Days a note stays in "Recently Deleted".
    static let trashDays = 30

    static func trash(_ note: Note, in context: ModelContext) {
        // A new note that was never saved just disappears.
        guard note.modelContext != nil else { return }
        note.deletedAt = Date()
        note.isPinned = false
        note.updatedAt = Date()
        context.saveOrLog()
    }

    /// Recently Deleted: the deleted entries, the last deleted first (both apps' lists).
    static func trashed(_ notes: [Note]) -> [Note] {
        notes.filter(\.isDeleted).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    /// Pins or unpins entries (a row's swipe, ⋯ More, the Mac's menus) and saves. A change like any other: without a
    /// new `updatedAt` an older copy from another device could win over the pin.
    static func setPinned(_ pinned: Bool, _ notes: [Note], in context: ModelContext, now: Date = Date()) {
        for note in notes where note.isPinned != pinned {
            note.isPinned = pinned
            note.updatedAt = now
        }
        context.saveOrLog()
    }

    /// An audio or video file from outside becomes a meeting that is transcribed. `save: false` leaves saving to
    /// the caller (the share import saves once per share, then takes it out of the inbox).
    @discardableResult
    @MainActor
    static func importAudio(
        from url: URL, title: String? = nil, source: NoteSource = .audioImport, save: Bool = true,
        context: ModelContext, processing: ProcessingService
    ) throws -> Note {
        let fileName = try AudioStore.importFile(from: url)
        let note = Note()
        note.title = title.map { ($0 as NSString).deletingPathExtension } ?? url.deletingPathExtension().lastPathComponent
        note.titleIsCustom = true
        note.statusRaw = ProcessingStatus.recorded.rawValue
        note.audioFileName = fileName
        note.inputName = RecordingInput.imported
        note.source = source
        if let info = AudioStore.audioInfo(for: fileName) {
            note.duration = info.duration
            note.channelCount = info.channels
        }
        context.insert(note)
        if save { context.saveOrLog() }
        // Imported here: this device summarizes it once it is transcribed (`AutoSummary`).
        AutoSummary.markOrigin(note.id)
        processing.enqueue(.transcript(note.id))
        return note
    }

    static func restore(_ note: Note, in context: ModelContext) {
        note.deletedAt = nil
        note.updatedAt = Date()
        if let folderID = note.folderID {
            let exists = ((try? context.fetchCount(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == folderID }))) ?? 0) > 0
            if !exists { note.folderID = nil }
        }
        context.saveOrLog()
    }

    static func deletePermanently(_ note: Note, in context: ModelContext) {
        deletePermanently([note], in: context)
    }

    /// Deletes entries for good and saves. Their files go only where no entry left points at them (a copy taken out
    /// of a shared bowl keeps the same file names, `SharedBowlEnding.unreferencedFiles`), and only once the deletion
    /// is stored: a save that fails leaves every file. Their appointment links go with them.
    static func deletePermanently(_ notes: [Note], in context: ModelContext) {
        guard !notes.isEmpty else { return }
        // In a shared bowl the deletion is for everyone: the zone learns it as such (`BowlSharing`).
        if Thread.isMainThread {
            MainActor.assumeIsolated { for note in notes { BowlSharing.shared.willDeletePermanently(note) } }
        }
        let gone = Set(notes.map(ObjectIdentifier.init))
        let remaining = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { !gone.contains(ObjectIdentifier($0)) }
        let meetingFiles = Set(((try? context.fetch(FetchDescriptor<Meeting>())) ?? []).compactMap(\.audioFileName))
        let files = SharedBowlEnding.unreferencedFiles(of: notes, remaining: remaining, otherReferences: meetingFiles)
        let ids = Set(notes.map(\.id.uuidString)).subtracting(remaining.map(\.id.uuidString))
        notes.forEach { deleteForGood($0, in: context) }
        do {
            try context.save()
        } catch {
            print("[store] deletion not saved, files kept: \(error.localizedDescription)")
            return
        }
        files.forEach(AudioStore.delete)
        if Thread.isMainThread {
            MainActor.assumeIsolated { AppointmentLinks.shared.notesWereDeleted(ids) }
        }
    }

    /// Deletes an entry for good (not to Recently Deleted; the caller saves), every value read first
    /// (`Note.resolveStoredValues`): rows and lists that still hold it for one more update can read it.
    static func deleteForGood(_ note: Note, in context: ModelContext) {
        note.resolveStoredValues()
        context.delete(note)
    }

    /// Deletes notes that were in the trash longer than `trashDays`.
    static func purgeExpired(in context: ModelContext) {
        guard let limit = Calendar.current.date(byAdding: .day, value: -trashDays, to: Date()) else { return }
        let old = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil }))) ?? []
        deletePermanently(old.filter { ($0.deletedAt ?? .distantFuture) < limit }, in: context)
    }

}
