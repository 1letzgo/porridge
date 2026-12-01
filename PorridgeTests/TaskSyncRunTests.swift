import SwiftData
import XCTest
@testable import Porridge

/// The to-do sync end to end: an in-memory store, the stand-in provider (`FakeTaskProvider`), the link file in a
/// temporary folder. Never the real Reminders, never iCloud.
@MainActor
final class TaskSyncRunTests: XCTestCase {
    private var context: ModelContext!
    private var provider: FakeTaskProvider!
    private var folder: URL!
    private var mapping = ListMapping()
    private var bowl: NoteFolder!
    private var other: NoteFolder!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var newIDs: [UUID] = []

    override func setUp() async throws {
        context = try TestStore.context()
        provider = FakeTaskProvider()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TaskSyncRunTests-\(UUID().uuidString)")
        bowl = NoteFolder(name: "Work")
        other = NoteFolder(name: "Home")
        context.insert(bowl)
        context.insert(other)
        try context.save()
        mapping = ListMapping()
            .setting(account: "fake", list: "L-inbox", title: "Inbox", target: TaskSyncBowl.inbox, now: now)
            .setting(account: "fake", list: "L-work", title: "Work", target: Projects.key(bowl), now: now)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    @discardableResult
    private func run(confirmed: Set<String> = [], at time: Date? = nil) async -> TaskSyncReport {
        let run = TaskSyncRun(provider: provider, local: NoteTaskLocalSide(context: context, isShared: { _ in false }),
                              links: TaskLinkStore(folder: folder, account: "fake"), mapping: mapping)
        run.calendar = Self.utc
        run.matchesLegacy = true   // the stand-in plays Reminders
        return await run.run(now: time ?? now, confirmed: confirmed)
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    @discardableResult
    private func todo(_ title: String, in folder: NoteFolder? = nil, text: String = "", done: Bool = false, due: String? = nil) -> Note {
        let note = Note()
        note.title = title
        note.text = text
        note.source = .note
        note.todoState = done ? .done : .open
        note.todoDueDay = due
        note.createdAt = now.addingTimeInterval(-3600)
        if let folder { note.projectIDs = [Projects.key(folder)] }
        context.insert(note)
        try? context.save()
        return note
    }

    private func notes() -> [Note] { (try? context.fetch(FetchDescriptor<Note>())) ?? [] }
    private func note(titled title: String) -> Note? { notes().first { $0.title == title } }

    /// A run after which a second run must change nothing on either side.
    private func assertSettled(file: StaticString = #filePath, line: UInt = #line) async {
        provider.resetCalls()
        let before = notes().map { ($0.id, $0.updatedAt, $0.todoSuggestionsRaw) }
        let report = await run()
        XCTAssertEqual(provider.writes, [], "a run without changes writes nothing into the list", file: file, line: line)
        XCTAssertEqual(report.localChanges, 0, "nor into Porridge", file: file, line: line)
        let after = notes().map { ($0.id, $0.updatedAt, $0.todoSuggestionsRaw) }
        XCTAssertEqual(before.map(\.0), after.map(\.0), file: file, line: line)
        XCTAssertEqual(before.map(\.1), after.map(\.1), file: file, line: line)
        XCTAssertEqual(before.map(\.2), after.map(\.2), file: file, line: line)
    }

    // MARK: Both ways

    func testOpenTodoGoesIntoItsBowlsListAndTheNextRunChangesNothing() async {
        let note = todo("Send the offer", in: bowl, text: "- [ ] draft\n- [x] prices", due: "2027-01-05")
        await run()
        let task = provider.task(titled: "Send the offer")
        XCTAssertEqual(task?.listID, "L-work")
        XCTAssertEqual(task?.porridgeID, note.id, "the task carries the entry's mark")
        XCTAssertEqual(task?.fields.notes, "- [ ] draft\n- [x] prices")
        XCTAssertEqual(task?.fields.due, .day("2027-01-05"))
        XCTAssertEqual(note.taskLink, TaskLinkMark(accountID: "fake", listID: "L-work", taskID: task?.id ?? ""))
        await assertSettled()
    }

    func testInboxTodoGoesIntoTheInboxList() async {
        todo("Call Mom")
        await run()
        XCTAssertEqual(provider.task(titled: "Call Mom")?.listID, "L-inbox")
    }

    func testOpenTaskComesInAsTodoInItsListsBowl() async {
        let task = provider.add(TaskFields(title: "Buy milk", notes: "☐ oat\n☑ soy", due: .dayTime(day: "2027-01-06", hour: 15, minute: 0),
                                           priority: "high"), in: "L-work")
        await run()
        let note = note(titled: "Buy milk")
        XCTAssertNotNil(note)
        XCTAssertEqual(note?.projectIDs, [Projects.key(bowl)])
        XCTAssertEqual(note?.text, "- [ ] oat\n- [x] soy", "checklist lines become subtasks")
        XCTAssertEqual(note?.todoDue, "2027-01-06")
        XCTAssertEqual(note?.todoReminder?.hour, 15, "the time is the to-do's reminder")
        XCTAssertEqual(note?.todoPriority, .high)
        XCTAssertEqual(provider.tasks[task.id]?.porridgeID, note?.id, "the task gets the entry's mark")
        await assertSettled()
    }

    func testDoneOnesAreNeitherBroughtNorSentAndOtherEntriesNeverBecomeTasks() async {
        todo("Done long ago", in: bowl, done: true)
        provider.add(TaskFields(title: "Done there", isDone: true), in: "L-work")
        let plain = Note()
        plain.title = "A note"
        context.insert(plain)
        let link = Note()
        link.title = "A saved link"
        link.url = "https://example.com"
        link.todoState = .open   // not possible in the app; the sync must still never send it
        context.insert(link)
        let meeting = Note()
        meeting.title = "A meeting"
        meeting.audioFileName = "m.m4a"
        meeting.todoState = .open
        context.insert(meeting)
        try? context.save()
        await run()
        XCTAssertEqual(provider.tasks.count, 1, "only the task that was there")
        XCTAssertNil(note(titled: "Done there"))
        XCTAssertNil(provider.task(titled: "A saved link"))
        XCTAssertNil(provider.task(titled: "A meeting"))
        XCTAssertNil(provider.task(titled: "A note"))
    }

    // MARK: Three ways

    func testChangesOfBothSidesMeetFieldByField() async {
        let note = todo("Plan trip", in: bowl, text: "- [ ] train\n- [ ] hotel")
        await run()
        let id = provider.task(titled: "Plan trip")!.id
        // Porridge changes the title, the list ticks a subtask and sets a priority.
        note.title = "Plan the trip"
        try? context.save()
        provider.edit(id) {
            $0.fields.notes = "- [x] train\n- [ ] hotel"
            $0.fields.priority = "low"
        }
        await run()
        XCTAssertEqual(note.text, "- [x] train\n- [ ] hotel")
        XCTAssertEqual(note.todoPriority, .low)
        XCTAssertEqual(provider.tasks[id]?.fields.title, "Plan the trip")
        await assertSettled()
    }

    func testBothChangedTheSameFieldPorridgeWinsAndTicksJoin() async {
        let note = todo("Pack", in: bowl, text: "- [ ] socks\n- [ ] shirts")
        await run()
        let id = provider.task(titled: "Pack")!.id
        note.title = "Pack bags"
        note.text = "- [ ] socks\n- [ ] shirts\n- [ ] shoes"
        try? context.save()
        provider.edit(id) {
            $0.fields.title = "Pack suitcase"
            $0.fields.notes = "- [x] socks\n- [ ] shirts"
        }
        await run()
        XCTAssertEqual(note.title, "Pack bags", "Porridge wins")
        XCTAssertEqual(note.text, "- [x] socks\n- [ ] shirts\n- [ ] shoes", "the tick made in the list joins")
        XCTAssertEqual(provider.tasks[id]?.fields.title, "Pack bags")
        XCTAssertEqual(provider.tasks[id]?.fields.notes, "- [x] socks\n- [ ] shirts\n- [ ] shoes")
        await assertSettled()
    }

    func testNoBackAndForthWhenTheProviderKeepsValuesDifferently() async {
        // It keeps notes with spaces and an empty line at the end and drops the priority, though it says it has one.
        provider.alter = { fields in
            var kept = fields
            kept.notes += "  \n\n"
            kept.priority = nil
            return kept
        }
        let note = todo("Write report", in: bowl, text: "- [ ] intro")
        note.todoPriority = .high
        try? context.save()
        await run()
        await run()
        await assertSettled()
        XCTAssertEqual(note.todoPriority, .high, "what the list did not keep is not taken from it")
    }

    func testDoneInTheListStaysInItsBowl() async {
        let note = todo("File taxes", in: bowl)
        await run()
        provider.edit(provider.task(titled: "File taxes")!.id) { $0.fields.isDone = true }
        await run()
        XCTAssertTrue(note.isDone)
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)], "a done to-do stays in its bowl")
        XCTAssertNil(note.archivedAt)
        await assertSettled()
    }

    func testRepeatingTodoTickedInTheListMovesOnAndTheTaskOpensOnTheNextDay() async {
        let note = todo("Water plants", in: bowl, text: "- [x] balcony", due: "2027-01-04")
        note.todoRepeat = .weekly
        try? context.save()
        await run()
        let id = provider.task(titled: "Water plants")!.id
        XCTAssertNil(provider.tasks[id]?.fields.repeatRule, "Porridge never writes a rule")
        provider.edit(id) { $0.fields.isDone = true }
        await run(at: Date(timeIntervalSince1970: 1_799_366_400)) // 2027-01-05
        XCTAssertFalse(note.isDone, "a repeating to-do is never done")
        XCTAssertEqual(note.todoDue, "2027-01-11")
        XCTAssertEqual(note.text, "- [ ] balcony")
        XCTAssertEqual(provider.tasks[id]?.fields.isDone, false)
        XCTAssertEqual(provider.tasks[id]?.fields.due, .day("2027-01-11"))
    }

    // MARK: Deleting

    func testDeletedInTheListGoesToRecentlyDeletedAndBack() async {
        let note = todo("Old idea", in: bowl)
        await run()
        provider.remove(provider.task(titled: "Old idea")!.id)
        await run()
        XCTAssertNotNil(note.deletedAt, "into Recently Deleted, not gone")
        XCTAssertNil(note.taskLink)
        await assertSettled()
    }

    func testDeletedInPorridgeIsDeletedInTheList() async {
        let note = todo("Obsolete", in: bowl)
        await run()
        NoteStore.trash(note, in: context)
        await run()
        XCTAssertNil(provider.task(titled: "Obsolete"))
        await assertSettled()
    }

    func testTurnedBackIntoANoteItsTaskGoes() async {
        let note = todo("Maybe a note", in: bowl)
        await run()
        note.todoState = TodoState.none
        note.clearTodoMarks()
        try? context.save()
        await run()
        XCTAssertNil(provider.task(titled: "Maybe a note"))
    }

    func testManyDeletionsAtOnceWaitForConfirmation() async {
        for i in 1...6 { todo("Task \(i)", in: bowl) }
        await run()
        for task in provider.tasks.values where task.listID == "L-work" { provider.remove(task.id) }
        let report = await run()
        XCTAssertEqual(report.pauses.map(\.counts), [ListPause(listID: "L-work", toTrash: 6, toDelete: 0)])
        XCTAssertEqual(Set(report.pauses.first?.items.map(\.title) ?? []), Set((1...6).map { "Task \($0)" }), "Review names them")
        XCTAssertTrue(report.pauses.first?.items.allSatisfy { $0.side == .todo } == true)
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil }, "nothing deleted while paused")
        // Still waiting on the next run.
        let again = await run()
        XCTAssertEqual(again.pauses.count, 1)
        let confirmed = await run(confirmed: ["L-work"])
        XCTAssertEqual(confirmed.pauses, [])
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt != nil })
    }

    func testOneDeletionIsNoReasonToPause() async {
        for i in 1...3 { todo("Item \(i)", in: bowl) }
        await run()
        provider.remove(provider.task(titled: "Item 2")!.id)
        let report = await run()
        XCTAssertEqual(report.pauses, [])
        XCTAssertNotNil(note(titled: "Item 2")?.deletedAt)
    }

    func testAnErrorOfTheAccountIsNeverADeletion() async {
        todo("Keep me", in: bowl)
        todo("Keep me too")
        await run()
        provider.failing["lists"] = .unauthorized
        var report = await run()
        XCTAssertEqual(report.outcome, .failed(.unauthorized))
        provider.failing = ["changes": .server(503)]
        report = await run()
        XCTAssertEqual(report.outcome, .done)
        provider.failing = [:]
        provider.listIDs = []
        report = await run()
        XCTAssertEqual(report.outcome, .noLists)
        provider.listIDs = ["L-inbox"]
        report = await run()
        XCTAssertEqual(report.missingLists, ["L-work"])
        XCTAssertTrue(notes().allSatisfy { $0.deletedAt == nil }, "no error deletes a to-do")
        XCTAssertEqual(provider.tasks.count, 2, "nor a task")
    }

    // MARK: Bowls and lists

    func testMovedToAnotherBowlMovesToItsList() async {
        mapping = mapping.setting(account: "fake", list: "L-home", title: "Home", target: Projects.key(other), now: now)
        provider.listIDs.append("L-home")
        let note = todo("Fix the door", in: bowl)
        await run()
        note.projectIDs = [Projects.key(other)]
        try? context.save()
        await run()
        XCTAssertEqual(provider.task(titled: "Fix the door")?.listID, "L-home")
        XCTAssertEqual(note.taskLink?.listID, "L-home")
        await assertSettled()
    }

    func testMovedIntoABowlWithoutAListItsTaskGoes() async {
        let note = todo("Private", in: bowl)
        await run()
        note.projectIDs = [Projects.key(other)]
        try? context.save()
        await run()
        XCTAssertNil(provider.task(titled: "Private"))
        XCTAssertNil(note.taskLink)
        XCTAssertNil(note.deletedAt, "the to-do stays")
        await assertSettled()
    }

    func testMovedInTheListAppTheTodoFollows() async {
        let note = todo("Errand")
        await run()
        provider.edit(provider.task(titled: "Errand")!.id) { $0.listID = "L-work" }
        await run()
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)])
        await assertSettled()
    }

    func testMovedIntoAListThatIsNotSyncedItIsLetGo() async {
        provider.listIDs.append("L-private")
        let note = todo("Secret")
        await run()
        provider.edit(provider.task(titled: "Secret")!.id) { $0.listID = "L-private" }
        await run()
        XCTAssertNil(note.deletedAt, "not taken for deleted: it was found in the other list")
        XCTAssertEqual(note.taskLink?.isReleased, true, "let go, and not sent again from the Inbox")
        XCTAssertNotNil(provider.task(titled: "Secret"))
        await assertSettled()
        XCTAssertEqual(provider.tasks.count, 1)
        // Moved into a synced bowl, it goes again.
        note.projectIDs = [Projects.key(bowl)]
        try? context.save()
        await run()
        XCTAssertEqual(provider.tasks.values.filter { $0.listID == "L-work" }.count, 1)
    }

    func testArchivedAndSharedBowlsAreNotSynced() async {
        let archived = NoteFolder(name: "Old")
        archived.archivedAt = now
        context.insert(archived)
        let shared = NoteFolder(name: "Family")
        context.insert(shared)
        try? context.save()
        mapping = mapping
            .setting(account: "fake", list: "L-old", title: "Old", target: Projects.key(archived), now: now)
            .setting(account: "fake", list: "L-family", title: "Family", target: Projects.key(shared), now: now)
        provider.listIDs += ["L-old", "L-family"]
        todo("Resting", in: archived)
        todo("Ours", in: shared)
        provider.add(TaskFields(title: "In the old list"), in: "L-old")
        let run = TaskSyncRun(provider: provider, local: NoteTaskLocalSide(context: context, isShared: { $0 == shared.id }),
                              links: TaskLinkStore(folder: folder, account: "fake"), mapping: mapping)
        _ = await run.run(now: now)
        XCTAssertNil(provider.task(titled: "Resting"))
        XCTAssertNil(provider.task(titled: "Ours"))
        XCTAssertNil(note(titled: "In the old list"))
        XCTAssertFalse(provider.calls.contains("changes L-old"), "an archived bowl's list is not even read")
    }

    func testSeveralListsIntoOneBowlNewTodosGoIntoThePrimary() async {
        mapping = mapping.setting(account: "fake", list: "L-work2", title: "Work 2", target: Projects.key(bowl), primary: true, now: now)
        provider.listIDs.append("L-work2")
        provider.add(TaskFields(title: "From the old list"), in: "L-work")
        todo("Brand new", in: bowl)
        await run()
        XCTAssertEqual(provider.task(titled: "Brand new")?.listID, "L-work2")
        XCTAssertEqual(note(titled: "From the old list")?.projectIDs, [Projects.key(bowl)])
        XCTAssertEqual(provider.task(titled: "From the old list")?.listID, "L-work", "a task in another list of the bowl stays there")
        await assertSettled()
    }

    // MARK: First link, doubles, other devices

    func testImportedRemindersAreLinkedNotDoubled() async {
        let task = provider.add(TaskFields(title: "Dentist"), in: "L-inbox", id: "EXT-1")
        let note = todo("Dentist")
        note.fromReminder = "EXT-1"
        try? context.save()
        // A title that changed since keeps it from matching by title: only the old mark links it.
        provider.edit(task.id) { $0.fields.title = "Dentist at 3" }
        await run()
        XCTAssertEqual(provider.tasks.count, 1)
        XCTAssertEqual(notes().filter { $0.isTodo }.count, 1)
        XCTAssertEqual(note.taskLink?.taskID, "EXT-1")
        XCTAssertEqual(note.title, "Dentist", "without a base Porridge wins")
        XCTAssertEqual(provider.tasks["EXT-1"]?.fields.title, "Dentist")
        await assertSettled()
    }

    func testTheSameTodoOnBothSidesIsLinkedByTitleAndDay() async {
        provider.add(TaskFields(title: "Renew passport", due: .day("2027-02-01")), in: "L-work")
        todo("renew passport", in: bowl, due: "2027-02-01")
        await run()
        XCTAssertEqual(provider.tasks.count, 1)
        XCTAssertEqual(notes().filter { $0.isTodo }.count, 1)
    }

    func testWithoutABaseDoneWins() async {
        let task = provider.add(TaskFields(title: "Old one", isDone: true), in: "L-inbox", id: "EXT-2")
        let note = todo("Old one")
        note.fromReminder = task.id
        try? context.save()
        await run()
        XCTAssertTrue(note.isDone, "ticked in Reminders since the import: done")
    }

    func testTwoTasksOfOneTodoTheSecondGoes() async {
        let note = todo("Twice", in: bowl)
        provider.add(TaskFields(title: "Twice"), in: "L-work", id: "A", porridgeID: note.id, created: now.addingTimeInterval(-100))
        provider.add(TaskFields(title: "Twice"), in: "L-work", id: "B", porridgeID: note.id, created: now.addingTimeInterval(-50))
        await run()
        XCTAssertNotNil(provider.tasks["A"])
        XCTAssertNil(provider.tasks["B"])
        XCTAssertEqual(note.taskLink?.taskID, "A")
    }

    func testTwoEntriesOfOneTaskTheYoungerGoes() async {
        provider.add(TaskFields(title: "Shared"), in: "L-work", id: "S")
        let older = todo("Shared", in: bowl)
        older.taskLink = TaskLinkMark(accountID: "fake", listID: "L-work", taskID: "S")
        let younger = todo("Shared", in: bowl)
        younger.createdAt = now
        younger.taskLink = TaskLinkMark(accountID: "fake", listID: "L-work", taskID: "S")
        try? context.save()
        await run()
        XCTAssertNil(older.deletedAt)
        XCTAssertNotNil(younger.deletedAt)
        XCTAssertNil(younger.taskLink)
        XCTAssertEqual(provider.tasks.count, 1)
    }

    func testATaskOfAnEntryNotHereYetWaits() async {
        provider.add(TaskFields(title: "From the Mac"), in: "L-work", porridgeID: UUID())
        let report = await run()
        XCTAssertEqual(report.waiting, 1)
        XCTAssertNil(note(titled: "From the Mac"), "not brought in: its entry is on its way through iCloud")
    }

    func testAnotherDeviceTakesOverWithoutBaseAndDoublesNothing() async {
        let note = todo("Handover", in: bowl)
        await run()
        // A new device: no link file, only the marks.
        try? FileManager.default.removeItem(at: folder)
        await run()
        XCTAssertEqual(provider.tasks.count, 1)
        XCTAssertEqual(notes().count, 1)
        XCTAssertNotNil(note.taskLink)
        await assertSettled()
    }

    func testAFailedWriteComesAgainAndChangesNothingInPorridge() async {
        provider.failing["create Flaky"] = .server(500)
        let note = todo("Flaky", in: bowl)
        let report = await run()
        XCTAssertEqual(report.failedWrites, 1)
        XCTAssertNil(note.taskLink)
        provider.failing = [:]
        await run()
        XCTAssertNotNil(provider.task(titled: "Flaky"))
        XCTAssertNotNil(note.taskLink)
    }
}
