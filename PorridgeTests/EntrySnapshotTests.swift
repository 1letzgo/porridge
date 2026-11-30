import SwiftData
import XCTest
@testable import Porridge

/// The one snapshot of an entry the undo toast, the chat's actions and a new bowl's way back share (`EntrySnapshot`),
/// and the three ways they put fields back.
@MainActor
final class EntrySnapshotTests: XCTestCase {
    private typealias F = EntryFixtures

    func testSameFieldsIgnoresOnlyTheTimeOfTheChange() throws {
        let context = try TestStore.context()
        let note = F.todo(in: context)
        let before = EntrySnapshot(note)
        note.updatedAt = Date().addingTimeInterval(60)
        XCTAssertTrue(EntrySnapshot(note).hasSameFields(as: before))
        note.isPinned = true
        XCTAssertFalse(EntrySnapshot(note).hasSameFields(as: before))
        note.isPinned = false
        note.deletedAt = Date()
        XCTAssertFalse(EntrySnapshot(note).hasSameFields(as: before))
    }

    func testToastPutsBackWhatTheActionChangedButNotLaterTyping() throws {
        let context = try TestStore.context()
        let bowl = F.bowl("Garden", in: context)
        let note = F.todo(text: "- [ ] Seeds", in: context)
        let before = EntrySnapshot(note)
        F.file(note, into: bowl)
        note.isPinned = true
        note.text = "- [x] Seeds"
        let after = EntrySnapshot(note)
        note.text = "- [x] Seeds\nTyped since"
        XCTAssertTrue(before.restore(onto: note, changedFrom: after))
        XCTAssertEqual(note.projectIDs, [])
        XCTAssertNil(note.filedAt)
        XCTAssertFalse(note.isPinned)
        XCTAssertEqual(note.text, "- [x] Seeds\nTyped since", "typing is never taken back")
        XCTAssertFalse(before.restore(onto: note, changedFrom: after), "nothing left to put back")
    }

    func testChatKeepsLaterChangesAndTheTimeWhenUntouched() throws {
        let context = try TestStore.context()
        let note = F.todo(in: context)
        note.labels = ["a"]
        note.updatedAt = Date(timeIntervalSince1970: 1_000)
        let before = EntrySnapshot(note)
        note.labels = ["b"]
        note.todoDueDay = "2026-12-01"
        note.updatedAt = Date(timeIntervalSince1970: 2_000)
        let after = EntrySnapshot(note)
        XCTAssertFalse(before.matches(note))
        before.restore(on: note, after: after)
        XCTAssertEqual(note.labels, ["a"])
        XCTAssertNil(note.todoDueDay)
        XCTAssertEqual(note.updatedAt, Date(timeIntervalSince1970: 1_000), "as it was, nothing else happened")
        XCTAssertTrue(before.matches(note))
        // Changed again since: that change stays, and the time is now.
        note.labels = ["b"]
        note.todoDueDay = "2026-12-01"
        let again = EntrySnapshot(note)
        note.labels = ["c"]
        before.restore(on: note, after: again)
        XCTAssertEqual(note.labels, ["c"])
        XCTAssertNil(note.todoDueDay)
        XCTAssertGreaterThan(note.updatedAt, Date(timeIntervalSince1970: 2_000))
        // Pinning is none of the chat's fields.
        note.isPinned = true
        XCTAssertFalse(EntrySnapshot(note).hasSameFields(as: before))
    }

    func testNewBowlUndoPutsTheEntryBackWhereItWas() throws {
        let context = try TestStore.context()
        let old = F.bowl("Old", in: context)
        let note = F.note(in: context)
        F.file(note, into: old)
        note.suggestedProjectIDs = ["x"]
        let filed = note.filedAt
        let made = try XCTUnwrap(BowlMaking.findOrCreate("Garden", in: context))
        let change = BowlChange(bowlID: made.bowl.id, bowlName: "Garden", createdBowl: made.created, createdNoteIDs: [],
                                moved: [BowlMaking.move(note, into: made.bowl, in: context)])
        XCTAssertEqual(note.projectIDs, [Projects.key(made.bowl)])
        BowlMaking.undo(change, in: context)
        XCTAssertEqual(note.projectIDs, [Projects.key(old)])
        XCTAssertEqual(note.filedAt, filed)
        XCTAssertEqual(note.suggestedProjectIDs, ["x"])
    }
}
