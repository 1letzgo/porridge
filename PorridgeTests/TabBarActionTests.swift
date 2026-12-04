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

/// The round button on the places: "+" on every page, Today included (owner, 2026-12-04: "Auf today, den "+" button
/// wieder auf + setzen und nicht record"; from 2026-11-28 it was Record Meeting while an appointment ran or was about to
/// begin); choosing several hides the bar; precedence.
@MainActor
final class TabBarPlacesTests: XCTestCase {
    /// Today, like every place, shows "+" with its long press: the round button never records a meeting.
    func testTodayShowsPlus() {
        let action = TabBarAction.for(TabBarSituation(place: .page))
        XCTAssertEqual(action, .add)
        XCTAssertEqual(action.label, "Add")
        XCTAssertEqual(action.identifier, "PlaceAdd")
        XCTAssertEqual(action.symbol, "plus")
        XCTAssertTrue(action.hasLongPress)
        XCTAssertTrue(action.isEnabled)
        XCTAssertFalse(action.isRecording)
    }

    /// Choosing several > a running dictation (stop) > the note's page > the place.
    func testPrecedence() {
        for phase: InlineDictation.Phase? in [nil, .idle, .recording, .polishing] {
            let selecting = TabBarAction.for(TabBarSituation(place: .page, note: phase, isSelecting: true))
            XCTAssertEqual(selecting, .hidden, "choosing several does not hide the button")
            XCTAssertFalse(selecting.showsBar)
            XCTAssertFalse(selecting.isEnabled)
        }
        XCTAssertEqual(TabBarAction.for(TabBarSituation(place: .page, note: .recording)), .stopRecording)
        XCTAssertEqual(TabBarAction.for(TabBarSituation(place: .page, note: .idle)), .record)
        XCTAssertEqual(TabBarAction.for(TabBarSituation(place: .page, note: .polishing)), .polishing)
        XCTAssertEqual(TabBarAction.for(TabBarSituation(place: .page)), .add)
    }
}

