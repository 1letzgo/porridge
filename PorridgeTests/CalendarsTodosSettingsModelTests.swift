import SwiftData
import XCTest
@testable import Porridge

/// What Settings › Calendars & To-dos shows and does (`CalendarsTodosSettingsModel`, iPhone, iPad and Mac alike):
/// against `FakeReminderBackend`, an in-memory store and key-value storage in memory.
@MainActor
final class CalendarsTodosSettingsModelTests: XCTestCase {
    private var context: ModelContext!
    private var backend: FakeReminderBackend!
    private var folder: URL!
    private var sync: TaskSyncCoordinator!
    private var model: CalendarsTodosSettingsModel!
    private var work: NoteFolder!

    override func setUp() async throws {
        context = try TestStore.context()
        backend = FakeReminderBackend()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarsTodosSettingsModelTests-\(UUID().uuidString)")
        var delays = TaskSyncCoordinator.Delays()
        delays.launch = .seconds(60)
        delays.immediate = .seconds(60)
        let environment = TaskSyncCoordinator.Environment(
            isEnabled: true,
            settings: TaskSyncSettingsStore(defaults: UserDefaults(suiteName: "CTSM-\(UUID().uuidString)")!, cloud: MemoryKeyValueSync()),
            deviceID: "phone", deviceName: "iPhone", linkFolder: folder,
            makeAppleBackend: { [unowned self] in backend },
            appleAccessStatus: { [unowned self] in backend.access },
            storeError: { nil }, delays: delays, observesApp: false
        )
        sync = TaskSyncCoordinator(environment: environment)
        sync.start(context: context)
        let visibility = CalendarVisibilityStore(defaults: UserDefaults(suiteName: "CTSM-\(UUID().uuidString)")!, cloud: nil)
        model = CalendarsTodosSettingsModel(sync: sync, visibility: visibility)
        model.calendarSource = { [(id: "cal-work", title: "Work", account: "iCloud"), (id: "cal-home", title: "Home", account: "iCloud")] }
        model.calendarStatus = { .granted }
        work = NoteFolder(name: "Work")
        context.insert(work)
        try context.save()
        await model.reload()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var bowls: [BowlChoice] { [BowlChoice(key: Projects.key(work), name: "Work")] }
    private func list(_ id: String) -> RemoteList { model.lists.first { $0.id == id }! }

    func testListsAndWhereTheyGo() {
        XCTAssertEqual(model.listRows.map(\.list.id), ["R-inbox", "R-work"], "writable lists only")
        XCTAssertTrue(model.listRows.allSatisfy { $0.target == CalendarsTodosSettingsModel.notSynced })
        XCTAssertEqual(model.accountSummary, "Not Synced")
        let options = model.targetOptions(bowls: bowls)
        XCTAssertEqual(options.map(\.title), ["Inbox", "Work", "Not Synced"])
        let gone = model.targetOptions(bowls: bowls, current: "SOME-ARCHIVED")
        XCTAssertEqual(gone.map(\.title), ["Inbox", "Work", "Unavailable Bowl", "Not Synced"], "a bowl archived since is still named")
    }

    func testAFirstChoiceAsksWithItsPreviewFirst() async {
        let note = Note()
        note.title = "Call Anna"
        note.todoState = .open
        note.projectIDs = [Projects.key(work)]
        context.insert(note)
        backend.put(ReminderRecord(listID: "R-work", title: "Book room"))
        await model.choose(Projects.key(work), for: list("R-work"), bowls: bowls)
        let pending = model.pending
        XCTAssertEqual(pending?.preview, ListPreview(link: 0, importing: 1, export: 1))
        XCTAssertEqual(pending?.title, "Sync “Work” with “Work”?")
        XCTAssertEqual(pending?.message, "1 reminder comes in as a to-do, 1 open to-do goes to the list. From then on, changes go both ways.")
        XCTAssertNil(sync.settings.mapping.target(account: "apple", list: "R-work"), "nothing changes before Sync")
        model.cancelPending()
        XCTAssertNil(model.pending)
        XCTAssertNil(sync.settings.mapping.target(account: "apple", list: "R-work"))

        await model.choose(Projects.key(work), for: list("R-work"), bowls: bowls)
        await model.confirmPending()
        XCTAssertEqual(sync.settings.mapping.target(account: "apple", list: "R-work"), Projects.key(work))
        XCTAssertEqual(model.accountSummary, "1 List")
        // Changing a synced list's bowl asks nothing; Not Synced stops it.
        await model.choose(TaskSyncBowl.inbox, for: list("R-work"), bowls: bowls)
        XCTAssertNil(model.pending)
        XCTAssertEqual(sync.settings.mapping.target(account: "apple", list: "R-work"), TaskSyncBowl.inbox)
        await model.choose(CalendarsTodosSettingsModel.notSynced, for: list("R-work"), bowls: bowls)
        XCTAssertNil(sync.settings.mapping.target(account: "apple", list: "R-work"))
        XCTAssertEqual(model.accountSummary, "Not Synced")
    }

    func testPreviewMessages() {
        let list = RemoteList(accountID: "apple", id: "L", title: "Errands")
        func message(_ link: Int, _ importing: Int, _ export: Int) -> String {
            PendingListChoice(list: list, target: "inbox", targetName: "Inbox", preview: ListPreview(link: link, importing: importing, export: export)).message
        }
        XCTAssertEqual(message(0, 0, 0), "Nothing to bring over yet. From then on, changes go both ways.")
        XCTAssertEqual(message(2, 3, 4), "2 to-dos are linked to their reminders, 3 reminders come in as to-dos, 4 open to-dos go to the list. From then on, changes go both ways.")
        XCTAssertEqual(message(1, 0, 0), "1 to-do is linked to its reminder. From then on, changes go both ways.")
    }

    func testNewTodosGoToThePrimaryListOfABowl() async {
        await sync.setList(account: "apple", list: "R-inbox", title: "Reminders", target: Projects.key(work))
        XCTAssertTrue(model.primaryRows(bowls: bowls).isEmpty, "one list: nothing to choose")
        await sync.setList(account: "apple", list: "R-work", title: "Work", target: Projects.key(work))
        let rows = model.primaryRows(bowls: bowls)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.bowlName, "Work")
        XCTAssertEqual(rows.first?.selected, "R-inbox", "the first list stays the primary one")
        model.setPrimary("R-work", forBowl: Projects.key(work))
        XCTAssertEqual(model.primaryRows(bowls: bowls).first?.selected, "R-work")
        XCTAssertEqual(sync.settings.mapping.primaryList(forBowl: Projects.key(work))?.listID, "R-work")
    }

    func testCalendarsShowOrNot() {
        XCTAssertEqual(model.calendars.map(\.isVisible), [true, true], "every calendar shows at first")
        model.setCalendar("cal-home", visible: false)
        XCTAssertEqual(model.calendars.map(\.isVisible), [true, false])
        XCTAssertFalse(model.visibility.isVisible("cal-home"))
    }

    func testWithoutAccessNoListsAndTheSummarySaysSo() async {
        backend.access = .denied
        await model.reload()
        XCTAssertTrue(model.listRows.isEmpty)
        XCTAssertEqual(model.accountSummary, "No Access")
        model.calendarStatus = { .denied }
        await model.reload()
        XCTAssertTrue(model.calendars.isEmpty)
    }

    func testAFailedRunStaysShownWhileTheNextOneRuns() {
        var status = TaskSyncStatus(lastSync: Date(), outcome: .failed(.unauthorized))
        let problem = CalendarsTodosSettingsModel.failure(of: status, name: "Reminders")
        XCTAssertNotNil(problem)
        status.isRunning = true
        XCTAssertEqual(CalendarsTodosSettingsModel.failure(of: status, name: "Reminders"), problem)
        status.outcome = .done
        XCTAssertNil(CalendarsTodosSettingsModel.failure(of: status, name: "Reminders"))
        XCTAssertNil(CalendarsTodosSettingsModel.failure(of: nil, name: "Reminders"))
    }

    func testPauseRowsAndReview() async {
        await sync.setList(account: "apple", list: "R-inbox", title: "Reminders", target: TaskSyncBowl.inbox)
        for i in 1...6 {
            let note = Note()
            note.title = "Paused \(i)"
            note.todoState = .open
            context.insert(note)
        }
        try? context.save()
        await sync.runAll()
        for record in backend.records.values { try? backend.remove(id: record.localID) }
        await sync.runAll()
        let row = model.pauseRows.first
        XCTAssertEqual(row?.text, "Paused: 6 to-dos would be deleted in “Reminders”.")
        XCTAssertEqual(row?.toTrash.count, 6)
        XCTAssertEqual(row?.toDelete.count, 0)
        XCTAssertEqual(model.statusLine, "Synced just now · 1 list · 6 to-dos")
        // Reminders shows only problems, never the "Synced ..." line.
        XCTAssertNil(model.problemLine)
        model.keepPaused(row!)
        XCTAssertTrue(model.pauseRows.isEmpty)
    }

    func testBowlsThatCanTakeAList() throws {
        let archived = NoteFolder(name: "Old")
        archived.archivedAt = Date()
        let shared = NoteFolder(name: "Family")
        let choices = BowlChoice.available([work, archived, shared], isShared: { $0 == shared.id })
        XCTAssertEqual(choices.map(\.name), ["Work"])
    }
}
