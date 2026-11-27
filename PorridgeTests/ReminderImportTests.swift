import EventKit
import SwiftData
import XCTest
@testable import Porridge

/// Reminders of one device in memory, read only: what the tests use instead of the real Reminders. Logs every call,
/// so a test sees that nothing but reading happened (the protocol has no way to write).
@MainActor
final class FakeReminderStore: ReminderStore {
    var items: [ReminderItem]
    var access: ReminderAccess = .granted
    private(set) var calls: [String] = []

    init(_ items: [ReminderItem] = []) {
        self.items = items
    }

    func requestAccess() async -> Bool {
        calls.append("requestAccess")
        return access == .granted
    }

    func openReminders() async -> [ReminderItem] {
        calls.append("openReminders")
        // As a careless store: done ones too, the import leaves them out itself.
        return items
    }
}

/// The one-time import from Reminders: the mapping of a reminder into a to-do, what is brought in and what is skipped,
/// the list of reminders imported before, and two devices one after the other. Against the stand-in, with an
/// in-memory store.
@MainActor
final class ReminderImportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func reminder(
        _ id: String, _ title: String, list: String = "L-default", notes: String = "", done: Bool = false,
        due: DateComponents? = nil, url: URL? = nil, created: Date? = nil, repeatRule: TodoRepeat? = nil
    ) -> ReminderItem {
        ReminderItem(
            localID: "loc-" + id, externalID: "ext-" + id, listID: list, title: title, notes: notes, isDone: done, due: due,
            url: url, created: created ?? Date(timeIntervalSince1970: 1_700_000_000),
            repeatRule: repeatRule
        )
    }

    private func notes(_ context: ModelContext) -> [Note] {
        ((try? context.fetch(FetchDescriptor<Note>())) ?? []).sorted { $0.title < $1.title }
    }

    // MARK: Mapping

    func testChecklistDueDayAndRepeatOfAReminder() {
        XCTAssertEqual(
            ReminderMapping.text(fromNotes: "Before the call\n☐ Agenda\n  ☑ Room\n✓ Done thing\n```\n☐ code\n```"),
            "Before the call\n- [ ] Agenda\n  - [x] Room\n- [x] Done thing\n```\n☐ code\n```"
        )
        XCTAssertEqual(ReminderMapping.dueDay(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 30)), "2026-12-01")
        XCTAssertNil(ReminderMapping.dueDay(from: DateComponents(hour: 9)))
        let due = DateComponents(year: 2026, month: 1, day: 31)
        XCTAssertEqual(ReminderMapping.repeatRule(frequency: .weekly, interval: 2, isSimple: true, due: due), TodoRepeat(unit: .week, interval: 2))
        XCTAssertEqual(ReminderMapping.repeatRule(frequency: .monthly, interval: 1, isSimple: true, due: due), TodoRepeat(unit: .month, anchorDay: 31))
        // Chosen weekdays, or no due day: the to-do does not repeat.
        XCTAssertNil(ReminderMapping.repeatRule(frequency: .weekly, interval: 1, isSimple: false, due: due))
        XCTAssertNil(ReminderMapping.repeatRule(frequency: .daily, interval: 1, isSimple: true, due: nil))
    }

    func testURLLeadsBackToTheEntry() {
        let id = UUID()
        XCTAssertEqual(ReminderMapping.noteID(from: ReminderMapping.url(for: id)), id)
        XCTAssertNil(ReminderMapping.noteID(from: URL(string: "https://example.com/entry/\(id.uuidString)")))
    }

    // MARK: The import

    func testOpenRemindersOfEveryListBecomeTodosInTheInbox() async throws {
        let context = try TestStore.context()
        let store = FakeReminderStore([
            reminder("1", "Buy milk", due: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 30)),
            reminder("2", "Write report", list: "L-work", notes: "Draft first\n☐ Intro\n☑ Data", url: URL(string: "https://example.com/doc")),
            reminder("3", "Old thing", list: "L-work", done: true),
            reminder("4", "Water plants", list: "L-garden", due: DateComponents(year: 2026, month: 12, day: 2), repeatRule: .weekly),
        ])
        let memory = ImportedReminders()
        let made = await ReminderImport(store: store, memory: memory).run(await store.openReminders(), context: context, now: t0)

        XCTAssertEqual(made, 3)
        let todos = notes(context)
        XCTAssertEqual(todos.map(\.title), ["Buy milk", "Water plants", "Write report"])
        for note in todos {
            XCTAssertEqual(note.projectIDs, [], "every to-do lands in the Inbox")
            XCTAssertEqual(note.todoState, .open)
            XCTAssertFalse(note.offersTodoSuggestions)
        }
        XCTAssertEqual(todos[0].todoDueDay, "2026-12-01")
        XCTAssertEqual(todos[0].fromReminder, "ext-1")
        XCTAssertEqual(todos[1].todoRepeat, .weekly)
        XCTAssertEqual(todos[2].text, "Draft first\n- [ ] Intro\n- [x] Data\n\nhttps://example.com/doc")
        XCTAssertEqual(Set(memory.ids), ["ext-1", "ext-2", "ext-4"])
    }

    func testRemindersPorridgeHasAreSkipped() async throws {
        let context = try TestStore.context()
        // Linked by the former sync, done and in a bowl.
        let linked = Note()
        linked.title = "Linked"
        linked.todoState = .done
        linked.projectIDs = ["bowl-1"]
        linked.todoSuggestionsRaw = TodoSuggestions.encode([ReminderMapping.linkKey: "ext-a", InboxSnooze.unofferedKey: "1"])
        context.insert(linked)
        // Imported before and now in Recently Deleted.
        let trashed = Note()
        trashed.title = "Trashed"
        trashed.todoState = .open
        trashed.fromReminder = "ext-b"
        context.insert(trashed)
        NoteStore.trash(trashed, in: context)
        // Written into Reminders by the former sync.
        let own = Note()
        own.title = "Own"
        own.todoState = .open
        context.insert(own)
        try context.save()

        let memory = ImportedReminders()
        // Imported before, its to-do deleted for good since.
        memory.remember(["ext-d"])
        let store = FakeReminderStore([
            reminder("a", "Linked"),
            reminder("b", "Trashed"),
            reminder("c", "Own", url: ReminderMapping.url(for: own.id)),
            reminder("d", "Deleted for good"),
            reminder("e", "Gone entry", url: ReminderMapping.url(for: UUID())),
            reminder("f", "New one"),
        ])
        let engine = ReminderImport(store: store, memory: memory)
        let pending = await engine.pending(context: context)
        XCTAssertEqual(pending.map(\.title), ["New one"])
        let made = await engine.run(pending, context: context, now: t0)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(notes(context).filter { $0.title == "New one" }.count, 1)
    }

    func testSecondRunImportsNothingAndADeletedTodoStaysAway() async throws {
        let context = try TestStore.context()
        let store = FakeReminderStore([reminder("1", "One"), reminder("2", "Two")])
        let engine = ReminderImport(store: store, memory: ImportedReminders())
        let first = await engine.run(await engine.pending(context: context), context: context, now: t0)
        XCTAssertEqual(first, 2)

        let again = await engine.pending(context: context)
        XCTAssertEqual(again, [])
        // Even handed the same reminders again (a press while another ran), nothing is made twice.
        let twice = await engine.run(await store.openReminders(), context: context, now: t0)
        XCTAssertEqual(twice, 0)

        // Deleted for good in Porridge: not brought back.
        let one = try XCTUnwrap(notes(context).first { $0.title == "One" })
        context.delete(one)
        try context.save()
        let afterDelete = await engine.pending(context: context)
        XCTAssertEqual(afterDelete, [])
        XCTAssertEqual(notes(context).count, 1)
    }

    func testNothingIsWrittenIntoReminders() async throws {
        let context = try TestStore.context()
        let items = [reminder("1", "One", notes: "☐ Sub"), reminder("2", "Two", done: true)]
        let store = FakeReminderStore(items)
        store.access = .notDetermined
        let denied = await store.requestAccess()
        XCTAssertFalse(denied)
        store.access = .granted
        let engine = ReminderImport(store: store, memory: ImportedReminders())
        await engine.run(await engine.pending(context: context), context: context, now: t0)

        XCTAssertEqual(store.items, items, "the reminders are as they were")
        let writes = store.calls.filter { $0 != "openReminders" && $0 != "requestAccess" }
        XCTAssertEqual(writes.count, 0)
    }

    func testTwoDevicesOneAfterTheOtherMakeNoDuplicates() async throws {
        let reminders = [reminder("1", "One"), reminder("2", "Two"), reminder("3", "Three")]
        let contextA = try TestStore.context()
        let memoryA = ImportedReminders()
        let made = await ReminderImport(store: FakeReminderStore(reminders), memory: memoryA)
            .run(reminders, context: contextA, now: t0)
        XCTAssertEqual(made, 3)

        // B got the list through iCloud key-value storage before the entries came through iCloud.
        let contextB = try TestStore.context()
        let memoryB = ImportedReminders()
        memoryB.receive(memoryA.ids)
        let storeB = FakeReminderStore(reminders + [reminder("4", "Four")])
        let pendingB = await ReminderImport(store: storeB, memory: memoryB).pending(context: contextB)
        XCTAssertEqual(pendingB.map(\.title), ["Four"])

        // C got the entries before the list: their `@fromReminder` holds them back.
        let memoryC = ImportedReminders()
        let pendingC = await ReminderImport(store: storeB, memory: memoryC).pending(context: contextA)
        XCTAssertEqual(pendingC.map(\.title), ["Four"])
    }

    func testTheListOfImportedRemindersMergesAndKeepsTheNewest() {
        XCTAssertEqual(ImportedReminders.merged(["a", "b"], ["b", "c", ""]), ["a", "b", "c"])
        let many = (0..<(ImportedReminders.limit + 5)).map { "id-\($0)" }
        let merged = ImportedReminders.merged([], many)
        XCTAssertEqual(merged.count, ImportedReminders.limit)
        XCTAssertEqual(merged.first, "id-5")
        XCTAssertEqual(merged.last, "id-\(ImportedReminders.limit + 4)")
    }

    func testTestRunsNeverReadTheRealReminders() async {
        XCTAssertTrue(ReminderImporter.isHardDisabled)
        XCTAssertEqual(ReminderImporter.shared.status, .unavailable)
        XCTAssertFalse(ReminderImporter.shared.canImport)
        let result = await ReminderImporter.shared.prepare()
        XCTAssertEqual(result, .stopped)
    }
}
