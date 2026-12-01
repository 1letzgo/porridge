import SwiftData
import XCTest
@testable import Porridge

/// Reminders in memory, as `EventKitReminderBackend` would read and write them: never the real Reminders.
@MainActor
final class FakeReminderBackend: ReminderBackend {
    var access: ReminderAccess = .granted
    var listInfos: [ReminderListInfo] = [
        ReminderListInfo(id: "R-inbox", title: "Reminders", isWritable: true, sourceTitle: "iCloud"),
        ReminderListInfo(id: "R-work", title: "Work", isWritable: true, sourceTitle: "iCloud"),
        ReminderListInfo(id: "R-sub", title: "Holidays", isWritable: false, sourceTitle: "Subscribed"),
    ]
    private(set) var records: [String: ReminderRecord] = [:]
    private(set) var saves = 0
    private var counter = 0
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    func lists() -> [ReminderListInfo] { listInfos }

    func reminders(inList id: String) async -> [ReminderRecord] {
        records.values.filter { $0.listID == id }.sorted { $0.localID < $1.localID }
    }

    func reminder(withID id: String) -> ReminderRecord? {
        records[id] ?? records.values.first { $0.externalID == id }
    }

    func save(_ record: ReminderRecord, clearRules: Bool) throws -> ReminderRecord {
        saves += 1
        var saved = record
        if saved.localID.isEmpty {
            counter += 1
            saved.localID = "local-\(counter)"
            saved.externalID = "ext-\(counter)"
            saved.created = clock
        }
        if clearRules { saved.rules = [] } else if let old = records[saved.localID] { saved.rules = old.rules }
        clock = clock.addingTimeInterval(1)
        saved.modified = clock
        records[saved.localID] = saved
        return saved
    }

    func remove(id: String) throws {
        guard let record = reminder(withID: id) else { throw TaskProviderError.notFound }
        records[record.localID] = nil
    }

    /// The user adds or changes a reminder in the Reminders app.
    @discardableResult
    func put(_ record: ReminderRecord) -> ReminderRecord {
        var record = record
        if record.localID.isEmpty {
            counter += 1
            record.localID = "local-\(counter)"
            record.externalID = record.externalID ?? "ext-\(counter)"
        }
        clock = clock.addingTimeInterval(1)
        record.modified = clock
        records[record.localID] = record
        return record
    }
}

/// Apple's Reminders as a provider of the to-do sync, against the stand-in: how a reminder reads as a task, what is
/// written into it, the errors, and a whole run that settles.
@MainActor
final class EventKitTaskProviderTests: XCTestCase {
    private var backend: FakeReminderBackend!
    private var provider: EventKitTaskProvider!

    override func setUp() async throws {
        backend = FakeReminderBackend()
        provider = EventKitTaskProvider(backend: backend)
    }

    func testAReminderReadsAsATask() async throws {
        let id = UUID()
        backend.put(ReminderRecord(listID: "R-work", title: "Buy milk", notes: "☐ oat\n☑ soy", due: DateComponents(year: 2027, month: 1, day: 6, hour: 15, minute: 30),
                                   priority: 1, url: URL(string: "https://shop.example/milk"), rules: ["FREQ=WEEKLY;INTERVAL=2"]))
        backend.put(ReminderRecord(listID: "R-work", title: "Linked", url: ReminderMapping.url(for: id), rules: ["FREQ=WEEKLY;INTERVAL=1;BYDAY=2"]))
        let changes = try await provider.changes(in: "R-work", since: .none)
        XCTAssertTrue(changes.isComplete)
        let milk = try XCTUnwrap(changes.tasks.first { $0.fields.title == "Buy milk" })
        XCTAssertEqual(milk.fields.notes, "- [ ] oat\n- [x] soy\n\nhttps://shop.example/milk", "a web address stays in the text")
        XCTAssertEqual(milk.fields.due, .dayTime(day: "2027-01-06", hour: 15, minute: 30))
        XCTAssertEqual(milk.fields.priority, "high")
        XCTAssertEqual(milk.fields.repeatRule, .simple("week:2"))
        XCTAssertNil(milk.porridgeID)
        XCTAssertEqual(milk.id, "ext-1")
        XCTAssertEqual(milk.aliases, ["local-1"])
        let linked = try XCTUnwrap(changes.tasks.first { $0.fields.title == "Linked" })
        XCTAssertEqual(linked.porridgeID, id)
        XCTAssertEqual(linked.fields.repeatRule, .unmapped("FREQ=WEEKLY;INTERVAL=1;BYDAY=2"))
        let lists = try await provider.lists()
        XCTAssertEqual(lists.map(\.id), ["R-inbox", "R-work"], "read-only lists take no part")
    }

    func testWhatIsWrittenIntoAReminder() async throws {
        let id = UUID()
        let fields = TaskFields(title: "Plan", notes: "- [ ] a\n  - [x] b", due: .day("2027-02-03"), priority: "low")
        let task = try await provider.create(TaskWrite(fields: fields, porridgeID: id), in: "R-inbox")
        let record = try XCTUnwrap(backend.reminder(withID: task.id))
        XCTAssertEqual(record.notes, "☐ a\n  ☑ b")
        XCTAssertEqual(record.url, ReminderMapping.url(for: id), "the entry's link as URL")
        XCTAssertEqual(record.due?.year, 2027)
        XCTAssertNil(record.due?.hour, "a day without a time")
        XCTAssertNil(record.due?.timeZone, "floating, as Reminders keeps a due date")
        XCTAssertEqual(record.priority, 9)
        XCTAssertEqual(task.fields, fields, "read back, it is what was written")
        XCTAssertEqual(task.porridgeID, id)
    }

    func testRulesAreTakenAwayOnlyWhereTheTodoHasItsOwn() async throws {
        let simple = backend.put(ReminderRecord(listID: "R-work", title: "Simple", due: DateComponents(year: 2027, month: 1, day: 4), rules: ["FREQ=DAILY;INTERVAL=1"]))
        let other = backend.put(ReminderRecord(listID: "R-work", title: "Other", rules: ["FREQ=WEEKLY;INTERVAL=1;BYDAY=2"]))
        _ = try await provider.update(simple.stableID, in: "R-work", TaskWrite(fields: TaskFields(title: "Simple", due: .day("2027-01-04")), porridgeID: UUID()), ifMatch: nil)
        XCTAssertEqual(backend.reminder(withID: simple.stableID)?.rules, [])
        let found = try await provider.find(other.stableID)
        let otherTask = try XCTUnwrap(found)
        _ = try await provider.update(other.stableID, in: "R-work", TaskWrite(fields: TaskSyncPlanner.remotePayload(TaskFields(title: "Other!"), current: otherTask.fields),
                                                                              porridgeID: UUID()), ifMatch: nil)
        XCTAssertEqual(backend.reminder(withID: other.stableID)?.rules, ["FREQ=WEEKLY;INTERVAL=1;BYDAY=2"], "a rule Porridge cannot read stays")
    }

    func testErrors() async throws {
        let record = backend.put(ReminderRecord(listID: "R-work", title: "X"))
        do {
            _ = try await provider.update(record.stableID, in: "R-work", TaskWrite(fields: TaskFields(title: "Y"), porridgeID: UUID()), ifMatch: "0")
            XCTFail("an old version is a conflict")
        } catch let error as TaskProviderError {
            XCTAssertEqual(error, .conflict)
        }
        do {
            _ = try await provider.changes(in: "R-gone", since: .none)
            XCTFail("a list that is not there")
        } catch let error as TaskProviderError {
            XCTAssertEqual(error, .listGone)
        }
        backend.access = .denied
        do {
            _ = try await provider.lists()
            XCTFail("no access")
        } catch let error as TaskProviderError {
            XCTAssertEqual(error, .unauthorized)
        }
    }

    func testMovingKeepsTheReminder() async throws {
        let record = backend.put(ReminderRecord(listID: "R-inbox", title: "Move me"))
        let moved = try await provider.move(record.stableID, from: "R-inbox", to: "R-work", TaskWrite(fields: TaskFields(title: "Move me"), porridgeID: UUID()))
        XCTAssertEqual(moved.listID, "R-work")
        XCTAssertEqual(moved.id, record.stableID)
    }

    func testAWholeRunAgainstRemindersSettles() async throws {
        let context = try TestStore.context()
        let bowl = NoteFolder(name: "Work")
        context.insert(bowl)
        let note = Note()
        note.title = "Send the offer"
        note.text = "- [ ] draft"
        note.todoState = .open
        note.projectIDs = [Projects.key(bowl)]
        context.insert(note)
        let imported = Note()
        imported.title = "Dentist"
        imported.todoState = .open
        context.insert(imported)
        try context.save()
        let old = backend.put(ReminderRecord(listID: "R-inbox", title: "Dentist"))
        imported.fromReminder = old.stableID
        backend.put(ReminderRecord(listID: "R-work", title: "New there", notes: "☐ step", url: URL(string: "https://example.com")))
        let mapping = ListMapping()
            .setting(account: SyncAccount.appleID, list: "R-inbox", title: "Reminders", target: TaskSyncBowl.inbox)
            .setting(account: SyncAccount.appleID, list: "R-work", title: "Work", target: Projects.key(bowl))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EventKitTaskProviderTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func run() async -> TaskSyncReport {
            await TaskSyncRun(provider: provider, local: NoteTaskLocalSide(context: context, isShared: { _ in false }),
                              links: TaskLinkStore(folder: folder, account: SyncAccount.appleID), mapping: mapping).run()
        }
        _ = await run()
        let notes = try context.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(notes.filter(\.isTodo).count, 3, "the old import is linked, the new reminder comes in")
        XCTAssertEqual(backend.records.count, 3, "the bowl's to-do went into Work")
        let came = try XCTUnwrap(notes.first { $0.title == "New there" })
        XCTAssertEqual(came.text, "- [ ] step\n\nhttps://example.com")
        XCTAssertEqual(backend.records.values.first { $0.title == "New there" }?.url, ReminderMapping.url(for: came.id))
        XCTAssertEqual(backend.records.values.first { $0.title == "New there" }?.notes, "☐ step\n\nhttps://example.com",
                       "the web address moves into the notes when the URL becomes the entry's link")

        let saves = backend.saves
        _ = await run()
        let third = await run()
        XCTAssertEqual(backend.saves, saves, "nothing goes back and forth")
        XCTAssertEqual(third.localChanges, 0)
    }
}
