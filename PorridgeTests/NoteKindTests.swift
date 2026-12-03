import XCTest
@testable import Porridge

/// Small rules of the home list and the search.
@MainActor
final class NoteKindTests: XCTestCase {
    private func shown(_ kind: SearchKind) -> [String] {
        let plain = Note()
        plain.title = "plain"
        let meeting = Note()
        meeting.title = "meeting"
        meeting.audioFileName = "a.m4a"
        let link = Note()
        link.title = "link"
        link.url = "https://example.com"
        let file = Note()
        file.title = "file"
        file.source = .share
        file.attachments = [Attachment(fileName: "a.pdf", name: "Invoice.pdf", kindRaw: "pdf")]
        let image = Note()
        image.title = "image"
        image.source = .share
        image.attachments = [Attachment(fileName: "c.png", name: "Screenshot.png", kindRaw: "image")]
        // A note with a file attached stays a note.
        let attached = Note()
        attached.title = "attached"
        attached.source = .note
        attached.attachments = [Attachment(fileName: "b.png", name: "Photo.png", kindRaw: "image")]
        return [plain, meeting, link, file, image, attached].filter(kind.matches).map(\.title)
    }

    /// What leaves the app or is compared has English stand-ins; the shown title may be translated.
    func testTheFixedTitleOfAnEntryWithoutOneIsEnglish() {
        let note = Note()
        note.status = .ready
        XCTAssertEqual(note.fixedTitle, "Empty Note")
        XCTAssertEqual(TaskFields(note: note).title, "Empty Note", "synced with Reminders and compared")
        XCTAssertEqual(ChatDocument(note: note).title, "Empty Note")
        note.status = .transcribing
        XCTAssertEqual(note.fixedTitle, "New Note")
        note.text = "First line"
        XCTAssertEqual(note.fixedTitle, "First line")
        XCTAssertEqual(note.displayTitle, note.fixedTitle)
    }

    func testTheLengthAModelReadsIsEnglish() {
        let lengths: [TimeInterval] = [42, 300, 5_400]
        XCTAssertEqual(lengths.map(\.fixedDurationText), ["42 sec", "5 min", "1 h 30 min"])
        XCTAssertEqual(lengths.map(\.durationText), lengths.map(\.fixedDurationText))
    }

    func testKeepsOnlyItsKind() {
        XCTAssertEqual(shown(.meetings), ["meeting"])
        XCTAssertEqual(shown(.notes), ["plain", "attached"])
        XCTAssertEqual(shown(.links), ["link"])
        XCTAssertEqual(shown(.files), ["file"])
        XCTAssertEqual(shown(.images), ["image"])
    }

    func testThinkingIsRemoved() {
        XCTAssertEqual(LocalLLM.withoutThinking("<think>hm</think>\nAnswer"), "Answer")
        XCTAssertEqual(LocalLLM.withoutThinking("<|channel>thought\nhm<channel|>Answer"), "Answer")
        XCTAssertEqual(LocalLLM.withoutThinking("Answer<|channel>thought\nhm"), "Answer")
    }

    func testFailureLogKeepsItsLastLines() {
        XCTAssertEqual(LocalLLM.failureLog(Data(), adding: "one\n"), Data("one\n".utf8))
        XCTAssertEqual(LocalLLM.failureLog(Data("one\n".utf8), adding: "two\n", limit: 8), Data("one\ntwo\n".utf8))
        XCTAssertEqual(LocalLLM.failureLog(Data("one\ntwo\n".utf8), adding: "three\n", limit: 10), Data("two\nthree\n".utf8))
        XCTAssertEqual(LocalLLM.failureLog(Data("one\ntwo\n".utf8), adding: "three\n", limit: 9), Data("three\n".utf8))
    }

    func testNemotronBoltStaysItsOwnModel() {
        XCTAssertEqual(LocalModel(rawValue: "nemotronBolt"), .nemotronBolt)
        XCTAssertEqual(LocalModel.nemotronBolt.repoID, "lmstudio-community/NVIDIA-Nemotron-3.5-Bolt-E4B-MLX-4bit")
    }
    func testRecordingNotesBecomeListItemsWithTheirTime() {
        let notes = [RecordingNote(at: 65, text: "Ask about pricing"), RecordingNote(at: 3725, text: "Send the plan")]
        XCTAssertEqual(RecordingNote.markdown(notes), "- \(TimeInterval(65).clockString) Ask about pricing\n- \(TimeInterval(3725).clockString) Send the plan")
        XCTAssertEqual(RecordingNote.markdown([]), "")
    }

    func testRecommendedModelFollowsTheMemory() {
        XCTAssertEqual(LocalModel.recommended(memoryGB: 12), .nemotronBolt)
        XCTAssertEqual(LocalModel.recommended(memoryGB: 8), .qwen3)
        XCTAssertEqual(LocalModel.recommended(memoryGB: 6), .qwen3Small)
    }
}
