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
        XCTAssertNil(base.text, "kept as a hash only")
        XCTAssertEqual(base.groups.count, SharedNoteMerge.groups.count)
        XCTAssertLessThan(base.groups.values.map(\.count).max() ?? 0, 20)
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
