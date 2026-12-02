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

/// A bowl shared with me that I may only see (or do not know yet that I may edit): the zone's version always wins.
@MainActor
final class BowlSharingViewOnlyTests: XCTestCase {
    private let bowlID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private var bowlKey: String { SharedBowlNames.bowlKey(bowlID) }

    private func copy(_ title: String, updatedAt: Date) -> Note {
        let note = Note()
        note.title = title
        note.updatedAt = updatedAt
        note.projectIDs = [bowlKey]
        note.shareCopyToken = "t"
        return note
    }

    private func guest(readOnly: Bool?) -> SharedBowlInfo {
        var info = SharedBowlInfo(bowlID: bowlID, role: .participant, zoneOwnerName: "_owner", name: "Garden")
        info.readOnly = readOnly
        return info
    }

    func testTheZoneWinsWhenNothingMayBeSent() {
        let local = copy("changed here later", updatedAt: Date(timeIntervalSince1970: 2_000_000_000))
        var older = SharedNotePayload(local)
        older.title = "the zone's"
        older.updatedAt = Date(timeIntervalSince1970: 1_000_000_000)
        // With the right to edit the later change stays (and is sent) ...
        XCTAssertEqual(SharedBowlMerge.decide(local: local, isInBowl: true, lastSynced: "before", incoming: older, mayInsert: true), .keepLocal)
        // ... without it nothing made here can reach anyone: the zone's version is taken.
        for readOnly in [true, nil] as [Bool?] {
            let info = guest(readOnly: readOnly)
            XCTAssertEqual(
                SharedBowlMerge.decide(local: local, isInBowl: true, lastSynced: "before", incoming: older, mayInsert: true, maySend: info.maySend),
                .apply, "\(String(describing: readOnly))"
            )
        }
        // A copy taken out of the bowl here still stays out (it becomes mine first).
        XCTAssertEqual(SharedBowlMerge.decide(local: local, isInBowl: false, lastSynced: "before", incoming: older, mayInsert: true, maySend: false), .keepOut)
    }

    func testCopiesThatDifferAreTakenBackWhenNothingMayBeSent() {
        let changed = copy("changed", updatedAt: Date(timeIntervalSince1970: 1_000))
        let same = copy("same", updatedAt: Date(timeIntervalSince1970: 1_000))
        let unknown = copy("not in the zone", updatedAt: Date(timeIntervalSince1970: 1_000))
        let mine = copy("mine", updatedAt: Date(timeIntervalSince1970: 1_000))
        mine.shareCopyToken = nil
        var info = guest(readOnly: true)
        info.noteHashes[changed.id.uuidString] = "zone"
        info.noteHashes[same.id.uuidString] = SharedNotePayload(same).fingerprint
        info.noteHashes[mine.id.uuidString] = "zone"
        let notes = [changed, same, unknown, mine]
        XCTAssertEqual(SharedBowlPlanner.deviations(bowlID: bowlID, info: info, notes: notes), [changed.id])
        info.readOnly = nil
        XCTAssertEqual(SharedBowlPlanner.deviations(bowlID: bowlID, info: info, notes: notes), [changed.id])
        // Allowed to edit: it is sent instead.
        info.readOnly = false
        XCTAssertEqual(SharedBowlPlanner.deviations(bowlID: bowlID, info: info, notes: notes), [])
        // While the share ends nothing is fetched for it.
        info.readOnly = true
        info.endingSince = Date()
        XCTAssertEqual(SharedBowlPlanner.deviations(bowlID: bowlID, info: info, notes: notes), [])
    }
}
