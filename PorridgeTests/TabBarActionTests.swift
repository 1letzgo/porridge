import XCTest
@testable import Porridge

/// The phone's round button right of the tab bar (owner, 2026-11-28): "+" on every page, the record button on a note
/// being edited, decided in one place (`TabBarAction.for`), and the slot an open note offers its dictation through.
@MainActor
final class TabBarActionTests: XCTestCase {
    func testPagesHavePlus() {
        let action = TabBarAction.for(.page)
        XCTAssertEqual(action, .add)
        XCTAssertEqual(action.symbol, "plus")
        XCTAssertEqual(action.label, "Add")
        XCTAssertEqual(action.identifier, "PlaceAdd")
        XCTAssertTrue(action.hasLongPress)
        XCTAssertTrue(action.isEnabled)
        XCTAssertFalse(action.isRecording)
    }

    func testANoteBeingEditedRecords() {
        let action = TabBarAction.for(.editingNote(.idle))
        XCTAssertEqual(action, .record)
        XCTAssertEqual(action.symbol, "mic.fill")
        XCTAssertEqual(action.label, "Record")
        XCTAssertEqual(action.identifier, "PlaceRecord")
        XCTAssertFalse(action.hasLongPress, "a long press on Record makes a note")
        XCTAssertFalse(action.isRecording)
    }

    func testARunningRecordingStopsAndPolishingWaits() {
        let stop = TabBarAction.for(.editingNote(.recording))
        XCTAssertEqual(stop, .stopRecording)
        XCTAssertEqual(stop.symbol, "stop.fill")
        XCTAssertEqual(stop.identifier, "PlaceRecord")
        XCTAssertTrue(stop.isRecording)
        XCTAssertTrue(stop.isEnabled)
        let polishing = TabBarAction.for(.editingNote(.polishing))
        XCTAssertEqual(polishing, .polishing)
        XCTAssertFalse(polishing.isEnabled, "a second tap would start again while the text is made")
        XCTAssertEqual(polishing.identifier, "PlaceRecord")
    }

    /// The slot: a note page offers its dictation, only that page takes it back (the next page may have offered already).
    func testSlotFollowsTheNoteInFront() {
        let slot = TabBarRecordSlot()
        XCTAssertEqual(slot.situation, .page)
        let first = UUID(), second = UUID()
        var toggled: [UUID] = []
        slot.offer(first, dictation: InlineDictation()) { toggled.append(first) }
        XCTAssertEqual(slot.situation, .editingNote(.idle))
        // A linked entry pushed over it offers before the first one's page disappears.
        slot.offer(second, dictation: InlineDictation()) { toggled.append(second) }
        slot.withdraw(first)
        XCTAssertEqual(slot.situation, .editingNote(.idle), "the covered note took the offer of the one in front")
        slot.perform()
        XCTAssertEqual(toggled, [second])
        // A page of the same note made once more and dropped at once leaves the page in front its offer.
        let stray = UUID()
        slot.offer(stray, dictation: InlineDictation()) { toggled.append(stray) }
        slot.withdraw(stray)
        slot.perform()
        XCTAssertEqual(toggled, [second, second])
        toggled = [second]
        slot.withdraw(second)
        XCTAssertEqual(slot.situation, .page)
        slot.perform()
        XCTAssertEqual(toggled, [second], "the button recorded with no note in front")
    }
}
