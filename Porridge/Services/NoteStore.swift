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

    // MARK: A part recorded later

    /// Where a part recorded later went (`storeRecordedPart`), and what processes it.
    struct StoredPart {
        let note: Note
        /// The meeting it continues was gone: the part became a meeting of its own.
        let isNewMeeting: Bool

        /// A part waits in its meeting (`Note.pendingAudioFileName`); a meeting of its own gets a whole transcript.
        var job: ProcessingService.Job { isNewMeeting ? .transcript(note.id) : .note(note.id) }
    }

    /// The meeting `id` as the store has it now, when a part recorded later can still be added to it: not deleted (for
    /// good, here or by the sync, nor to Recently Deleted) and not waiting for another part already.
    @MainActor
    static func meetingToContinue(_ id: UUID?, in context: ModelContext) -> Note? {
        guard let id else { return nil }
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let meeting = try? context.fetch(descriptor).first, meeting.modelContext != nil, !meeting.isDeleted,
              meeting.pendingAudioFileName == nil else { return nil }
        return meeting
    }

    /// A part recorded later for the meeting `id` (Continue Recording, iPhone, iPad and Mac alike). The meeting is
    /// looked up again by its id when the recording stops, never the entry held when it started: deleted in the
    /// meantime (here or by the sync), the part becomes a meeting of its own (`makeMeeting`, inserted) instead of being
    /// lost or written into a deleted entry. The caller saves and enqueues `job`.
    @MainActor
    static func storeRecordedPart(
        _ result: RecordingResult, continuing id: UUID, title: String, speakerNames: [String], live: LiveTranscript,
        written: [RecordingNote], in context: ModelContext
    ) -> StoredPart {
        if let meeting = meetingToContinue(id, in: context) {
            meeting.addRecordedPart(result.fileName, written: written)
            return StoredPart(note: meeting, isNewMeeting: false)
        }
        let note = makeMeeting(result, title: title, speakerNames: speakerNames, live: live, written: written)
        context.insert(note)
        return StoredPart(note: note, isNewMeeting: true)
    }

    /// A recorded meeting as a new entry, not inserted yet: its recording and input, what was written during it, the
    /// two speakers of a split stereo recording, and the live transcript until the final one is ready. `title` nil:
    /// the meeting's default title.
    @MainActor
    static func makeMeeting(
        _ result: RecordingResult, title: String?, speakerNames: [String], live: LiveTranscript, written: [RecordingNote]
    ) -> Note {
        let note = Note()
        note.source = .meeting
        note.title = title.flatMap { $0.isEmpty ? nil : $0 } ?? Note.defaultMeetingTitle(for: note.createdAt)
        note.titleIsCustom = title?.isEmpty == false
        note.statusRaw = ProcessingStatus.recorded.rawValue
        note.audioFileName = result.fileName
        note.duration = result.duration
        note.channelCount = result.channelCount
        note.inputName = result.inputName
        note.text = RecordingNote.markdown(written)
        if result.isSplitStereo {
            let name = { (index: Int) in speakerNames.indices.contains(index) ? speakerNames[index] : SpeakerName.numbered(index + 1) }
            note.speakerMode = .channels
            note.speakers = [
                Speaker(id: SpeakerAssigner.leftChannelID, name: name(0), colorIndex: 0),
                Speaker(id: SpeakerAssigner.rightChannelID, name: name(1), colorIndex: 1),
            ]
        }
        live.store(in: note, duration: result.duration)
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

    /// Deletes entries for good and saves, with their files and appointment links (`deleteWithFiles`).
    static func deletePermanently(_ notes: [Note], in context: ModelContext) {
        deleteWithFiles(notes, in: context, willDelete: { notes in
            // In a shared bowl the deletion is for everyone: the zone learns it as such (`BowlSharing`).
            if Thread.isMainThread {
                MainActor.assumeIsolated { for note in notes { BowlSharing.shared.willDeletePermanently(note) } }
            }
        })
    }

    /// What the files of entries deleted for good are held against: every entry, and the recordings of the former
    /// meeting records.
    struct FileReferences {
        var notes: [Note]
        var meetingFiles: Set<String>
    }

    static func fileReferences(in context: ModelContext) throws -> FileReferences {
        FileReferences(
            notes: try context.fetch(FetchDescriptor<Note>()),
            meetingFiles: Set(try context.fetch(FetchDescriptor<Meeting>()).compactMap(\.audioFileName))
        )
    }

    /// Deletes entries for good and saves (`deletePermanently`; the copies of a bowl shared with me,
    /// `BowlSharing.deleteCopies`). Their files go only where no entry left points at them (a copy taken out of a
    /// shared bowl keeps the same file names, `SharedBowlEnding.unreferencedFiles`), and only once the deletion is
    /// stored: a save that fails leaves every file. Their appointment links go with them. When the entries left
    /// cannot be read, nothing is deleted at all: without them every file would look unused. `willDelete` runs once
    /// they are read, right before the deletion; `references` and `save` stand in for the store in tests. False when
    /// the deletion was not stored.
    @discardableResult
    static func deleteWithFiles(
        _ notes: [Note], in context: ModelContext, willDelete: ([Note]) -> Void = { _ in },
        references: (ModelContext) throws -> FileReferences = { try fileReferences(in: $0) },
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard !notes.isEmpty else { return true }
        let found: FileReferences
        do {
            found = try references(context)
        } catch {
            print("[store] entries left could not be read, nothing deleted: \(error.localizedDescription)")
            return false
        }
        let gone = Set(notes.map(ObjectIdentifier.init))
        let remaining = found.notes.filter { !gone.contains(ObjectIdentifier($0)) }
        let files = SharedBowlEnding.unreferencedFiles(of: notes, remaining: remaining, otherReferences: found.meetingFiles)
        let ids = Set(notes.map(\.id.uuidString)).subtracting(remaining.map(\.id.uuidString))
        willDelete(notes)
        notes.forEach { deleteForGood($0, in: context) }
        do {
            try save(context)
        } catch {
            print("[store] deletion not saved, files kept: \(error.localizedDescription)")
            return false
        }
        files.forEach(AudioStore.delete)
        if Thread.isMainThread {
            MainActor.assumeIsolated { AppointmentLinks.shared.notesWereDeleted(ids) }
        }
        return true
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
