import SwiftData
import XCTest
@testable import Porridge

/// The editing rules the entry's page shares between the iPhone and the Mac (`NoteEditing`).
@MainActor
final class NoteEditingTests: XCTestCase {
    private typealias F = EntryFixtures

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: ReplacedFiles.key)
        super.tearDown()
    }

    func testDictationIsPutInWithSpacesWhereWordsWouldTouch() {
        XCTAssertEqual(NoteEditing.inserting("  hello  ", into: "", at: 0), "hello")
        XCTAssertEqual(NoteEditing.inserting("world", into: "Hello", at: 5), "Hello world")
        XCTAssertEqual(NoteEditing.inserting("big", into: "A cat", at: 2), "A big cat")
        XCTAssertEqual(NoteEditing.inserting("big", into: "Acat", at: 1), "A big cat")
        XCTAssertEqual(NoteEditing.inserting("end", into: "Start", at: 99), "Start end", "past the end: at the end")
        XCTAssertNil(NoteEditing.inserting(" \n ", into: "Text", at: 0), "nothing dictated changes nothing")
    }

    func testDictationRecordingGoesOnlyWithWordsAfterTheNoteIsStored() throws {
        let context = try TestStore.context()
        let note = F.note("", in: context)
        let defaults = UserDefaults(suiteName: "NoteEditingTests-\(UUID().uuidString)")!
        var events: [String] = []
        struct SaveFailed: Error {}
        func finish(_ name: String?, _ dictated: String, keep: Bool = false, canDelete: Bool = true, saveFails: Bool = false) {
            NoteEditing.finishDictationRecording(
                name, dictated: dictated, in: note, keepAudio: keep, canDelete: { _ in canDelete },
                save: { if saveFails { throw SaveFailed() }; events.append("save") },
                delete: { events.append("delete \($0)") }, defaults: defaults)
        }
        finish(nil, "words")
        XCTAssertEqual(note.audioFileNames, [])
        finish("empty.m4a", " ")
        XCTAssertEqual(events, ["delete empty.m4a"], "nothing recognized in an empty note: nothing to keep, as before")
        note.text = "Said something"
        events = []
        finish("silent.m4a", "")
        XCTAssertEqual(note.audioFileNames, ["silent.m4a"], "nothing recognized: kept with the note, as before")
        finish("kept.m4a", "More words", keep: true)
        XCTAssertEqual(note.audioFileNames, ["silent.m4a", "kept.m4a"], "Keep Audio on: on this device")
        finish("unsaved.m4a", "More words", saveFails: true)
        XCTAssertEqual(note.audioFileNames, ["silent.m4a", "kept.m4a", "unsaved.m4a"], "not stored: kept")
        finish("in-icloud.m4a", "More words", canDelete: false)
        XCTAssertEqual(note.audioFileNames.last, "in-icloud.m4a", "not on this device only: kept")
        XCTAssertEqual(events, [])
        finish("gone.m4a", "More words")
        XCTAssertEqual(events, ["save", "delete gone.m4a"], "the words are stored first, then the recording goes")
        XCTAssertFalse(note.audioFileNames.contains("gone.m4a"))
    }

    func testNewEntryStoredOnceFilled() throws {
        let context = try TestStore.context()
        let note = Note()
        XCTAssertFalse(NoteEditing.insertIfFilled(note, into: context))
        XCTAssertNil(note.modelContext)
        note.title = "Title"
        XCTAssertTrue(NoteEditing.insertIfFilled(note, into: context))
        XCTAssertNotNil(note.modelContext)
        XCTAssertFalse(NoteEditing.insertIfFilled(note, into: context), "only once")
    }

    func testRemovedFileWaitsForTheGracePeriod() throws {
        let context = try TestStore.context()
        let note = F.image(in: context)
        let processing = ProcessingService(container: context.container)
        let file = note.attachments[0]
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        note.pageText = "Text in the picture"
        NoteEditing.removeAttachment(file, from: note, processing: processing, now: now)
        XCTAssertTrue(note.attachments.isEmpty)
        XCTAssertNil(note.pageText)
        XCTAssertEqual(note.updatedAt, now)
        XCTAssertEqual(ReplacedFiles.pending()[file.fileName], now, "remembered, not deleted at once")
        // A link keeps its page's text.
        let link = F.link(in: context)
        link.attachments = [Attachment(fileName: "page.pdf", name: "page.pdf", kindRaw: Attachment.Kind.pdf.rawValue)]
        link.pageText = "Article"
        NoteEditing.removeAttachment(link.attachments[0], from: link, processing: processing, now: now)
        XCTAssertEqual(link.pageText, "Article")
    }

    func testReassignMarksTheChange() throws {
        let context = try TestStore.context()
        let note = F.meeting(speakers: ["Sam", "Anna"], in: context)
        note.segments = [TranscriptSegment(speakerId: "1", start: 0, end: 2, text: "Hi"), TranscriptSegment(speakerId: "1", start: 2, end: 4, text: "Hello")]
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        NoteEditing.reassign(note.segments[1], to: note.speakers[1], in: note, now: now)
        XCTAssertEqual(note.segments.map(\.speakerId), ["1", "2"])
        XCTAssertEqual(note.updatedAt, now, "a change other devices must not overwrite")
    }

    func testSummaryEditReservesOnlyWhereAsked() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        XCTAssertEqual(NoteEditing.beginSummaryEdit(note, reservesSummary: false), "")
        XCTAssertNil(note.summary, "the iPhone leaves it nil")
        XCTAssertEqual(NoteEditing.beginSummaryEdit(note, reservesSummary: true), "")
        XCTAssertEqual(note.summary, "", "the Mac keeps the automatic summary away meanwhile")
        NoteEditing.cancelSummaryEdit(note, reservedSummary: true)
        XCTAssertNil(note.summary)
        note.summary = "Old"
        XCTAssertEqual(NoteEditing.beginSummaryEdit(note, reservesSummary: true), "Old")
        NoteEditing.finishSummaryEdit(note, text: "  New  ")
        XCTAssertEqual(note.summary, "New")
    }
}
