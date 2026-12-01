import SwiftData
import XCTest
@testable import Porridge

/// The pieces of the to-do sync without a run: notes and checklists, repeat rules, priority, a to-do's fields, the
/// three-way merge, the mapping of lists to bowls, accounts, the lease, the marks and the link file.
@MainActor
final class TaskSyncMappingTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Notes

    func testNotesCompareInOneForm() {
        XCTAssertEqual(TaskNotes.canonical("* [X] a  \r\n\t+ [ ] b\n☐ c\n☑ d\n✓ e\n\n"), "- [x] a\n  - [ ] b\n- [ ] c\n- [x] d\n- [x] e")
        XCTAssertEqual(TaskNotes.canonical("\n\ntext \n"), "text")
        XCTAssertEqual(TaskNotes.canonical("```\n☐ code \n```"), "```\n☐ code\n```", "code blocks keep their boxes")
        XCTAssertEqual(TaskNotes.canonical("1. [ ] numbered"), "- [ ] numbered")
    }

    func testPlainNotesRoundTrip() {
        let markdown = "Intro\n- [ ] one\n  - [x] two\n- [ ] three"
        let plain = TaskNotes.plainNotes(markdown)
        XCTAssertEqual(plain, "Intro\n☐ one\n  ☑ two\n☐ three")
        XCTAssertEqual(TaskNotes.markdown(fromPlainNotes: plain), markdown)
    }

    // MARK: Repeat, priority

    func testRepeatRules() {
        XCTAssertEqual(TaskRRule.read("FREQ=WEEKLY;INTERVAL=2", due: "2027-01-04"), .simple("week:2"))
        XCTAssertEqual(TaskRRule.read("RRULE:FREQ=DAILY", due: nil), .simple("day:1"))
        XCTAssertEqual(TaskRRule.read("FREQ=MONTHLY;BYMONTHDAY=31", due: "2027-01-31"), .simple("month:1:31"))
        XCTAssertEqual(TaskRRule.read("FREQ=MONTHLY", due: "2027-01-15"), .simple("month:1:15"), "monthly on the due day")
        XCTAssertEqual(TaskRRule.read("FREQ=YEARLY;BYMONTH=3", due: "2027-03-02"), .simple("year:1:2"))
        XCTAssertEqual(TaskRRule.read("FREQ=WEEKLY;BYDAY=MO,WE", due: nil), .unmapped("FREQ=WEEKLY;BYDAY=MO,WE"))
        XCTAssertEqual(TaskRRule.read("FREQ=DAILY;COUNT=3", due: nil), .unmapped("FREQ=DAILY;COUNT=3"))
        XCTAssertEqual(TaskRRule.read("FREQ=HOURLY", due: nil), .unmapped("FREQ=HOURLY"))
        XCTAssertEqual(TaskRRule.write(TodoRepeat(unit: .month, interval: 1, anchorDay: 31)), "FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=31")
        XCTAssertEqual(TaskRRule.write(.everyDays(3)), "FREQ=DAILY;INTERVAL=3")
    }

    func testPriorityNumbers() {
        XCTAssertEqual(TaskPriorityNumber.number("high"), 1)
        XCTAssertEqual(TaskPriorityNumber.number("medium"), 5)
        XCTAssertEqual(TaskPriorityNumber.number("low"), 9)
        XCTAssertEqual(TaskPriorityNumber.number(nil), 0)
        XCTAssertEqual(TaskPriorityNumber.priority(3), "high")
        XCTAssertEqual(TaskPriorityNumber.priority(5), "medium")
        XCTAssertEqual(TaskPriorityNumber.priority(7), "low")
        XCTAssertNil(TaskPriorityNumber.priority(0))
    }

    // MARK: A to-do's fields

    func testFieldsOfATodoAndBack() throws {
        let context = try TestStore.context()
        let note = Note()
        note.title = "Dentist"
        note.text = "* [ ] bring card"
        note.todoState = .open
        note.todoDueDay = "2027-01-08"
        note.setMark(.remind, "2027-01-08T15:00")
        note.todoPriority = .medium
        note.todoRepeat = .yearly
        context.insert(note)
        let fields = TaskFields(note: note)
        XCTAssertEqual(fields, TaskFields(title: "Dentist", notes: "- [ ] bring card", due: .dayTime(day: "2027-01-08", hour: 15, minute: 0),
                                          priority: "medium", repeatRule: .simple("year:1")))

        var changed = fields
        changed.due = .day("2027-01-09")
        changed.priority = nil
        changed.title = "Dentist!"
        XCTAssertTrue(note.applyTaskFields(changed, changed: [.due, .priority, .title], now: t0))
        XCTAssertEqual(note.todoDue, "2027-01-09")
        XCTAssertNil(note.mark(.remind), "a due day without a time takes the reminder away")
        XCTAssertNil(note.todoPriority)
        XCTAssertEqual(note.title, "Dentist!")
        XCTAssertEqual(note.text, "* [ ] bring card", "a field not named is not touched")
        XCTAssertFalse(note.applyTaskFields(changed, changed: [.due, .priority, .title], now: t0), "nothing new: no change")
    }

    func testRolledOver() {
        let fields = TaskFields(title: "Plants", notes: "- [x] water", isDone: true, due: .dayTime(day: "2027-01-04", hour: 8, minute: 0),
                                repeatRule: .simple("week:1"))
        let next = fields.rolledOver(today: "2027-01-05")
        XCTAssertEqual(next?.due, .dayTime(day: "2027-01-11", hour: 8, minute: 0))
        XCTAssertEqual(next?.isDone, false)
        XCTAssertEqual(next?.notes, "- [ ] water")
        XCTAssertNil(TaskFields(title: "Once").rolledOver(today: "2027-01-05"))
    }

    // MARK: Merge

    private let caps: TaskCapabilities = [.dueTime, .priority, .recurrence, .entryMark]

    func testMergeTakesWhatChangedOnOneSide() {
        let base = TaskFields(title: "A", notes: "x", due: .day("2027-01-01"))
        var local = base
        local.title = "A2"
        var remote = base
        remote.due = .day("2027-01-02")
        let merge = TaskSyncPlanner.merge(local: local, remote: remote, base: base, remoteBase: base, capabilities: caps, today: "2027-01-01")
        XCTAssertEqual(merge.fields.title, "A2")
        XCTAssertEqual(merge.fields.due, .day("2027-01-02"))
        XCTAssertEqual(merge.toLocal, [.due])
        XCTAssertTrue(merge.toRemote)
    }

    func testMergeWithoutChangesDoesNothing() {
        let base = TaskFields(title: "A")
        let merge = TaskSyncPlanner.merge(local: base, remote: base, base: base, remoteBase: base, capabilities: caps, today: "2027-01-01")
        XCTAssertEqual(merge.toLocal, [])
        XCTAssertFalse(merge.toRemote)
    }

    func testMergeComparesTheTaskWithItsOwnEcho() {
        // The provider kept the notes differently: unchanged since then, so nothing goes back.
        let base = TaskFields(title: "A", notes: "x")
        let echo = TaskFields(title: "A", notes: "x (kept)")
        let merge = TaskSyncPlanner.merge(local: base, remote: echo, base: base, remoteBase: echo, capabilities: caps, today: "2027-01-01")
        XCTAssertEqual(merge.toLocal, [])
        XCTAssertFalse(merge.toRemote)
    }

    func testMergeWithoutTimeKeepsTheTodosTime() {
        let base = TaskFields(title: "A", due: .dayTime(day: "2027-01-01", hour: 9, minute: 30))
        var remote = base.projected([])
        remote.due = .day("2027-01-03")
        let merge = TaskSyncPlanner.merge(local: base, remote: remote, base: base, remoteBase: base.projected([]), capabilities: [], today: "2027-01-01")
        XCTAssertEqual(merge.fields.due, .dayTime(day: "2027-01-03", hour: 9, minute: 30))
    }

    func testPayloadNeverWritesARuleAndKeepsOneItCannotRead() {
        let local = TaskFields(title: "A", repeatRule: .simple("week:1"))
        XCTAssertNil(TaskSyncPlanner.remotePayload(local, current: TaskFields(title: "A", repeatRule: .simple("week:1"))).repeatRule)
        let plain = TaskFields(title: "B")
        XCTAssertEqual(TaskSyncPlanner.remotePayload(plain, current: TaskFields(title: "B", repeatRule: .unmapped("FREQ=WEEKLY;BYDAY=MO"))).repeatRule,
                       .unmapped("FREQ=WEEKLY;BYDAY=MO"))
    }

    // MARK: Lists to bowls

    func testMappingMergesRowByRowTheLaterWins() {
        let a = ListMapping().setting(account: "x", list: "1", title: "One", target: "inbox", now: t0)
            .setting(account: "x", list: "2", title: "Two", target: "B", now: t0)
        let b = ListMapping().setting(account: "x", list: "1", title: "One", target: nil, now: t0.addingTimeInterval(10))
            .setting(account: "x", list: "3", title: "Three", target: "C", now: t0)
        let merged = ListMapping.merged(a, b)
        XCTAssertNil(merged.target(account: "x", list: "1"), "turned off later on the other device")
        XCTAssertEqual(merged.target(account: "x", list: "2"), "B")
        XCTAssertEqual(merged.target(account: "x", list: "3"), "C")
        XCTAssertEqual(ListMapping.merged(a, b), ListMapping.merged(b, a), "the same on every device")
    }

    func testPrimaryListOfABowl() {
        var mapping = ListMapping().setting(account: "x", list: "1", title: "One", target: "B", now: t0)
        XCTAssertEqual(mapping.primaryList(forBowl: "B")?.listID, "1", "the only list is the primary one")
        mapping = mapping.setting(account: "x", list: "2", title: "Two", target: "B", now: t0)
        XCTAssertEqual(mapping.primaryList(forBowl: "B")?.listID, "1", "a second one does not take over")
        mapping = mapping.setting(account: "x", list: "2", title: "Two", target: "B", primary: true, now: t0)
        XCTAssertEqual(mapping.primaryList(forBowl: "B")?.listID, "2")
        XCTAssertEqual(mapping.rows.values.filter(\.isPrimary).count, 1)
        XCTAssertNil(mapping.primaryList(forBowl: "inbox"))
        XCTAssertEqual(mapping.syncedLists(account: "x").map(\.listID), ["1", "2"])
    }

    func testAccountsMergeAndKeepTombstones() {
        var a = SyncAccountList()
        a.accounts["n"] = SyncAccount(id: "n", kind: .caldav, name: "Nextcloud", serverURL: URL(string: "https://cloud.example"),
                                      username: "me", changedAt: t0)
        var b = SyncAccountList()
        var removed = a.accounts["n"]!
        removed.isRemoved = true
        removed.changedAt = t0.addingTimeInterval(1)
        b.accounts["n"] = removed
        b.accounts[SyncAccount.appleID] = .apple()
        let merged = SyncAccountList.merged(a, b)
        XCTAssertEqual(merged.active.map(\.id), [SyncAccount.appleID])
        XCTAssertEqual(merged.accounts["n"]?.isRemoved, true)
    }

    // MARK: Lease

    func testOneDeviceAtATime() {
        let lease = TaskSyncLease.claim(nil, device: "phone", now: t0)
        XCTAssertNotNil(lease)
        XCTAssertNil(TaskSyncLease.claim(lease, device: "mac", now: t0.addingTimeInterval(60)), "the Mac waits")
        XCTAssertNotNil(TaskSyncLease.claim(lease, device: "phone", now: t0.addingTimeInterval(60)), "the holder renews")
        XCTAssertEqual(TaskSyncLease.claim(lease, device: "mac", now: t0.addingTimeInterval(TaskSyncLease.length + 1))?.device, "mac",
                       "once it ran out another device takes over")
    }

    // MARK: Storage

    func testSettingsFollowOtherDevices() {
        let cloud = MemoryKeyValueSync()
        let defaults = UserDefaults(suiteName: "TaskSyncMappingTests-\(UUID().uuidString)")!
        let store = TaskSyncSettingsStore(defaults: defaults, cloud: cloud)
        store.setMapping(ListMapping().setting(account: "x", list: "1", title: "One", target: "inbox", now: t0))
        let other = ListMapping().setting(account: "x", list: "2", title: "Two", target: "B", now: t0)
        cloud.changeExternally(TaskSyncSettingsStore.mappingKey, try! JSONEncoder().encode(other))
        XCTAssertEqual(store.mapping.target(account: "x", list: "1"), "inbox")
        XCTAssertEqual(store.mapping.target(account: "x", list: "2"), "B")
        XCTAssertTrue(store.claimLease(account: "x", device: "phone", now: t0))
        let mac = TaskSyncSettingsStore(defaults: UserDefaults(suiteName: "TaskSyncMappingTests-\(UUID().uuidString)")!, cloud: cloud)
        XCTAssertFalse(mac.claimLease(account: "x", device: "mac", now: t0.addingTimeInterval(5)))
        store.releaseLease(account: "x", device: "phone")
        XCTAssertTrue(mac.claimLease(account: "x", device: "mac", now: t0.addingTimeInterval(6)))
    }

    func testMarkOnTheEntry() throws {
        let mark = TaskLinkMark(accountID: "apple", listID: "a|b", taskID: "x%y")
        XCTAssertEqual(TaskLinkMark(raw: mark.raw), mark)
        XCTAssertNil(TaskLinkMark(raw: "only|two"))
        let context = try TestStore.context()
        let note = Note()
        note.todoState = .open
        context.insert(note)
        note.taskLink = mark
        XCTAssertEqual(note.taskLink, mark)
        XCTAssertTrue(TodoMark.known.contains(.task))
        note.clearTodoMarks()
        XCTAssertNil(note.taskLink, "a note is linked to no task")
    }

    func testLinkFileKeepsWhatThisDeviceKnows() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TaskLinkStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TaskLinkStore(folder: folder, account: "apple")
        XCTAssertEqual(store.load(), TaskLinkFile())
        var file = TaskLinkFile()
        let id = UUID()
        file.links[id] = TaskLink(noteID: id, listID: "L", taskID: "T", etag: "1", base: TaskFields(title: "A"),
                                  remoteBase: TaskFields(title: "A"), baseBowl: "inbox", syncedAt: t0)
        file.cursors["L"] = .token("abc")
        store.save(file)
        XCTAssertEqual(TaskLinkStore(folder: folder, account: "apple").load(), file)
    }
}
