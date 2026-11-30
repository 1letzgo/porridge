import SwiftData
import XCTest
@testable import Porridge

/// The actions on entries in a list both interfaces offer (`EntryAction`): their titles and symbols, when they
/// apply, and what the shared ones do.
@MainActor
final class EntryActionTests: XCTestCase {
    private typealias F = EntryFixtures

    func testTitlesAndSymbols() {
        XCTAssertEqual(EntryAction.markDone(isDone: false).title(), "Mark as Done")
        XCTAssertEqual(EntryAction.markDone(isDone: true).title(), "Mark as Not Done")
        XCTAssertEqual(EntryAction.markDone(isDone: false).symbol, "checkmark.square")
        XCTAssertEqual(EntryAction.markDone(isDone: true).symbol, "square")
        XCTAssertEqual(EntryAction.pin(isPinned: false).title(), "Pin")
        XCTAssertEqual(EntryAction.pin(isPinned: true).symbol, "pin.slash")
        XCTAssertEqual(EntryAction.convert(isTodo: false).title(), "Convert to To-do")
        XCTAssertEqual(EntryAction.convert(isTodo: true).symbol, "text.alignleft")
        XCTAssertEqual(EntryAction.fileIntoSuggestion(bowl: "Reading").title(), "File into Reading")
        XCTAssertEqual(EntryAction.fileIntoSuggestion(bowl: "Reading").title(quoting: .quoted), "File into “Reading”")
        XCTAssertEqual(EntryAction.recover.symbol, "arrow.uturn.backward")
        XCTAssertEqual(EntryAction.dropSuggestion.title(), "Drop Suggestion")
        XCTAssertEqual(EntryAction.delete.symbol, "trash")
    }

    func testWhenTheyApply() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        XCTAssertTrue(EntryAction.canFile(note))
        XCTAssertTrue(EntryAction.canConvert(note))
        XCTAssertFalse(EntryAction.canConvert(F.link(in: context)))
        XCTAssertFalse(EntryAction.canConvert(F.meeting(in: context)))
        F.file(note, into: F.bowl("Garden", in: context))
        XCTAssertFalse(EntryAction.canFile(note), "only from the Inbox")
        let todo = F.todo(in: context)
        XCTAssertTrue(EntryAction.movesToADay(todo, readOnly: false))
        XCTAssertFalse(EntryAction.movesToADay(todo, readOnly: true))
        todo.todoState = .done
        XCTAssertFalse(EntryAction.movesToADay(todo, readOnly: false))
        todo.todoState = .open
        todo.deletedAt = Date()
        XCTAssertFalse(EntryAction.movesToADay(todo, readOnly: false))
        XCTAssertFalse(EntryAction.canFile(todo))
    }

    func testSharedDoing() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        EntryAction.setPinned(true, [note], in: context)
        XCTAssertTrue(note.isPinned)
        EntryAction.convert(note, in: context)
        XCTAssertTrue(note.isTodo)
        EntryAction.convert(note, in: context)
        XCTAssertFalse(note.isTodo)
        let bowl = F.bowl("Garden", in: context)
        note.suggestedProjectIDs = [Projects.key(bowl)]
        EntryAction.dropSuggestion(note, in: context)
        XCTAssertEqual(note.suggestedProjectIDs, [])
        EntryAction.file([note], into: bowl, in: context)
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)])
    }
}
