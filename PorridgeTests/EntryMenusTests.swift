import SwiftData
import XCTest
@testable import Porridge

/// ✦ AI · Share · ⋯ More per kind: the contract of the design's table (HTML 3.1), row by row.
@MainActor
final class EntryMenusTests: XCTestCase {
    private typealias F = EntryFixtures

    private func ai(_ note: Note, _ state: EntryContext = EntryContext()) -> [[EntryMenus.AIItem]] {
        EntryMenus.ai(for: note, context: state)
    }

    private func more(_ note: Note, _ state: EntryContext = EntryContext(), on platform: EntryMenus.Platform = .iPhone) -> [[EntryMenus.MoreItem]] {
        EntryMenus.more(for: note, context: state, platform: platform)
    }

    func testNote() throws {
        let context = try TestStore.context()
        let note = F.note(text: "Some text", in: context)
        XCTAssertEqual(ai(note), [[.enhance, .rewriteSelection, .splitIntoBowl]])
        var enhanced = EntryContext()
        enhanced.canUndoEnhance = true
        note.summary = "Earlier summary"
        // A note summarized earlier keeps Summarize Again and Suggest To-dos (both were in the old More menus).
        XCTAssertEqual(ai(note, enhanced), [[.enhance, .undoEnhance, .summarize(again: true), .suggestTodos, .rewriteSelection, .splitIntoBowl]])
        XCTAssertEqual(EntryMenus.share(for: note), .markdown)
        XCTAssertEqual(more(note), [[.pin, .convertToTodo], [.findInNote, .copyAsMarkdown, .saveAsTemplate], [.delete]])

        // In a bowl: Ask About This Bowl.
        let work = F.bowl("Work", in: context)
        F.file(note, into: work)
        XCTAssertEqual(ai(note).last, [.askAboutBowl])
        XCTAssertEqual(more(note), [[.pin, .convertToTodo], [.findInNote, .copyAsMarkdown, .saveAsTemplate], [.delete]])
    }

    func testTodo() throws {
        let context = try TestStore.context()
        let todo = F.todo(text: "- [ ] One", in: context)
        XCTAssertEqual(ai(todo), [[.enhance, .rewriteSelection, .splitIntoBowl]], "a to-do is enhanced, not summarized")
        XCTAssertEqual(EntryMenus.share(for: todo), .todoText)
        XCTAssertEqual(more(todo), [[.pin, .markDone, .convertToNote], [.findInNote, .copyAsMarkdown, .saveAsTemplate], [.delete]])
        XCTAssertEqual(EntryMenus.MoreItem.markDone.title(for: todo), "Mark as Done")
        // A to-do never offers the tasks of a summary as to-dos.
        todo.summary = "Old summary"
        XCTAssertFalse(ai(todo).joined().contains(.suggestTodos))
        todo.todoState = .done
        XCTAssertEqual(EntryMenus.MoreItem.markDone.title(for: todo), "Mark as Not Done")
    }

    func testMeeting() throws {
        let context = try TestStore.context()
        let meeting = F.meeting(in: context)
        XCTAssertEqual(ai(meeting), [[.summarize(again: false), .suggestTodos, .splitIntoBowl]])
        meeting.summary = "Decisions"
        XCTAssertEqual(ai(meeting).first?.first, .summarize(again: true))
        XCTAssertEqual(EntryMenus.share(for: meeting), .exportSheet)
        XCTAssertEqual(more(meeting), [
            [.pin],
            [.continueRecording, .transcribeAgain, .mergeWith, .copyTranscript, .deleteRecording],
            [.findInNote, .copyAsMarkdown, .saveAsTemplate],
            [.delete],
        ])
        // The Mac adds Open in New Window before Delete.
        XCTAssertEqual(more(meeting, on: .mac).suffix(2), [[.openInNewWindow], [.delete]])
    }

    func testLinkNeverSuggestsTodos() throws {
        let context = try TestStore.context()
        let link = F.link(in: context)
        XCTAssertEqual(ai(link), [[.summarize(again: false)]])
        link.summary = "Page summary"
        let work = F.bowl("Work", in: context)
        F.file(link, into: work)
        XCTAssertEqual(ai(link), [[.summarize(again: true)], [.askAboutBowl]])
        XCTAssertFalse(ai(link).joined().contains(.suggestTodos))
        XCTAssertEqual(EntryMenus.share(for: link), .url)
        XCTAssertEqual(more(link), [[.pin, .openInBrowser, .copyLink, .loadPageAgain], [.delete]])
    }

    func testImage() throws {
        let context = try TestStore.context()
        let image = F.image(in: context)
        XCTAssertEqual(ai(image), [[.summarize(again: false)]])
        XCTAssertEqual(EntryMenus.share(for: image), .image)
        XCTAssertEqual(more(image), [[.pin], [.delete]])
        // A photographed bill offers no paid mark: documents keep no payment status.
        var list = image.attachments
        list[0].document = DocumentInfo(kind: .invoice, correspondent: "Bakery", isEdited: true)
        image.attachments = list
        XCTAssertEqual(more(image).first, [.pin])
    }

    func testDocument() throws {
        let context = try TestStore.context()
        let bill = F.pdf(document: DocumentInfo(kind: .invoice), in: context)
        XCTAssertEqual(ai(bill), [[.summarize(again: false)]])
        XCTAssertEqual(EntryMenus.share(for: bill), .file)
        XCTAssertEqual(more(bill), [[.pin, .editPages, .scanMorePages], [.delete]])
        // Scan More Pages is the iPhone's; the Mac has Open in New Window.
        XCTAssertEqual(more(bill, on: .mac), [[.pin, .editPages], [.openInNewWindow], [.delete]])
        // A letter has the same items.
        let letter = F.pdf(document: DocumentInfo(kind: .letter), in: context)
        XCTAssertEqual(more(letter).first, [.pin, .editPages, .scanMorePages])
    }

    func testRecentlyDeleted() throws {
        let context = try TestStore.context()
        for note in [F.note(in: context), F.meeting(in: context), F.link(in: context), F.pdf(in: context)] {
            NoteStore.trash(note, in: context)
            XCTAssertEqual(ai(note), [])
            XCTAssertNil(EntryMenus.share(for: note))
            XCTAssertEqual(more(note), [[.recover, .deleteNow]])
            XCTAssertEqual(more(note, on: .mac), [[.recover, .deleteNow]])
        }
    }

    func testViewOnly() throws {
        let context = try TestStore.context()
        var viewOnly = EntryContext()
        viewOnly.isReadOnly = true
        let shared = F.bowl("Shared", in: context)
        for note in [F.note(in: context), F.meeting(in: context), F.todo(in: context)] {
            F.file(note, into: shared)
            XCTAssertEqual(ai(note, viewOnly), [[.askAboutBowl]])
            XCTAssertEqual(more(note, viewOnly), [[.pin, .findInNote, .copy, .saveAsTemplate]], "a view-only note is searched, not changed")
            XCTAssertEqual(more(note, viewOnly, on: .mac), [[.pin, .copy, .saveAsTemplate], [.openInNewWindow]])
        }
    }

    func testEveryItemHasATitle() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        let items: [EntryMenus.MoreItem] = [
            .pin, .markDone, .convertToTodo, .convertToNote, .editPages, .scanMorePages, .openInBrowser, .copyLink,
            .loadPageAgain, .continueRecording, .transcribeAgain, .mergeWith, .copyTranscript, .deleteRecording, .saveAsTemplate, .findInNote, .copyAsMarkdown, .copy,
            .openInNewWindow, .delete, .recover, .deleteNow,
        ]
        XCTAssertTrue(items.allSatisfy { !$0.title(for: note).isEmpty && !$0.systemImage(for: note).isEmpty })
        XCTAssertEqual(items.filter(\.isDestructive), [.deleteRecording, .delete, .deleteNow])
        let aiItems: [EntryMenus.AIItem] = [
            .enhance, .undoEnhance, .summarize(again: false), .summarize(again: true), .suggestTodos, .rewriteSelection, .splitIntoBowl, .askAboutBowl,
        ]
        XCTAssertTrue(aiItems.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty })
        XCTAssertEqual(EntryMenus.AIItem.summarize(again: false).title, "Summarize…")
        XCTAssertEqual(EntryMenus.AIItem.summarize(again: true).title, "Summarize Again…")
    }

    /// Every kind's menus, as the iPhone pills and the Mac toolbar show them: the old menus' functions are all there
    /// (pin, done, convert, recording, pages, links, templates, delete), and nothing a kind cannot do.
    func testEveryKindOnTheMac() throws {
        let context = try TestStore.context()
        let kinds: [(Note, [[EntryMenus.MoreItem]])] = [
            (F.note(text: "Text", in: context), [[.pin, .convertToTodo], [.copyAsMarkdown, .saveAsTemplate], [.openInNewWindow], [.delete]]),
            (F.todo(text: "- [ ] One", in: context), [[.pin, .markDone, .convertToNote], [.copyAsMarkdown, .saveAsTemplate], [.openInNewWindow], [.delete]]),
            (F.link(in: context), [[.pin, .openInBrowser, .copyLink, .loadPageAgain], [.openInNewWindow], [.delete]]),
            (F.image(in: context), [[.pin], [.openInNewWindow], [.delete]]),
        ]
        for (note, expected) in kinds {
            XCTAssertEqual(more(note, on: .mac), expected, "\(EntryKind(note))")
            XCTAssertFalse(more(note, on: .mac).joined().contains(.scanMorePages), "the scanner is the iPhone's")
        }
    }

    /// Share and Copy hand over what the entry is.
    func testShareAndCopy() throws {
        let context = try TestStore.context()
        let note = F.note(text: "Body text", in: context)
        XCTAssertNil(EntryMenus.shareFile(for: note), "a note shares its text")
        XCTAssertTrue(EntryMenus.copyText(for: note).contains("Body text"))
        let meeting = F.meeting(in: context)
        meeting.text = ""
        meeting.segments = [TranscriptSegment(start: 0, end: 5, text: "Let's wrap up.")]
        meeting.summary = "Decisions"
        XCTAssertEqual(EntryMenus.copyText(for: meeting), "Decisions", "no text: the summary")
        meeting.summary = nil
        XCTAssertEqual(EntryMenus.copyText(for: meeting), meeting.transcriptText(), "no summary: the transcript")
        // A picture whose file is not on this device: its text goes instead.
        XCTAssertNil(EntryMenus.shareFile(for: F.image(in: context)))
    }

    /// Copy as Markdown: the title as "# Title", then the note's Markdown as stored; without text what Share has.
    func testCopyAsMarkdown() throws {
        let context = try TestStore.context()
        let note = F.note("Plan", text: "- [ ] **Book** flights\n1. Pack", in: context)
        XCTAssertEqual(EntryMenus.markdownText(for: note), "# Plan\n\n- [ ] **Book** flights\n1. Pack")
        note.title = ""
        XCTAssertEqual(EntryMenus.markdownText(for: note), "- [ ] **Book** flights\n1. Pack")
        let meeting = F.meeting(in: context)
        meeting.text = ""
        meeting.summary = "Decisions"
        XCTAssertEqual(EntryMenus.markdownText(for: meeting), meeting.exportText)
    }
}
