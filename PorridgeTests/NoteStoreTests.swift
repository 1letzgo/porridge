import SwiftData
import XCTest
@testable import Porridge

/// Store rules that lost data once.
@MainActor
final class NoteStoreTests: XCTestCase {
    private var context: ModelContext!
    private var files: [String] = []

    override func setUp() async throws {
        context = try TestStore.context()
    }

    override func tearDown() async throws {
        files.forEach(AudioStore.delete)
    }

    /// A recording that exists in the store.
    private func recording() throws -> String {
        let name = AudioStore.newFileName()
        try Data("x".utf8).write(to: AudioStore.url(for: name))
        files.append(name)
        return name
    }

    private func note() -> Note {
        let note = Note()
        context.insert(note)
        return note
    }

    func testOnlyReallyEmptyNotesAreLeftovers() {
        XCTAssertTrue(note().isEmptyLeftover)
        // A link whose page could not be fetched has no title and no text.
        let link = note()
        link.url = "https://example.com/a.pdf"
        XCTAssertFalse(link.isEmptyLeftover)
        let summarized = note()
        summarized.summary = "Kurz"
        XCTAssertFalse(summarized.isEmptyLeftover)
        let titled = note()
        titled.title = "Titel"
        XCTAssertFalse(titled.isEmptyLeftover)
    }

    func testTrashAndRestoreCountAsEdits() {
        let note = note()
        note.updatedAt = .distantPast
        NoteStore.trash(note, in: context)
        XCTAssertGreaterThan(note.updatedAt, .distantPast)
        note.updatedAt = .distantPast
        NoteStore.restore(note, in: context)
        XCTAssertGreaterThan(note.updatedAt, .distantPast)
    }

    func testDeletingPermanentlyTakesEveryRecordingWithIt() throws {
        let note = note()
        let meeting = try recording(), dictation = try recording()
        note.audioFileName = meeting
        note.audioFileNames = [dictation]
        NoteStore.deletePermanently(note, in: context)
        XCTAssertFalse(AudioStore.exists(meeting))
        XCTAssertFalse(AudioStore.exists(dictation))
    }

    func testMergingWithoutAllRecordingsKeepsThem() async throws {
        let base = note(), other = note()
        let here = try recording()
        let elsewhere = "\(UUID().uuidString).m4a"
        base.audioFileName = here
        other.audioFileName = elsewhere
        other.createdAt = base.createdAt.addingTimeInterval(60)
        try await NoteMerger.merge([other], into: base, context: context)
        XCTAssertNil(base.audioFileName)
        XCTAssertEqual(Set(base.audioFileNames), [here, elsewhere], "nothing pointing at them would delete them on the server too")
        XCTAssertTrue(AudioStore.exists(here))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    func testNamesFromTheSyncFileStayInsideTheStore() throws {
        let outside = AudioStore.directory.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).db")
        try Data("x".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        for name in ["../\(outside.lastPathComponent)", "..", "sub/a.m4a", ".hidden", ""] {
            XCTAssertFalse(AudioStore.isPlainName(name), name)
            XCTAssertFalse(AudioStore.exists(name), name)
            AudioStore.delete(name)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertTrue(AudioStore.isPlainName(AudioStore.newFileName()))
    }

    // MARK: Continue Recording

    private func part(stereo: Bool = false) -> RecordingResult {
        RecordingResult(fileName: "\(UUID().uuidString).m4a", duration: 30, channelCount: stereo ? 2 : 1, inputName: "Mic", isSplitStereo: stereo)
    }

    private func meeting() throws -> Note {
        let meeting = note()
        meeting.source = .meeting
        meeting.title = "Weekly"
        meeting.audioFileName = "first.m4a"
        meeting.duration = 60
        try context.save()
        return meeting
    }

    func testAPartJoinsItsMeetingWhenItIsStillThere() throws {
        let meeting = try meeting()
        let part = part()
        let stored = NoteStore.storeRecordedPart(
            part, continuing: meeting.id, title: "Weekly", speakerNames: [], live: LiveTranscript(),
            written: [RecordingNote(at: 2, text: "Later")], in: context)
        XCTAssertFalse(stored.isNewMeeting)
        XCTAssertTrue(stored.note === meeting)
        XCTAssertEqual(meeting.pendingAudioFileName, part.fileName)
        XCTAssertEqual(stored.job, .note(meeting.id))
        XCTAssertTrue(meeting.text.contains("Later"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    /// The meeting was deleted for good (here or by the sync) while the part was recorded: the part is not written
    /// into the deleted entry (which stops the app) but becomes a meeting of its own.
    func testAPartOfAMeetingDeletedForGoodBecomesAMeetingOfItsOwn() throws {
        let meeting = try meeting()
        let id = meeting.id
        NoteStore.deleteForGood(meeting, in: context)
        try context.save()
        let part = part(stereo: true)
        let stored = NoteStore.storeRecordedPart(
            part, continuing: id, title: "Weekly", speakerNames: ["Dana", "Others"], live: LiveTranscript(),
            written: [RecordingNote(at: 1, text: "Note")], in: context)
        try context.save()
        XCTAssertTrue(stored.isNewMeeting)
        XCTAssertNotEqual(stored.note.id, id)
        XCTAssertEqual(stored.job, .transcript(stored.note.id))
        XCTAssertEqual(stored.note.audioFileName, part.fileName)
        XCTAssertEqual(stored.note.source, .meeting)
        XCTAssertEqual(stored.note.title, "Weekly")
        XCTAssertEqual(stored.note.status, .recorded)
        XCTAssertEqual(stored.note.speakers.map(\.name), ["Dana", "Others"])
        XCTAssertTrue(stored.note.text.contains("Note"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    func testAPartOfATrashedMeetingOrOneWaitingForAPartIsAMeetingOfItsOwn() throws {
        let trashed = try meeting()
        NoteStore.trash(trashed, in: context)
        let first = NoteStore.storeRecordedPart(part(), continuing: trashed.id, title: "", speakerNames: [], live: LiveTranscript(), written: [], in: context)
        XCTAssertTrue(first.isNewMeeting)
        XCTAssertNil(trashed.pendingAudioFileName)
        XCTAssertTrue(first.note.title.hasPrefix(Note.meetingTitlePrefix), "no title: the meeting's default one")

        let waiting = try meeting()
        waiting.pendingAudioFileName = "waiting.m4a"
        let second = NoteStore.storeRecordedPart(part(), continuing: waiting.id, title: "Weekly", speakerNames: [], live: LiveTranscript(), written: [], in: context)
        XCTAssertTrue(second.isNewMeeting)
        XCTAssertEqual(waiting.pendingAudioFileName, "waiting.m4a", "the part waiting is not replaced")
    }

    // MARK: Files only after a stored deletion

    private struct NotSaved: Error {}

    func testDeletingForGoodKeepsTheFilesWhenTheDeletionIsNotSaved() throws {
        let note = note()
        let meeting = try recording()
        note.audioFileName = meeting
        try context.save()
        XCTAssertFalse(NoteStore.deleteWithFiles([note], in: context, save: { _ in throw NotSaved() }))
        XCTAssertTrue(AudioStore.exists(meeting), "a deletion that was not stored leaves every file")
    }

    /// A bowl shared with me ended: its copies go, their files only once that is stored (they were deleted here and
    /// in iCloud even when the save failed).
    func testCopiesOfASharedBowlKeepTheirFilesWhenTheDeletionIsNotSaved() throws {
        let copy = note()
        copy.shareCopyToken = "token"
        let file = try recording()
        copy.audioFileName = file
        try context.save()
        XCTAssertFalse(BowlSharing.deleteCopies([copy], in: context, save: { _ in throw NotSaved() }))
        XCTAssertTrue(AudioStore.exists(file))
    }

    func testCopiesOfASharedBowlGoWithTheirFilesButNeverAnOriginal() throws {
        let copy = note(), original = note()
        copy.shareCopyToken = "token"
        let copyFile = try recording(), originalFile = try recording()
        copy.audioFileName = copyFile
        original.audioFileName = originalFile
        try context.save()
        XCTAssertTrue(BowlSharing.deleteCopies([copy, original], in: context))
        XCTAssertFalse(AudioStore.exists(copyFile))
        XCTAssertTrue(AudioStore.exists(originalFile))
        XCTAssertEqual(try context.fetch(FetchDescriptor<Note>()).map(\.id), [original.id])
    }

    // MARK: Nothing deleted without the entries left

    private struct NotRead: Error {}

    /// The entries left could not be read: every file would look unused, so nothing is deleted, entries nor files.
    func testNothingIsDeletedWhenTheEntriesLeftCannotBeRead() throws {
        let note = note()
        let file = try recording()
        note.audioFileName = file
        try context.save()
        var told = false
        XCTAssertFalse(NoteStore.deleteWithFiles([note], in: context, willDelete: { _ in told = true }, references: { _ in throw NotRead() }))
        XCTAssertTrue(AudioStore.exists(file))
        XCTAssertFalse(told, "the shared bowl is not told of a deletion that did not happen")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    func testCopiesOfASharedBowlStayWhenTheEntriesLeftCannotBeRead() throws {
        let copy = note(), fork = note()
        copy.shareCopyToken = "token"
        // A copy taken out of the bowl points at the same file.
        let file = try recording()
        copy.audioFileName = file
        fork.audioFileName = file
        try context.save()
        XCTAssertFalse(BowlSharing.deleteCopies([copy], in: context, references: { _ in throw NotRead() }))
        XCTAssertTrue(AudioStore.exists(file))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 2)
        // Read: the copy goes, the file the fork still uses stays.
        XCTAssertTrue(BowlSharing.deleteCopies([copy], in: context))
        XCTAssertTrue(AudioStore.exists(file))
        XCTAssertEqual(try context.fetch(FetchDescriptor<Note>()).map(\.id), [fork.id])
    }
}
