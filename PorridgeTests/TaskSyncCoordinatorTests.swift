import SwiftData
import XCTest
@testable import Porridge

/// When the to-do sync runs and what Settings will show of it: triggers made one run, nothing without a synced list
/// (not even a look at Reminders), the lease, pauses with Delete and Keep, Reminders' echo, the preview of a list.
/// Against `FakeReminderBackend` and an in-memory store; never the real Reminders or iCloud.
@MainActor
final class TaskSyncCoordinatorTests: XCTestCase {
    private var context: ModelContext!
    private var backend: FakeReminderBackend!
    private var cloud: MemoryKeyValueSync!
    private var folder: URL!
    private var backendsMade = 0
    private var storeError: String?

    override func setUp() async throws {
        context = try TestStore.context()
        backend = FakeReminderBackend()
        cloud = MemoryKeyValueSync()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TaskSyncCoordinatorTests-\(UUID().uuidString)")
        backendsMade = 0
        storeError = nil
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func coordinator(device: String = "phone", delays: TaskSyncCoordinator.Delays? = nil) -> TaskSyncCoordinator {
        let defaults = UserDefaults(suiteName: "TaskSyncCoordinatorTests-\(UUID().uuidString)")!
        var fast = TaskSyncCoordinator.Delays()
        fast.launch = .milliseconds(20)
        fast.active = .milliseconds(20)
        fast.save = .milliseconds(80)
        fast.remote = .milliseconds(80)
        fast.reminders = .milliseconds(80)
        fast.immediate = .milliseconds(10)
        fast.maxWait = .seconds(5)
        fast.echo = 0.3
        let environment = TaskSyncCoordinator.Environment(
            isEnabled: true,
            settings: TaskSyncSettingsStore(defaults: defaults, cloud: cloud),
            deviceID: device, deviceName: device.capitalized, linkFolder: folder,
            makeAppleBackend: { [unowned self] in
                backendsMade += 1
                return backend
            },
            appleAccessStatus: { [unowned self] in backend.access },
            storeError: { [unowned self] in storeError },
            delays: delays ?? fast,
            observesApp: false
        )
        return TaskSyncCoordinator(environment: environment)
    }

    private func mapInbox(_ sync: TaskSyncCoordinator) {
        sync.settings.setMapping(ListMapping().setting(account: SyncAccount.appleID, list: "R-inbox", title: "Reminders", target: TaskSyncBowl.inbox))
    }

    @discardableResult
    private func todo(_ title: String) -> Note {
        let note = Note()
        note.title = title
        note.source = .note
        note.todoState = .open
        context.insert(note)
        try? context.save()
        return note
    }

    private func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    // MARK: Nothing without a list

    func testNothingRunsAndRemindersIsNotTouchedWithoutASyncedList() async {
        let sync = coordinator()
        sync.start(context: context)
        todo("Not synced")
        sync.schedule(.save)
        sync.remindersChanged()
        await sync.runAll()
        await wait(150)
        XCTAssertEqual(sync.runCount, 0)
        XCTAssertEqual(backendsMade, 0, "no store of Reminders is even made")
        XCTAssertTrue(sync.scheduledReasons.isEmpty)
    }

    func testNoRunOnAStoreThatFailedToOpen() async {
        storeError = "broken"
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        await sync.runAll()
        XCTAssertEqual(sync.runCount, 0)
    }

    // MARK: Triggers

    func testABurstOfSavesMakesOneRun() async {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        for i in 1...5 {
            todo("Burst \(i)")
            sync.localSaved()
            await wait(20)
        }
        XCTAssertEqual(sync.runCount, 0, "still waiting for the burst to end")
        await wait(250)
        XCTAssertEqual(sync.runCount, 1)
        XCTAssertEqual(backend.records.count, 5)
    }

    func testABurstWaitsAtMostMaxWait() async {
        var delays = TaskSyncCoordinator.Delays()
        delays.launch = .seconds(10)
        delays.save = .milliseconds(100)
        delays.maxWait = .milliseconds(250)
        let sync = coordinator(delays: delays)
        mapInbox(sync)
        sync.start(context: context)
        for _ in 1...8 {
            sync.localSaved()
            await wait(50)
        }
        XCTAssertGreaterThanOrEqual(sync.runCount, 1, "saves every 50 ms do not put the run off for ever")
    }

    func testRemindersEchoOfAnOwnRunIsIgnored() async {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        todo("Echo")
        await sync.runAll()
        XCTAssertEqual(backend.records.count, 1)
        sync.remindersChanged()
        XCTAssertFalse(sync.scheduledReasons.contains(.reminders), "the notice right after our own write is its echo")
        await wait(400)
        sync.remindersChanged()
        XCTAssertTrue(sync.scheduledReasons.contains(.reminders), "a later one is a change in Reminders")
    }

    // MARK: Lease

    func testAnotherDeviceHoldingTheLeaseMeansNoRunHere() async {
        let mac = coordinator(device: "mac")
        mapInbox(mac)
        XCTAssertTrue(mac.settings.claimLease(account: SyncAccount.appleID, device: "mac", name: "Mac"))
        let phone = coordinator(device: "phone")
        mapInbox(phone)
        phone.start(context: context)
        await phone.runAll()
        XCTAssertEqual(phone.runCount, 0)
        XCTAssertEqual(phone.statuses[SyncAccount.appleID]?.heldBy, "Mac")
        XCTAssertEqual(phone.statuses[SyncAccount.appleID]?.line(), "Syncs on Mac")
    }

    // MARK: Access

    func testWithoutAccessNothingIsReadOrAsked() async {
        backend.access = .denied
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        todo("No access")
        await sync.runAll()
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.outcome, .failed(.unauthorized))
        XCTAssertEqual(backend.saves, 0)
        XCTAssertEqual(sync.runCount, 0)
        let lists = await sync.lists(account: SyncAccount.appleID)
        XCTAssertNil(lists)
    }

    // MARK: Pause and Review

    private func pausedSync() async -> TaskSyncCoordinator {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        for i in 1...6 { todo("Paused \(i)") }
        await sync.runAll()
        for record in backend.records.values { try? backend.remove(id: record.localID) }
        await sync.runAll()
        return sync
    }

    func testPausedDeletionsGoAheadOnceConfirmed() async {
        let sync = await pausedSync()
        let pause = sync.statuses[SyncAccount.appleID]?.pauses.first
        XCTAssertEqual(pause?.counts, ListPause(listID: "R-inbox", toTrash: 6, toDelete: 0))
        XCTAssertEqual(pause?.items.count, 6)
        let notes = try! context.fetch(FetchDescriptor<Note>())
        XCTAssertTrue(notes.allSatisfy { $0.deletedAt == nil })
        sync.confirmPause(account: SyncAccount.appleID, list: "R-inbox")
        await wait(150)
        XCTAssertTrue(notes.allSatisfy { $0.deletedAt != nil }, "Delete: into Recently Deleted")
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.pauses, [])
        // The confirmation held for that run only.
        for i in 1...6 { todo("Again \(i)") }
        await sync.runAll()
        for record in backend.records.values { try? backend.remove(id: record.localID) }
        await sync.runAll()
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.pauses.count, 1)
    }

    func testKeepSendsTheTodosAgain() async {
        let sync = await pausedSync()
        sync.keepPaused(account: SyncAccount.appleID, list: "R-inbox")
        await wait(150)
        let notes = try! context.fetch(FetchDescriptor<Note>())
        XCTAssertTrue(notes.allSatisfy { $0.deletedAt == nil }, "Keep: nothing deleted")
        XCTAssertEqual(backend.records.count, 6, "the reminders are made again")
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.pauses, [])
    }

    func testKeepSendsADoneTodoAgainToo() async {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        let notes = (1...6).map { todo("Mixed \($0)") }
        await sync.runAll()
        notes[0].todoState = .done
        notes[0].todoDoneAt = Date()
        try? context.save()
        await sync.runAll()
        for record in backend.records.values { try? backend.remove(id: record.localID) }
        await sync.runAll()
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.pauses.first?.toTrash, 6)
        sync.keepPaused(account: SyncAccount.appleID, list: "R-inbox")
        await wait(200)
        XCTAssertEqual(backend.records.count, 6, "the done one comes back too (test run on afc0fe8)")
        XCTAssertEqual(backend.records.values.filter(\.isDone).count, 1)
    }

    func testKeepBringsTodosDeletedInPorridgeBack() async {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        let notes = (1...6).map { todo("Back \($0)") }
        await sync.runAll()
        for note in notes { NoteStore.trash(note, in: context) }
        await sync.runAll()
        XCTAssertEqual(sync.statuses[SyncAccount.appleID]?.pauses.first?.counts, ListPause(listID: "R-inbox", toTrash: 0, toDelete: 6))
        sync.keepPaused(account: SyncAccount.appleID, list: "R-inbox")
        await wait(150)
        XCTAssertTrue(notes.allSatisfy { $0.deletedAt == nil }, "back from Recently Deleted")
        XCTAssertEqual(backend.records.count, 6)
    }

    // MARK: Status and preview

    func testStatusLine() async {
        let sync = coordinator()
        mapInbox(sync)
        sync.start(context: context)
        todo("One")
        todo("Two")
        await sync.runAll()
        let status = sync.statuses[SyncAccount.appleID]
        XCTAssertEqual(status?.lists, 1)
        XCTAssertEqual(status?.todos, 2)
        XCTAssertEqual(status?.line(), "Synced just now · 1 list · 2 to-dos")
    }

    func testPreviewBeforeTheFirstRun() async {
        let sync = coordinator()
        sync.start(context: context)
        todo("Both sides")
        todo("Only here")
        backend.put(ReminderRecord(listID: "R-inbox", title: "Both sides"))
        backend.put(ReminderRecord(listID: "R-inbox", title: "Only there"))
        backend.put(ReminderRecord(listID: "R-inbox", title: "Done there", isDone: true))
        let preview = await sync.preview(account: SyncAccount.appleID, list: "R-inbox", target: TaskSyncBowl.inbox)
        XCTAssertEqual(preview, ListPreview(link: 1, importing: 1, export: 1))
        XCTAssertEqual(backend.saves, 0, "a preview writes nothing")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Note>()).count, 2)
    }

    func testSettingTheLastListOffGivesTheLeaseUp() async {
        let sync = coordinator()
        sync.start(context: context)
        let granted = await sync.setList(account: SyncAccount.appleID, list: "R-inbox", title: "Reminders", target: TaskSyncBowl.inbox)
        XCTAssertTrue(granted)
        await sync.runAll()
        XCTAssertEqual(sync.settings.lease(account: SyncAccount.appleID)?.device, "phone")
        await sync.setList(account: SyncAccount.appleID, list: "R-inbox", title: "Reminders", target: nil)
        XCTAssertNil(sync.settings.lease(account: SyncAccount.appleID))
        XCTAssertTrue(sync.activeAccounts.isEmpty)
    }
}
