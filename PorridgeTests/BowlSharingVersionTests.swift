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

    // MARK: A change made here behind the zone's clock

    /// The other device's clock is a minute ahead: the zone's version is dated after a real change made here later.
    /// Saved here, it is sent; the same older date without a save here is an earlier state and is taken back.
    func testAChangeMadeHereIsSentAlsoWhenTheZoneIsDatedLater() {
        let mine = note("changed here", updatedAt: zoneDate.addingTimeInterval(-50))
        let mirrored = note("brought back", updatedAt: zoneDate.addingTimeInterval(-50))
        var info = owner()
        info.noteZoneVersion(mine.id.uuidString, print: "zone", updatedAt: zoneDate)
        info.noteZoneVersion(mirrored.id.uuidString, print: "zone", updatedAt: zoneDate)
        info.noteLocalEdit(mine.id.uuidString, print: SharedNotePayload(mine).fingerprint)
        let plan = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [mine, mirrored]) { _ in true }
        XCTAssertEqual(plan.noteSaves, [mine.id])
        XCTAssertEqual(plan.noteRefreshes, [mirrored.id])
        // A later state than the one saved here (the private sync brought another) is no change of mine.
        mine.title = "something else"
        let after = SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [mine]) { _ in true }
        XCTAssertEqual(after.noteRefreshes, [mine.id])
    }

    func testAChangeMadeHereStaysWhenTheZoneHasNothingNew() {
        let local = note("changed here", updatedAt: zoneDate.addingTimeInterval(-50))
        var zone = SharedNotePayload(local)
        zone.title = "the zone's"
        zone.updatedAt = zoneDate
        let print = SharedNotePayload(local).fingerprint
        func decide(_ isLocal: Bool) -> SharedBowlMerge.Decision {
            SharedBowlMerge.decide(
                local: local, isInBowl: true, lastSynced: zone.fingerprint, incoming: zone, mayInsert: true,
                zoneUpdatedAt: zoneDate, isLocalEdit: { isLocal && $0 == print }
            )
        }
        XCTAssertEqual(decide(true), .keepLocal, "my change stays and is sent")
        XCTAssertEqual(decide(false), .apply, "an earlier state is not kept")
    }

    func testTheLocalEditIsForgottenWhenTheZoneHasAnotherVersion() {
        var info = owner()
        info.noteZoneVersion("a", print: "zone", updatedAt: zoneDate)
        info.noteLocalEdit("a", print: "mine")
        XCTAssertTrue(info.isLocalEdit("a", print: "mine"))
        info.noteZoneVersion("a", print: "zone", updatedAt: zoneDate)
        XCTAssertTrue(info.isLocalEdit("a", print: "mine"), "the same version again changes nothing")
        info.noteZoneVersion("a", print: "mine", updatedAt: zoneDate)
        XCTAssertNil(info.localEdits, "sent: the zone has it")
        info.noteLocalEdit("a", print: "mine")
        XCTAssertNil(info.localEdits, "the zone's own version is no change")
        info.noteLocalEdit("a", print: "newer")
        info.forgetZoneVersion("a")
        XCTAssertNil(info.localEdits)
        XCTAssertEqual(SharedNotePayload.milliseconds(SharedBowlMerge.dateAfter(zoneDate)), SharedNotePayload.milliseconds(zoneDate) + 1)
        XCTAssertFalse(SharedBowlMerge.isStale(SharedBowlMerge.dateAfter(zoneDate), zoneUpdatedAt: zoneDate))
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

/// Two changes of the same entry of a shared bowl, made before either side saw the other: merged field by field
/// against the version both started from (`SharedNoteBase`, `SharedNoteMerge`).
@MainActor
final class BowlSharingMergeTests: XCTestCase {
    private let bowlID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private var bowlKey: String { SharedBowlNames.bowlKey(bowlID) }
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// The version both sides started from, as a note here.
    private func entry() -> Note {
        let note = Note()
        note.title = "Shopping"
        note.titleIsCustom = true
        note.text = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs"
        note.todoStateRaw = TodoState.open.rawValue
        note.labels = ["home"]
        note.createdAt = start
        note.updatedAt = start
        note.projectIDs = [bowlKey]
        return note
    }

    /// The other side's version: the base changed by `change`, at `minutes` after the start.
    private func theirs(of base: SharedNotePayload, minutes: Double, _ change: (inout SharedNotePayload) -> Void) -> SharedNotePayload {
        var payload = base
        change(&payload)
        payload.updatedAt = start.addingTimeInterval(minutes * 60)
        return payload
    }

    private func decide(_ local: Note, base: SharedNotePayload, incoming: SharedNotePayload, keepBase: Bool = true) -> SharedBowlMerge.Decision {
        SharedBowlMerge.decide(
            local: local, isInBowl: true, lastSynced: base.fingerprint, incoming: incoming, mayInsert: true,
            base: keepBase ? SharedNoteBase(base) : nil, zoneUpdatedAt: base.updatedAt
        )
    }

    func testWhatOnlyOneSideChangedIsKeptFromEach() throws {
        let local = entry()
        let base = SharedNotePayload(local)
        // Here: a new title and a due day, a minute later. There: a tag, two minutes later.
        local.title = "Groceries"
        local.todoDueDay = "2026-12-03"
        local.updatedAt = start.addingTimeInterval(60)
        let incoming = theirs(of: base, minutes: 2) { $0.labels = ["home", "weekend"] }
        guard case .merged(let merged) = decide(local, base: base, incoming: incoming) else { return XCTFail("merged") }
        XCTAssertEqual(merged.title, "Groceries")
        XCTAssertEqual(merged.todoDueDay, "2026-12-03")
        XCTAssertEqual(merged.labels, ["home", "weekend"])
        XCTAssertEqual(merged.text, base.text)
        XCTAssertEqual(merged.updatedAt, incoming.updatedAt, "the later of the two")
        XCTAssertEqual(merged.id, base.id)
    }

    func testTicksOfBothSidesAreKept() {
        let local = entry()
        let base = SharedNotePayload(local)
        local.text = "- [x] Milk\n- [ ] Bread\n- [ ] Eggs"
        local.updatedAt = start.addingTimeInterval(120)
        let incoming = theirs(of: base, minutes: 1) { $0.text = "- [ ] Milk\n- [ ] Bread\n- [x] Eggs\n- [ ] Butter" }
        guard case .merged(let merged) = decide(local, base: base, incoming: incoming) else { return XCTFail("merged") }
        // The text of the later change (here), with the tick and the new line made there.
        XCTAssertEqual(merged.text, "- [x] Milk\n- [ ] Bread\n- [x] Eggs\n- [ ] Butter")

        // The other way round: the later one is theirs, with its new line, and my tick is kept.
        let other = entry()
        other.id = base.id
        other.text = "- [x] Milk\n- [ ] Bread\n- [ ] Eggs"
        other.updatedAt = start.addingTimeInterval(60)
        let later = theirs(of: base, minutes: 2) { $0.text = "- [ ] Milk\n- [ ] Bread\n- [x] Eggs\n- [ ] Butter" }
        guard case .merged(let second) = decide(other, base: base, incoming: later) else { return XCTFail("merged") }
        XCTAssertEqual(second.text, "- [x] Milk\n- [ ] Bread\n- [x] Eggs\n- [ ] Butter")
    }

    /// The review's case: one adds "Butter", the other (later, without having seen it) ticks "Milk". Both orders give
    /// the same list, on the device that merges and on the one that takes the merge.
    func testASubtaskAddedOnOneSideSurvivesATickOnTheOther() {
        let base = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs"
        let added = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter"
        let ticked = "- [x] Milk\n- [ ] Bread\n- [ ] Eggs"
        let expected = "- [x] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: ticked, loser: added), expected)
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: added, loser: ticked), expected)

        // Through `decide`: the tick is later and made here, "Butter" came in.
        let local = entry()
        let payload = SharedNotePayload(local)
        local.text = ticked
        local.updatedAt = start.addingTimeInterval(120)
        let incoming = theirs(of: payload, minutes: 1) { $0.text = added }
        guard case .merged(let merged) = decide(local, base: payload, incoming: incoming) else { return XCTFail("merged") }
        XCTAssertEqual(merged.text, expected)
    }

    /// One side moves "Milk" to the end, the other ticks it (or renames it): one "Milk", at its new place, with the
    /// tick (or the new name), in both orders.
    func testAMovedLineKeepsWhatTheOtherSideDidToIt() {
        let base = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs"
        let moved = "- [ ] Bread\n- [ ] Eggs\n- [ ] Milk"
        let ticked = "- [x] Milk\n- [ ] Bread\n- [ ] Eggs"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: moved, loser: ticked), "- [ ] Bread\n- [ ] Eggs\n- [x] Milk")
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: ticked, loser: moved), "- [ ] Bread\n- [ ] Eggs\n- [x] Milk")
        let renamed = "- [ ] Oat milk\n- [ ] Bread\n- [ ] Eggs"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: moved, loser: renamed), "- [ ] Bread\n- [ ] Eggs\n- [ ] Oat milk")
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: renamed, loser: moved), "- [ ] Bread\n- [ ] Eggs\n- [ ] Oat milk")
        // Moved and ticked on the same side, a line added on the other.
        let movedTicked = "- [ ] Bread\n- [x] Milk\n- [ ] Eggs"
        let added = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter"
        for (winner, loser) in [(movedTicked, added), (added, movedTicked)] {
            XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: winner, loser: loser), "- [ ] Bread\n- [x] Milk\n- [ ] Eggs\n- [ ] Butter")
        }
        // Moved on one side, deleted on the other: gone. Moved to two places: the later side's place, once.
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: moved, loser: "- [ ] Bread\n- [ ] Eggs"), "- [ ] Bread\n- [ ] Eggs")
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: "- [ ] Bread\n- [ ] Eggs", loser: moved), "- [ ] Bread\n- [ ] Eggs")
        let movedUp = "- [ ] Bread\n- [ ] Milk\n- [ ] Eggs"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: moved, loser: movedUp), moved)
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: movedUp, loser: moved), movedUp)
    }

    func testLinesAreMergedThreeWays() {
        let base = "Plan\n- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\nNotes"
        // Added at its place on one side, deleted on the other.
        XCTAssertEqual(
            SharedNoteMerge.mergeText(base: base, winner: "Plan\n- [ ] Milk\n- [ ] Eggs\nNotes",
                                      loser: "Plan\n- [ ] Milk\n- [ ] Jam\n- [ ] Bread\n- [ ] Eggs\nNotes"),
            "Plan\n- [ ] Milk\n- [ ] Jam\n- [ ] Eggs\nNotes"
        )
        // Deleted on one side and changed on the other: the changed line stays.
        let changed = "Plan\n- [ ] Milk\n- [ ] Brown bread\n- [ ] Eggs\nNotes"
        let deleted = "Plan\n- [ ] Milk\n- [ ] Eggs\nNotes"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: deleted, loser: changed), changed)
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: changed, loser: deleted), changed)
        // Ticked on one side and deleted on the other: the ticked line stays (a tick is a change).
        let tickedBread = "Plan\n- [ ] Milk\n- [x] Bread\n- [ ] Eggs\nNotes"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: deleted, loser: tickedBread), tickedBread)
        // The same line changed on both sides: the later one wins, once.
        let mine = "Plan\n- [ ] Oat milk\n- [ ] Bread\n- [ ] Eggs\nNotes"
        let theirs = "Plan\n- [ ] Soy milk\n- [ ] Bread\n- [ ] Eggs\nNotes"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: mine, loser: theirs), mine)
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: theirs, loser: mine), theirs)
        // One changes a line's text, the other ticks it: both stay.
        XCTAssertEqual(
            SharedNoteMerge.mergeText(base: base, winner: mine, loser: "Plan\n- [x] Milk\n- [ ] Bread\n- [ ] Eggs\nNotes"),
            "Plan\n- [x] Oat milk\n- [ ] Bread\n- [ ] Eggs\nNotes"
        )
        // Both add the same line at the same place: once. Both add different lines: the later side's first.
        let butter = "Plan\n- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\nNotes"
        XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: butter, loser: butter), butter)
        XCTAssertEqual(
            SharedNoteMerge.mergeText(base: base, winner: butter, loser: "Plan\n- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Salt\nNotes"),
            "Plan\n- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [ ] Salt\nNotes"
        )
        // Different paragraphs of the text changed on each side: both kept.
        XCTAssertEqual(
            SharedNoteMerge.mergeText(base: base, winner: base.replacingOccurrences(of: "Plan", with: "Plan for Saturday"),
                                      loser: base.replacingOccurrences(of: "Notes", with: "Notes: ask Ben")),
            "Plan for Saturday\n- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\nNotes: ask Ben"
        )
    }

    func testTheSameFieldChangedOnBothSidesGoesToTheLaterChange() {
        let local = entry()
        let base = SharedNotePayload(local)
        local.title = "Mine"
        local.updatedAt = start.addingTimeInterval(60)
        let incoming = theirs(of: base, minutes: 2) { $0.title = "Theirs" }
        XCTAssertEqual(decide(local, base: base, incoming: incoming), .apply, "theirs is later and changed nothing else")
        let earlier = theirs(of: base, minutes: 0.5) { $0.title = "Theirs" }
        XCTAssertEqual(decide(local, base: base, incoming: earlier), .keepLocal, "mine is later: it stays and is sent")
    }

    func testWithoutABaseTheLaterChangeWinsWholeAsBefore() {
        let local = entry()
        let base = SharedNotePayload(local)
        local.title = "Groceries"
        local.updatedAt = start.addingTimeInterval(60)
        let incoming = theirs(of: base, minutes: 2) { $0.labels = ["weekend"] }
        XCTAssertEqual(decide(local, base: base, incoming: incoming, keepBase: false), .apply)
        // A base of another version than the one the zone is known to have is not used either.
        var other = SharedNoteBase(base)
        other.print = "another version"
        XCTAssertEqual(SharedBowlMerge.decide(
            local: local, isInBowl: true, lastSynced: base.fingerprint, incoming: incoming, mayInsert: true, base: other
        ), .apply)
    }

    func testAnOlderStateHereIsNoChange() {
        let local = entry()
        let base = SharedNotePayload(local)
        local.title = "An old title the private sync brought back"
        local.updatedAt = start.addingTimeInterval(-600)
        let incoming = theirs(of: base, minutes: 2) { $0.labels = ["weekend"] }
        XCTAssertEqual(decide(local, base: base, incoming: incoming), .apply)
    }

    func testDoneOnOneSideAndADueDayOnTheOther() {
        let local = entry()
        let base = SharedNotePayload(local)
        local.todoStateRaw = TodoState.done.rawValue
        local.todoDoneAt = start.addingTimeInterval(30)
        local.updatedAt = start.addingTimeInterval(30)
        let incoming = theirs(of: base, minutes: 1) { $0.todoDueDay = "2026-12-24" }
        guard case .merged(let merged) = decide(local, base: base, incoming: incoming) else { return XCTFail("merged") }
        XCTAssertEqual(merged.todoStateRaw, TodoState.done.rawValue)
        XCTAssertEqual(merged.todoDoneAt.map(SharedNotePayload.milliseconds), SharedNotePayload.milliseconds(start.addingTimeInterval(30)))
        XCTAssertEqual(merged.todoDueDay, "2026-12-24")
    }

    func testTheBaseKeepsTheTextOnlyWithSubtasks() {
        let todo = SharedNotePayload(entry())
        XCTAssertEqual(SharedNoteBase(todo).text, todo.text)
        let note = entry()
        note.text = String(repeating: "A long transcript-like text. ", count: 1000)
        let base = SharedNoteBase(SharedNotePayload(note))
        XCTAssertNil(base.text, "not in SharedBowls.json")
        XCTAssertEqual(base.plainText, note.text, "kept apart (SharedNoteBaseTexts)")
        let json = try? XCTUnwrap(String(data: JSONEncoder().encode(base), encoding: .utf8))
        XCTAssertFalse(json?.contains("transcript-like") ?? true, "the text kept apart is never encoded with the base")
        note.text = String(repeating: "x", count: SharedNoteBaseTexts.limit + 1)
        XCTAssertNil(SharedNoteBase(SharedNotePayload(note)).plainText, "too long: the later change wins whole")
        XCTAssertEqual(base.groups.count, SharedNoteMerge.groups.count)
        XCTAssertLessThan(base.groups.values.map(\.count).max() ?? 0, 20)
    }

    // MARK: Text without subtasks

    private let paragraphs = "Trip to the lake\n\nWe leave at nine.\n\nBring the blue tent."

    /// A note with `paragraphs` and no subtasks.
    private func plainEntry() -> Note {
        let note = entry()
        note.text = paragraphs
        note.todoStateRaw = nil
        return note
    }

    /// The base as it is after a launch: read from `SharedBowls.json`, without the text kept apart.
    private func reloaded(_ base: SharedNoteBase) throws -> SharedNoteBase {
        try JSONDecoder().decode(SharedNoteBase.self, from: JSONEncoder().encode(base))
    }

    /// Device A changes the first paragraph, device B the last, each without having seen the other. Each merges the
    /// other's version into its own: both paragraphs stay, the same text on both, whichever change is later.
    func testParagraphsChangedOnBothSidesAreBothKept() throws {
        let base = SharedNotePayload(plainEntry())
        let textA = paragraphs.replacingOccurrences(of: "nine", with: "half past eight")
        let textB = paragraphs.replacingOccurrences(of: "the blue tent", with: "the blue tent and the stove")
        let expected = "Trip to the lake\n\nWe leave at half past eight.\n\nBring the blue tent and the stove."
        for aIsLater in [true, false] {
            let minutesA: Double = aIsLater ? 2 : 1, minutesB: Double = aIsLater ? 1 : 2
            let payloadA = theirs(of: base, minutes: minutesA) { $0.text = textA }
            let payloadB = theirs(of: base, minutes: minutesB) { $0.text = textB }
            var results: [String] = []
            for (mine, other) in [(payloadA, payloadB), (payloadB, payloadA)] {
                let local = plainEntry()
                local.id = base.id
                local.text = mine.text
                local.updatedAt = mine.updatedAt
                guard case .merged(let merged) = decide(local, base: base, incoming: other) else { return XCTFail("merged") }
                results.append(merged.text)
            }
            XCTAssertEqual(results, [expected, expected], aIsLater ? "A later" : "B later")
        }
    }

    func testTheSameParagraphChangedOnBothSidesGoesToTheLaterChange() {
        let base = SharedNotePayload(plainEntry())
        let local = plainEntry()
        local.id = base.id
        local.text = paragraphs.replacingOccurrences(of: "nine", with: "ten")
        local.updatedAt = start.addingTimeInterval(60)
        let later = theirs(of: base, minutes: 2) { $0.text = self.paragraphs.replacingOccurrences(of: "nine", with: "eleven") }
        XCTAssertEqual(decide(local, base: base, incoming: later), .apply)
        let earlier = theirs(of: base, minutes: 0.5) { $0.text = self.paragraphs.replacingOccurrences(of: "nine", with: "eleven") }
        XCTAssertEqual(decide(local, base: base, incoming: earlier), .keepLocal)
    }

    /// After a launch the text comes from its file; without one (an earlier build, deleted) or with one of another
    /// version, the later change wins whole, as before.
    func testTheTextIsReadFromItsFileAndWithoutOneTheLaterChangeWins() throws {
        let base = SharedNotePayload(plainEntry())
        let local = plainEntry()
        local.id = base.id
        local.text = paragraphs.replacingOccurrences(of: "nine", with: "ten")
        local.updatedAt = start.addingTimeInterval(60)
        let incoming = theirs(of: base, minutes: 2) { $0.text = self.paragraphs.replacingOccurrences(of: "blue", with: "green") }
        let stored = try reloaded(SharedNoteBase(base))
        XCTAssertNil(stored.baseText)
        func decision(_ text: String?) -> SharedBowlMerge.Decision {
            SharedBowlMerge.decide(local: local, isInBowl: true, lastSynced: base.fingerprint, incoming: incoming, mayInsert: true,
                                   base: stored, zoneUpdatedAt: base.updatedAt, baseText: { _ in text })
        }
        XCTAssertEqual(decision(nil), .apply, "no file: the later change whole")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("base-texts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let texts = SharedNoteBaseTexts(directory: directory)
        var info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName)
        info.noteZoneVersion(base.id.uuidString, payload: base)
        texts.update([info])
        let read = texts.text(bowlID: bowlID, noteID: base.id.uuidString, base: stored)
        XCTAssertEqual(read, paragraphs)
        guard case .merged(let merged) = decision(read) else { return XCTFail("merged") }
        XCTAssertEqual(merged.text, "Trip to the lake\n\nWe leave at ten.\n\nBring the green tent.")

        // A file of another version does not count.
        var other = SharedNoteBase(theirs(of: base, minutes: 3) { $0.text = "Something else" })
        other.plainText = nil
        XCTAssertNil(texts.text(bowlID: bowlID, noteID: base.id.uuidString, base: other))
    }

    func testTheFileIsWrittenForEachVersionAndGoesWithTheEntryAndTheBowl() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("base-texts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let texts = SharedNoteBaseTexts(directory: directory)
        let base = SharedNotePayload(plainEntry())
        let id = base.id.uuidString
        let folder = directory.appendingPathComponent(bowlID.uuidString)
        let file = folder.appendingPathComponent("\(id).txt")
        var info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName)
        info.noteZoneVersion(id, payload: base)
        texts.update([info])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), paragraphs)

        // Not written again while the text of the version stays the same.
        let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        info.noteZoneVersion(id, payload: theirs(of: base, minutes: 1) { $0.labels = ["trip"] })
        let marked = Date(timeIntervalSince1970: 1_000_000_000)
        try? FileManager.default.setAttributes([.modificationDate: marked], ofItemAtPath: file.path)
        texts.update([info])
        XCTAssertNotNil(written)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, marked)
        // A new text: written again. With subtasks it is kept in the base itself: the file goes.
        info.noteZoneVersion(id, payload: theirs(of: base, minutes: 2) { $0.text = "Changed" })
        texts.update([info])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Changed")
        info.noteZoneVersion(id, payload: theirs(of: base, minutes: 3) { $0.text = "- [ ] Tent" })
        texts.update([info])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // The entry leaves the zone: its file goes. The bowl is no longer shared: its folder goes.
        info.noteZoneVersion(id, payload: base)
        texts.update([info])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        info.forgetZoneVersion(id)
        texts.update([info])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        info.noteZoneVersion(id, payload: base)
        texts.update([info])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        // Seen fresh, as at the next launch: the files there are known from the folder.
        let nextRun = SharedNoteBaseTexts(directory: directory)
        nextRun.update([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testEveryFieldOfThePayloadIsMerged() {
        let names = Set(Mirror(reflecting: SharedNotePayload(entry())).children.compactMap(\.label))
        let grouped = Set(SharedNoteMerge.groups.flatMap(\.keys))
        XCTAssertEqual(names.subtracting(grouped).subtracting(SharedNoteMerge.unmerged), [], "a new field needs a group")
        XCTAssertEqual(grouped.subtracting(names), [], "a group names a field that is not there")
    }

    func testTheBaseIsKeptInTheFileAndOnlyForItsVersion() throws {
        let payload = SharedNotePayload(entry())
        var info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName)
        info.noteZoneVersion("n", payload: payload)
        XCTAssertEqual(info.base(of: "n"), SharedNoteBase(payload))
        XCTAssertEqual(info.noteDates?["n"], payload.updatedAt)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        SharedBowlStore(url: url).save(SharedBowlStore.Saved(bowls: [info]))
        XCTAssertEqual(SharedBowlStore(url: url).load().bowls.first?.base(of: "n"), SharedNoteBase(payload))
        // Another version known without a base (an older device state): the old base is not used.
        info.noteHashes["n"] = "other"
        XCTAssertNil(info.base(of: "n"))
        info.forgetZoneVersion("n")
        XCTAssertNil(info.noteBases)
    }
}

/// What is one person's own is never shared: the device a recording was made with and the link of a to-do to a task
/// of their account.
@MainActor
final class BowlSharingPrivacyTests: XCTestCase {
    private let bowlKey = SharedBowlNames.bowlKey(UUID(uuidString: "11111111-2222-3333-4444-555555555555")!)

    private func entry() -> Note {
        let note = Note()
        note.title = "Call"
        note.inputName = "Anna's iPhone Microphone"
        note.todoStateRaw = TodoState.open.rawValue
        note.setMark(.remind, "2026-12-03T09:00")
        note.taskLink = TaskLinkMark(accountID: "reminders-anna", listID: "list-1", taskID: "task-9")
        note.projectIDs = [bowlKey]
        return note
    }

    func testTheDeviceNameAndTheTaskLinkAreNotSent() throws {
        let payload = SharedNotePayload(entry())
        XCTAssertNil(payload.inputName)
        XCTAssertNil(TodoMarks.value(.task, in: payload.todoSuggestionsRaw))
        XCTAssertEqual(TodoMarks.value(.remind, in: payload.todoSuggestionsRaw), "2026-12-03T09:00", "the other marks are shared")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: payload.encoded()) as? [String: Any])
        XCTAssertNil(json["inputName"])
        XCTAssertEqual(json["version"] as? Int, 1, "the payload stays the version earlier builds read")
        XCTAssertFalse(String(decoding: payload.encoded(), as: UTF8.self).contains("task-9"))
    }

    func testWhatComesInDoesNotTakeOrSetThem() {
        let mine = entry()
        // Someone else's version, as an earlier build wrote it: with their device name and task link.
        var theirs = SharedNotePayload(entry())
        theirs.id = mine.id
        theirs.title = "Call back"
        theirs.inputName = "Ben's Mac"
        theirs.todoSuggestionsRaw = TodoMarks.setting(.task, to: TaskLinkMark(accountID: "ben", listID: "l", taskID: "t").raw, in: theirs.todoSuggestionsRaw)
        let read = SharedNotePayload.decode(theirs.encoded())
        XCTAssertNil(read?.inputName, "not taken from an earlier build's payload either")
        XCTAssertNil(TodoMarks.value(.task, in: read?.todoSuggestionsRaw))

        theirs.apply(to: mine, bowlKey: bowlKey)
        XCTAssertEqual(mine.title, "Call back")
        XCTAssertEqual(mine.inputName, "Anna's iPhone Microphone", "mine stays")
        XCTAssertEqual(mine.taskLink?.taskID, "task-9", "my link stays")
        XCTAssertEqual(mine.mark(.remind), "2026-12-03T09:00")
        XCTAssertEqual(SharedNotePayload(mine).fingerprint, read?.fingerprint, "the same entry as the zone's: nothing to send")

        // A copy made from it has neither.
        let copy = Note()
        theirs.apply(to: copy, bowlKey: bowlKey)
        XCTAssertNil(copy.inputName)
        XCTAssertNil(copy.taskLink)
    }
}

// MARK: Text merged line by line: moved paragraphs, empty lines, and properties over random edits

extension BowlSharingMergeTests {
    private func merged(_ base: String, _ a: String, _ b: String) -> [String] {
        [SharedNoteMerge.mergeText(base: base, winner: a, loser: b), SharedNoteMerge.mergeText(base: base, winner: b, loser: a)]
    }

    /// The review's case: one side swaps the first and the last paragraph, the other lengthens the first. Before, the
    /// swap counted as two changed lines ("First" changed into "Third" and back), so ", longer" was lost, or "Third".
    func testSwappedParagraphsKeepWhatTheOtherSideChanged() {
        let base = "First paragraph.\n\nSecond paragraph.\n\nThird paragraph."
        let swapped = "Third paragraph.\n\nSecond paragraph.\n\nFirst paragraph."
        let longer = "First paragraph, longer.\n\nSecond paragraph.\n\nThird paragraph."
        XCTAssertEqual(merged(base, swapped, longer), Array(repeating: "Third paragraph.\n\nSecond paragraph.\n\nFirst paragraph, longer.", count: 2))

        // The first two swapped, against the first, the second, or both changed.
        let swapTwo = "Second paragraph.\n\nFirst paragraph.\n\nThird paragraph."
        XCTAssertEqual(merged(base, swapTwo, longer), Array(repeating: "Second paragraph.\n\nFirst paragraph, longer.\n\nThird paragraph.", count: 2))
        let second = "First paragraph.\n\nSecond paragraph, longer.\n\nThird paragraph."
        XCTAssertEqual(merged(base, swapTwo, second), Array(repeating: "Second paragraph, longer.\n\nFirst paragraph.\n\nThird paragraph.", count: 2))
        let both = "First paragraph, longer.\n\nSecond paragraph, longer.\n\nThird paragraph."
        XCTAssertEqual(merged(base, swapTwo, both), Array(repeating: "Second paragraph, longer.\n\nFirst paragraph, longer.\n\nThird paragraph.", count: 2))
        XCTAssertEqual(merged(base, swapped, both), Array(repeating: "Third paragraph.\n\nSecond paragraph, longer.\n\nFirst paragraph, longer.", count: 2))

        // The same paragraph twice: one of them changed, the text around it swapped.
        let twice = "Intro.\n\nSame.\n\nSame.\n\nEnd."
        XCTAssertEqual(merged(twice, "End.\n\nSame.\n\nSame.\n\nIntro.", "Intro.\n\nSame, edited.\n\nSame.\n\nEnd."),
                       Array(repeating: "End.\n\nSame, edited.\n\nSame.\n\nIntro.", count: 2))

        // Moved and changed on one side, changed on the other: nothing is lost, the two versions stand apart.
        let movedChanged = "Second paragraph.\n\nThird paragraph.\n\nFirst paragraph, moved."
        for result in merged(base, movedChanged, longer) {
            XCTAssertTrue(result.contains("First paragraph, moved.") && result.contains("First paragraph, longer."), result)
            XCTAssertFalse(result.contains("\n\n\n"), result)
        }
    }

    /// The same with subtasks: the first and the last of five swapped, the first ticked, deleted or renamed on the other side.
    func testSwappedSubtasksKeepWhatTheOtherSideDid() {
        let base = "- [ ] Milk\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [ ] Jam"
        let swapped = "- [ ] Jam\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [ ] Milk"
        XCTAssertEqual(merged(base, swapped, base.replacingOccurrences(of: "[ ] Milk", with: "[x] Milk")),
                       Array(repeating: "- [ ] Jam\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [x] Milk", count: 2))
        XCTAssertEqual(merged(base, swapped, "- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [ ] Jam"),
                       Array(repeating: "- [ ] Jam\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter", count: 2))
        XCTAssertEqual(merged(base, swapped, base.replacingOccurrences(of: "Milk", with: "Oat milk")),
                       Array(repeating: "- [ ] Jam\n- [ ] Bread\n- [ ] Eggs\n- [ ] Butter\n- [ ] Oat milk", count: 2))
    }

    /// The review's second case: both delete paragraphs next to each other, each with one empty line, not the same;
    /// an empty line at the start was left over. Empty lines now go with the paragraph before them.
    func testNoEmptyLineIsLeftOverOrLost() {
        let base = (0...6).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let a = "Paragraph 1.\n\nParagraph 3.\n\nAdded after 3.\n\nParagraph 4.\n\nParagraph 6."
        let b = "Paragraph 0.\n\nParagraph 2.\n\nParagraph 3.\n\nChanged 4 in round 43.\n\nParagraph 5.\n\nParagraph 6."
        XCTAssertEqual(merged(base, a, b), Array(repeating: "Paragraph 3.\n\nAdded after 3.\n\nChanged 4 in round 43.\n\nParagraph 6.", count: 2))

        // A paragraph appended on each side: both, apart; a subtask on each side: one under the other.
        XCTAssertEqual(SharedNoteMerge.mergeText(base: "Plan.", winner: "Plan.\n\nMine.", loser: "Plan.\n\nTheirs."), "Plan.\n\nMine.\n\nTheirs.")
        XCTAssertEqual(SharedNoteMerge.mergeText(base: "- [ ] Milk", winner: "- [ ] Milk\n- [ ] Jam", loser: "- [ ] Milk\n- [ ] Salt"),
                       "- [ ] Milk\n- [ ] Jam\n- [ ] Salt")
        // The last paragraph deleted on one side, one appended after it on the other: still apart.
        XCTAssertEqual(merged("One.\n\nTwo.\n\nThree.", "One.\n\nTwo.", "One.\n\nTwo.\n\nThree.\n\nFour."),
                       Array(repeating: "One.\n\nTwo.\n\nFour.", count: 2))
        // The same paragraph added on both sides at different places: once, at the later side's place.
        XCTAssertEqual(SharedNoteMerge.mergeText(base: "One.\n\nTwo.", winner: "New.\n\nOne.\n\nTwo.", loser: "One.\n\nTwo.\n\nNew."),
                       "New.\n\nOne.\n\nTwo.")
    }

    // MARK: Properties

    /// Thousands of random edits of small texts on two sides, each line of its own (`identity`): what one side wrote
    /// stays unless the later side changed the same line otherwise, what one deleted and the other left alone stays
    /// deleted, no line is doubled, no empty line made up, and one side's text alone comes out as it is.
    func testMergedTextsKeepTheirPropertiesOverRandomEdits() {
        var random = SeededRandom(seed: 20261202)
        for round in 0..<4000 {
            let base = RandomText.base(&random)
            let a = base.edited(&random), b = base.edited(&random)
            let label = "round \(round)\nbase: \(base.text.debugDescription)\nA: \(a.text.debugDescription)\nB: \(b.text.debugDescription)"
            checkCommon(base.text, a.text, b.text, label)
            for (winner, loser) in [(a, b), (b, a)] {
                let result = SharedNoteMerge.mergeText(base: base.text, winner: winner.text, loser: loser.text)
                let lines = result.components(separatedBy: "\n")
                let keys = Set(lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(RandomText.key))
                let message = "\(label)\nwinner: \(winner === a ? "A" : "B")\nresult: \(result.debugDescription)"
                for (side, other, otherIsLater) in [(winner, loser, false), (loser, winner, true)] {
                    for item in side.items {
                        let was = base.item(item.id)
                        if was == nil || RandomText.key(item.text) != RandomText.key(was!.text) {
                            // Written here: it stays, unless the later side changed the same line otherwise.
                            if otherIsLater, let was, let theirs = other.item(item.id),
                               RandomText.key(theirs.text) != RandomText.key(was.text) { continue }
                            XCTAssertTrue(keys.contains(RandomText.key(item.text)), "lost \(item.text)\n\(message)")
                        } else if let was, item.text != was.text, other.item(item.id).map({ $0.text == was.text }) ?? true {
                            // Only ticked here, left alone or deleted there: it stays ticked.
                            XCTAssertTrue(lines.contains(item.text), "tick lost \(item.text)\n\(message)")
                        }
                    }
                    // Deleted here, left alone there: gone.
                    for was in base.items where side.item(was.id) == nil && other.item(was.id)?.text == was.text {
                        XCTAssertFalse(keys.contains(RandomText.key(was.text)), "came back \(was.text)\n\(message)")
                    }
                }
            }
        }
    }

    /// Random edits of texts made of a few lines that recur, empty lines among them: the properties that do not need
    /// to tell lines apart, and the same result on both devices through `SharedNoteMerge.merge`.
    func testMergedTextsWithRecurringLinesKeepTheirProperties() {
        var random = SeededRandom(seed: 4711)
        for round in 0..<4000 {
            let base = RandomText.recurring(&random, count: Int.random(in: 0...7, using: &random))
            let a = RandomText.editedRecurring(base, &random), b = RandomText.editedRecurring(base, &random)
            let label = "round \(round)\nbase: \(base.debugDescription)\nA: \(a.debugDescription)\nB: \(b.debugDescription)"
            checkCommon(base, a, b, label)
            if round % 10 == 0 { checkBothDevices(base, a, b, label) }
        }
        var other = SeededRandom(seed: 99)
        for _ in 0..<300 {
            let base = RandomText.base(&other)
            checkBothDevices(base.text, base.edited(&other).text, base.edited(&other).text, base.text)
        }
    }

    /// What holds for any three texts.
    private func checkCommon(_ base: String, _ a: String, _ b: String, _ label: String) {
        // One side alone, or both the same: exactly that text.
        for side in [a, b] {
            XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: side, loser: base), side, label)
            XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: base, loser: side), side, label)
            XCTAssertEqual(SharedNoteMerge.mergeText(base: base, winner: side, loser: side), side, label)
        }
        for (winner, loser) in [(a, b), (b, a)] {
            let result = SharedNoteMerge.mergeText(base: base, winner: winner, loser: loser)
            let message = "\(label)\nwinner: \(winner == a ? "A" : "B")\nresult: \(result.debugDescription)"
            // No line more often than in the side that has it most often.
            let counts = [result, a, b].map(RandomText.counts)
            for (key, n) in counts[0] {
                XCTAssertLessThanOrEqual(n, max(counts[1][key] ?? 0, counts[2][key] ?? 0), "\(key) too often\n\(message)")
            }
            // No run of empty lines longer than a side wrote (one, where only the base had one).
            let allowed = max(RandomText.emptyRun(a), RandomText.emptyRun(b), min(1, RandomText.emptyRun(base)))
            XCTAssertLessThanOrEqual(RandomText.emptyRun(result), allowed, "empty lines made up\n\(message)")
            // Paragraphs that stand apart in all three texts stay apart (a list of the base the sides cut down to one
            // line each keeps its lines together).
            if [base, a, b].allSatisfy(RandomText.isApart), [base, a, b].contains(where: { RandomText.lineCount($0) > 1 }) {
                XCTAssertTrue(RandomText.isApart(result), "paragraphs run together\n\(message)")
            }
        }
    }

    /// Each device merges the other's version into its own: the same text, the later side's merge.
    private func checkBothDevices(_ baseText: String, _ a: String, _ b: String, _ label: String) {
        let note = entry()
        note.text = baseText
        let base = SharedNotePayload(note)
        let later = theirs(of: base, minutes: 2) { $0.text = a }, earlier = theirs(of: base, minutes: 1) { $0.text = b }
        let here = SharedNoteMerge.merge(local: later, incoming: earlier, base: SharedNoteBase(base))?.text
        let there = SharedNoteMerge.merge(local: earlier, incoming: later, base: SharedNoteBase(base))?.text
        XCTAssertEqual(here, there, label)
        if !baseText.isEmpty, baseText.utf8.count <= SharedNoteBaseTexts.limit {
            XCTAssertEqual(here, SharedNoteMerge.mergeText(base: baseText, winner: a, loser: b), label)
        }
    }
}

/// A random number generator that gives the same numbers for the same seed (SplitMix64).
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Small random texts: lines of their own (a paragraph or a subtask of two random words, with the empty lines after
/// it), and edits of them as a person makes them.
private final class RandomText {
    struct Item { var id: Int; var text: String; var gap: [String] }
    var head: [String] = []
    var items: [Item] = []
    var tail: [String] = []
    nonisolated(unsafe) private static var nextID = 0

    var text: String {
        var lines = head
        for (k, item) in items.enumerated() {
            lines.append(item.text)
            if k < items.count - 1 { lines += item.gap }
        }
        if !items.isEmpty { lines += tail }
        return lines.joined(separator: "\n")
    }

    func item(_ id: Int) -> Item? { items.first { $0.id == id } }

    private static func word(_ random: inout SeededRandom) -> String {
        String((0..<4).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement(using: &random)! })
    }

    private static func fresh(_ random: inout SeededRandom, subtask: Bool, gap: [String]) -> Item {
        nextID += 1
        let words = "\(word(&random)) \(word(&random))"
        return Item(id: nextID, text: subtask ? "- [ ] \(words)" : words.capitalized, gap: gap)
    }

    private static func gap(_ random: inout SeededRandom, list: Bool) -> [String] {
        switch Int.random(in: 0..<10, using: &random) {
        case 0: return list ? [""] : []
        case 1: return list ? [] : ["", ""]
        default: return list ? [] : [""]
        }
    }

    static func base(_ random: inout SeededRandom) -> RandomText {
        let text = RandomText()
        let list = Bool.random(using: &random)
        for _ in 0..<Int.random(in: 0...6, using: &random) {
            text.items.append(fresh(&random, subtask: list || Int.random(in: 0..<5, using: &random) == 0, gap: gap(&random, list: list)))
        }
        if Int.random(in: 0..<8, using: &random) == 0 { text.head = [""] }
        if Int.random(in: 0..<4, using: &random) == 0 { text.tail = [""] }
        return text
    }

    func edited(_ random: inout SeededRandom) -> RandomText {
        let copy = RandomText()
        copy.head = head
        copy.items = items
        copy.tail = tail
        let list = items.contains { $0.text.hasPrefix("- [") }
        for _ in 0..<Int.random(in: 0...3, using: &random) {
            let at = Int.random(in: 0...copy.items.count, using: &random)
            let some = copy.items.isEmpty ? nil : Int.random(in: 0..<copy.items.count, using: &random)
            switch Int.random(in: 0..<7, using: &random) {
            case 0:
                copy.items.insert(Self.fresh(&random, subtask: list, gap: Self.gap(&random, list: list)), at: at)
            case 1:
                if let some { copy.items.remove(at: some) }
            case 2, 3:
                if let some { copy.items[some].text += " " + Self.word(&random) }
            case 4:
                if let some {
                    let item = copy.items.remove(at: some)
                    copy.items.insert(item, at: Int.random(in: 0...copy.items.count, using: &random))
                }
            case 5:
                if let some {
                    let text = copy.items[some].text
                    if text.hasPrefix("- [ ]") { copy.items[some].text = "- [x]" + text.dropFirst(5) }
                    else if text.hasPrefix("- [x]") { copy.items[some].text = "- [ ]" + text.dropFirst(5) }
                }
            default:
                if let some { copy.items[some].gap = copy.items[some].gap.isEmpty ? [""] : [] }
                else { copy.tail = copy.tail.isEmpty ? [""] : [] }
            }
        }
        return copy
    }

    // Texts of lines that recur.

    private static let vocabulary = ["Milk", "Bread", "Eggs", "Jam", "Milk and honey", "- [ ] Milk", "- [x] Milk",
                                     "- [ ] Salt", "- [ ] Salt and pepper", "", "", "", "  "]

    static func recurring(_ random: inout SeededRandom, count: Int) -> String {
        (0..<count).map { _ in vocabulary.randomElement(using: &random)! }.joined(separator: "\n")
    }

    static func editedRecurring(_ text: String, _ random: inout SeededRandom) -> String {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        for _ in 0..<Int.random(in: 0...3, using: &random) {
            let at = Int.random(in: 0...lines.count, using: &random)
            let some = lines.isEmpty ? nil : Int.random(in: 0..<lines.count, using: &random)
            switch Int.random(in: 0..<5, using: &random) {
            case 0: lines.insert(vocabulary.randomElement(using: &random)!, at: at)
            case 1: if let some { lines.remove(at: some) }
            case 2: if let some { lines[some] = vocabulary.randomElement(using: &random)! }
            case 3:
                if let some {
                    let line = lines.remove(at: some)
                    lines.insert(line, at: Int.random(in: 0...lines.count, using: &random))
                }
            default:
                if let some {
                    if lines[some].hasPrefix("- [ ]") { lines[some] = "- [x]" + lines[some].dropFirst(5) }
                    else if lines[some].hasPrefix("- [x]") { lines[some] = "- [ ]" + lines[some].dropFirst(5) }
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // Measures.

    /// A line apart from its tick.
    static func key(_ line: String) -> String {
        line.replacingOccurrences(of: "- [x]", with: "- [ ]")
    }

    static func counts(_ text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for line in text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            counts[key(line), default: 0] += 1
        }
        return counts
    }

    /// The longest run of empty lines.
    static func emptyRun(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var longest = 0, run = 0
        for line in text.components(separatedBy: "\n") {
            run = line.trimmingCharacters(in: .whitespaces).isEmpty ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    static func lineCount(_ text: String) -> Int {
        text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    /// No two lines that are not empty next to each other.
    static func isApart(_ text: String) -> Bool {
        let full = text.components(separatedBy: "\n").map { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return !zip(full, full.dropFirst()).contains { $0 && $1 }
    }
}
