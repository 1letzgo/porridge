import CloudKit
import XCTest
@testable import Porridge

/// Shared bowls, which version of an entry wins: an older state the private sync brings back is never sent over the
/// zone's newer one.
@MainActor
final class BowlSharingVersionTests: XCTestCase {
    private let bowlID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private var bowlKey: String { SharedBowlNames.bowlKey(bowlID) }
    private let zoneDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func note(_ title: String = "Note", updatedAt: Date) -> Note {
        let note = Note()
        note.title = title
        note.text = "Text of \(title)"
        note.createdAt = Date(timeIntervalSince1970: 1_600_000_000)
        note.updatedAt = updatedAt
        note.projectIDs = [bowlKey]
        return note
    }

    private func owner() -> SharedBowlInfo {
        var info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName, name: "Garden")
        info.bowlHash = SharedBowlNames.bowlFingerprint(name: "Garden")
        return info
    }

    // MARK: Item: an older state is not sent

    func testAnOlderStateIsNotSentButTakenAgainFromTheZone() {
        let stale = note("stale", updatedAt: zoneDate.addingTimeInterval(-60))
        var info = owner()
        info.noteZoneVersion(stale.id.uuidString, print: "newer", updatedAt: zoneDate)
        let plan = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [stale]) { _ in true }
        XCTAssertEqual(plan.noteSaves, [], "an earlier state never goes over the zone's newer version")
        XCTAssertEqual(plan.noteRefreshes, [stale.id], "the zone's version is fetched and taken again")
    }

    func testAChangeAsNewAsTheZoneOrNewerIsSent() {
        let same = note("same", updatedAt: zoneDate)
        let newer = note("newer", updatedAt: zoneDate.addingTimeInterval(5))
        // Finer than CloudKit keeps it: the same millisecond is no older.
        let finer = note("finer", updatedAt: zoneDate.addingTimeInterval(0.0004))
        var info = owner()
        for one in [same, newer] { info.noteZoneVersion(one.id.uuidString, print: "zone", updatedAt: zoneDate) }
        info.noteZoneVersion(finer.id.uuidString, print: "zone", updatedAt: zoneDate.addingTimeInterval(0.0009))
        let plan = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [same, newer, finer]) { _ in true }
        XCTAssertEqual(Set(plan.noteSaves), [same.id, newer.id, finer.id])
        XCTAssertEqual(plan.noteRefreshes, [])
    }

    func testWithoutAKnownDateEverythingIsSentAsBefore() {
        let old = note("old", updatedAt: zoneDate.addingTimeInterval(-3600))
        var info = owner()
        info.noteHashes[old.id.uuidString] = "zone"
        let plan = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [old]) { _ in true }
        XCTAssertEqual(plan.noteSaves, [old.id])
        XCTAssertEqual(plan.noteRefreshes, [])
    }

    func testAnUnchangedOlderNoteIsLeftAlone() {
        let old = note("old", updatedAt: zoneDate.addingTimeInterval(-60))
        var info = owner()
        info.noteZoneVersion(old.id.uuidString, print: SharedNotePayload(old).fingerprint, updatedAt: zoneDate)
        let plan = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [old]) { _ in true }
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(plan.noteRefreshes, [])
    }

    func testTheZoneVersionIsKeptAndForgotten() {
        var info = owner()
        info.noteZoneVersion("a", print: "pa", updatedAt: zoneDate)
        info.noteZoneVersion("b", print: "pb", updatedAt: nil)
        XCTAssertEqual(info.noteHashes, ["a": "pa", "b": "pb"])
        XCTAssertEqual(info.noteDates, ["a": zoneDate])
        info.forgetZoneVersion("a")
        info.forgetZoneVersion("b")
        XCTAssertEqual(info.noteHashes, [:])
        XCTAssertNil(info.noteDates, "nothing left, nothing kept")
    }

    func testTheZoneDatesAreKeptInTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var info = owner()
        info.noteZoneVersion("a", print: "pa", updatedAt: zoneDate)
        let store = SharedBowlStore(url: url)
        store.save(SharedBowlStore.Saved(bowls: [info]))
        XCTAssertEqual(store.load().bowls.first?.noteDates, ["a": zoneDate])
    }

    func testStaleIsCountedInWholeMilliseconds() {
        XCTAssertFalse(SharedBowlMerge.isStale(zoneDate, zoneUpdatedAt: nil))
        XCTAssertFalse(SharedBowlMerge.isStale(zoneDate, zoneUpdatedAt: zoneDate))
        XCTAssertFalse(SharedBowlMerge.isStale(zoneDate.addingTimeInterval(0.0001), zoneUpdatedAt: zoneDate.addingTimeInterval(0.0008)))
        XCTAssertTrue(SharedBowlMerge.isStale(zoneDate, zoneUpdatedAt: zoneDate.addingTimeInterval(0.002)))
    }
}
