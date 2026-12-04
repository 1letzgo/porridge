import SwiftData
import XCTest
@testable import Porridge

/// The widgets' copy of the notes, the ticks queued in a widget, the `porridge://` links and the shortcuts' logic.
@MainActor
final class WidgetDataTests: XCTestCase {
    private var root: URL!
    private let calendar = Calendar(identifier: .gregorian)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetDataTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        WidgetStore.rootOverride = root
        ShareInbox.rootOverride = root
    }

    override func tearDown() async throws {
        WidgetStore.rootOverride = nil
        ShareInbox.rootOverride = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func date(_ key: String) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 10))!
    }

    @discardableResult
    private func todo(_ title: String, due: String? = nil, done: Bool = false, in context: ModelContext) -> Note {
        let note = Note()
        note.title = title
        note.todoState = done ? .done : .open
        note.todoDueDay = due
        context.insert(note)
        return note
    }

    // MARK: Links

    func testLinksRoundTrip() {
        let id = UUID()
        let actions: [QuickAction] = [.newNote, .startMeeting, .openToday, .openInbox, .openBowls, .openChat, .search("Q3 plan & budget"), .openNote(id)]
        for action in actions {
            XCTAssertEqual(QuickAction(url: action.url), action, action.url.absoluteString)
        }
        // Entries are linked like the links between entries; the older `note/` form still opens them.
        XCTAssertEqual(QuickAction.openNote(id).url, PorridgeURL.entry(id))
        XCTAssertEqual(QuickAction.openNote(id).url.absoluteString, "porridge://entry/\(id.uuidString)")
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://note/\(id.uuidString)")!), .openNote(id))
        XCTAssertNil(QuickAction(url: URL(string: "porridge://entry/\(id.uuidString)/more")!))
        XCTAssertNil(QuickAction(url: URL(string: "porridge://elsewhere")!))
        XCTAssertNil(QuickAction(url: URL(string: "https://inbox")!))
        XCTAssertNil(QuickAction(url: URL(string: "porridge://note/not-an-id")!))
    }

    // MARK: Building the snapshot

    func testSnapshotHasTheInboxAndTheOpenTodosByDueDay() throws {
        let context = try TestStore.context()
        let filed = Note()
        filed.title = "Filed"
        filed.projectIDs = [UUID().uuidString]
        context.insert(filed)
        let deleted = Note()
        deleted.title = "Deleted"
        deleted.deletedAt = Date()
        context.insert(deleted)
        let older = Note()
        older.title = "Older"
        older.createdAt = Date(timeIntervalSinceNow: -100)
        context.insert(older)
        todo("Later", due: "2026-11-30", in: context)
        todo("Undated", in: context)
        todo("Overdue", due: "2026-11-20", in: context)
        todo("Done", due: "2026-11-20", done: true, in: context)
        let repeating = todo("Plants", due: "2026-11-22", in: context)
        repeating.todoRepeat = .weekly
        let gone = todo("Gone", due: "2026-11-22", in: context)
        gone.deletedAt = Date()
        try context.save()

        let notes = try context.fetch(FetchDescriptor<Note>())
        let snapshot = WidgetSync.snapshot(notes, isReadOnly: { $0.title == "Later" }, now: date("2026-11-22"))

        XCTAssertEqual(snapshot.openTodoCount, 4)
        XCTAssertEqual(snapshot.todos.map(\.title), ["Overdue", "Plants", "Later", "Undated"])
        XCTAssertEqual(snapshot.todos.first { $0.title == "Plants" }?.isRepeating, true)
        XCTAssertEqual(snapshot.todos.first { $0.title == "Later" }?.isReadOnly, true)
        XCTAssertEqual(snapshot.todos.first { $0.title == "Overdue" }?.isReadOnly, false)
        // The inbox: everything in no bowl and not deleted, newest first; to-dos are entries too.
        XCTAssertEqual(snapshot.inboxCount, 6)
        XCTAssertFalse(snapshot.inbox.contains { $0.title == "Filed" || $0.title == "Deleted" })
        XCTAssertEqual(snapshot.inbox.last?.title, "Older")
        XCTAssertEqual(snapshot.inbox.first { $0.title == "Overdue" }?.symbol, "checklist")
    }

    func testEntriesPutAwayForLaterBeforeAreCountedInTheInbox() throws {
        let context = try TestStore.context()
        let now = date("2026-11-22")
        let waiting = Note()
        waiting.title = "Waiting"
        waiting.createdAt = now.addingTimeInterval(-300)
        context.insert(waiting)
        // Put away by an older version: the mark is not read, the entry waits in the Inbox.
        let snoozed = Note()
        snoozed.title = "Snoozed"
        snoozed.createdAt = now.addingTimeInterval(-60)
        snoozed.todoSuggestionsRaw = TodoSuggestions.encode([InboxSnooze.storageKey: "4102444800", InboxSnooze.unofferedKey: "1"])
        context.insert(snoozed)
        try context.save()

        let snapshot = WidgetSync.snapshot(try context.fetch(FetchDescriptor<Note>()), isReadOnly: { _ in false }, now: now)
        XCTAssertEqual(snapshot.inboxCount, 2)
        XCTAssertEqual(snapshot.inbox.map(\.title), ["Snoozed", "Waiting"])
    }

    func testDueTodayPutsOverdueFirstAndLeavesOutLaterAndUndated() {
        let snapshot = WidgetSnapshot(openTodoCount: 5, todos: [
            .init(id: "A", title: "Today 1", due: "2026-11-22"),
            .init(id: "B", title: "Late", due: "2026-11-21"),
            .init(id: "C", title: "Later", due: "2026-11-23"),
            .init(id: "D", title: "Undated"),
            .init(id: "E", title: "Very late", due: "2026-10-01"),
        ])
        let now = date("2026-11-22")
        XCTAssertEqual(snapshot.dueToday(now: now, calendar: calendar).map(\.id), ["E", "B", "A"])
        XCTAssertEqual(snapshot.overdueCount(now: now, calendar: calendar), 2)
        XCTAssertTrue(WidgetSnapshot.isOverdue(snapshot.todos[1], now: now, calendar: calendar))
        XCTAssertFalse(WidgetSnapshot.isOverdue(snapshot.todos[0], now: now, calendar: calendar))
        // The next day, today's become overdue.
        XCTAssertEqual(snapshot.overdueCount(now: date("2026-11-23"), calendar: calendar), 3)
        XCTAssertEqual(WidgetSnapshot.dueLabel("2026-11-21", now: now, calendar: calendar), "Yesterday")
    }

    func testTicksWaitingForTheAppLeaveTheListAndTheCount() {
        let snapshot = WidgetSnapshot(openTodoCount: 10, todos: [
            .init(id: "A", title: "Once", due: "2026-11-22"),
            .init(id: "B", title: "Weekly", due: "2026-11-22", isRepeating: true),
            .init(id: "C", title: "Other", due: "2026-11-22"),
        ])
        let after = snapshot.applying([.init(id: "A", due: "2026-11-22"), .init(id: "B", due: "2026-11-22")])
        XCTAssertEqual(after.todos.map(\.id), ["C"])
        // A repeating one stays open (it only moves on): only the other leaves the count.
        XCTAssertEqual(after.openTodoCount, 9)
        XCTAssertEqual(GetOpenTodosIntent.titles(snapshot, pending: [.init(id: "C")]), ["Once", "Weekly"])
        XCTAssertEqual(GetOpenTodosIntent.titles(nil, pending: []), [])
    }

    // MARK: Appointments in the Today widget

    /// A fixed day in a fixed time zone: 2026-12-01 at `hour`:`minute` in Berlin.
    private let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 1) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func appointment(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false) -> WidgetSnapshot.Appointment {
        WidgetSnapshot.Appointment(id: id, title: id, start: start, end: end, isAllDay: allDay)
    }

    func testTheWidgetShowsTheRunningAppointmentFirstThenThoseToComeAndLeavesOutOverOnes() {
        let snapshot = WidgetSnapshot(appointments: [
            appointment("Holiday", at(0), at(0, day: 2), allDay: true),
            appointment("Breakfast", at(8), at(9)),
            appointment("Standup", at(9, 30), at(10, 15)),
            appointment("Review", at(10), at(11)),
            appointment("Lunch", at(12), at(13)),
            appointment("Late call", at(23, 30), at(0, 30, day: 2)),
            appointment("Tomorrow", at(9, day: 2), at(10, day: 2)),
            appointment("Trip", at(0, day: 2), at(0, day: 4), allDay: true),
        ])
        let now = at(10, 5)
        // Two on now (by start), then the rest of today, today's all-day one last; over and tomorrow's ones not.
        XCTAssertEqual(snapshot.appointmentsShown(now: now, calendar: berlin).map(\.id), ["Standup", "Review", "Lunch", "Late call", "Holiday"])
        XCTAssertTrue(WidgetSnapshot.isRunning(snapshot.appointments[2], now: now))
        XCTAssertFalse(WidgetSnapshot.isRunning(snapshot.appointments[4], now: now))
        XCTAssertFalse(WidgetSnapshot.isRunning(snapshot.appointments[0], now: now), "all-day ones are never on now")
        // At its end an appointment leaves the list.
        XCTAssertEqual(snapshot.appointmentsShown(now: at(10, 15), calendar: berlin).first?.id, "Review")
        // After midnight: the call still on, then tomorrow's, which is today now, and the trip.
        XCTAssertEqual(snapshot.appointmentsShown(now: at(0, 10, day: 2), calendar: berlin).map(\.id), ["Late call", "Tomorrow", "Trip"])
        // Without appointments (no calendar access): nothing.
        XCTAssertEqual(WidgetSnapshot().appointmentsShown(now: now, calendar: berlin), [])
    }

    func testTheTimelineHasAnEntryAtEachStartAndEndAndAtMidnight() {
        let snapshot = WidgetSnapshot(appointments: [
            appointment("Over", at(8), at(9)),
            appointment("Standup", at(9, 30), at(10, 15)),
            appointment("Lunch", at(12), at(13)),
            appointment("Holiday", at(0), at(0, day: 2), allDay: true),
            appointment("Tomorrow", at(9, day: 2), at(10, day: 2)),
            appointment("Far", at(9, day: 3), at(10, day: 3)),
        ])
        let now = at(10)
        XCTAssertEqual(snapshot.timelineDates(now: now, calendar: berlin), [
            now, at(10, 15), at(12), at(13), at(0, day: 2), at(9, day: 2), at(10, day: 2), at(0, day: 3),
        ])
        // Without appointments: now and the next two midnights, as before plus one.
        XCTAssertEqual(WidgetSnapshot().timelineDates(now: now, calendar: berlin), [now, at(0, day: 2), at(0, day: 3)])
        XCTAssertEqual(snapshot.timelineDates(now: now, calendar: berlin, limit: 3).count, 3)
    }

    func testTheTodayWidgetsHeadCountsOnlyWhatItsListShows() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = berlin.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!
        // Three open to-dos, none due today or late: the list says "Nothing due today.", so the head counts nothing
        // (it said "3 open" before).
        var later = WidgetSnapshot(openTodoCount: 3, todos: [
            .init(id: "a", title: "Tomorrow", due: "2026-12-05"),
            .init(id: "b", title: "Next week", due: "2026-12-11"),
            .init(id: "c", title: "Someday", due: nil),
        ])
        XCTAssertTrue(later.dueToday(now: now, calendar: berlin).isEmpty)
        XCTAssertNil(later.todayHeadCount(now: now, calendar: berlin))
        // One late, one due today, one tomorrow: the head counts the two rows the list shows, one of them late.
        later.todos = [
            .init(id: "a", title: "Late", due: "2026-12-03"),
            .init(id: "b", title: "Today", due: "2026-12-04"),
            .init(id: "c", title: "Tomorrow", due: "2026-12-05"),
        ]
        let count = later.todayHeadCount(now: now, calendar: berlin)
        XCTAssertEqual(count?.due, later.dueToday(now: now, calendar: berlin).count)
        XCTAssertEqual(count?.due, 2)
        XCTAssertEqual(count?.overdue, 1)
    }

    func testTheTodayWidgetShowsTheDateAndTurnsOverAtMidnight() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let friday = berlin.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23, minute: 50))!
        let english = WidgetSnapshot.todayHeadline(friday, calendar: berlin, locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(english.weekday, "Friday")
        XCTAssertEqual(english.day, "4 December")
        XCTAssertEqual(WidgetSnapshot.todayHeadline(friday, compact: true, calendar: berlin, locale: Locale(identifier: "en_GB")).day, "4 Dec")
        let german = WidgetSnapshot.todayHeadline(friday, calendar: berlin, locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.weekday, "Freitag")
        XCTAssertEqual(german.day, "4. Dezember")
        // The next entry is the next midnight, so the date is never a day behind.
        let midnight = berlin.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        let dates = WidgetSnapshot().timelineDates(now: friday, calendar: berlin)
        XCTAssertEqual(dates.dropFirst().first, midnight)
        XCTAssertEqual(WidgetSnapshot.todayHeadline(midnight, calendar: berlin, locale: Locale(identifier: "en_GB")).weekday, "Saturday")
    }

    func testAppointmentsAndTodosShareTheRowsOfEachSize() {
        // Small and medium: three rows. Small gives appointments one while there are to-dos, medium two.
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 4, todos: 5, budget: 3, appointmentCap: 1), .init(appointments: 1, todos: 2))
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 4, todos: 5, budget: 3, appointmentCap: 2), .init(appointments: 2, todos: 1))
        // Room the to-dos leave goes to appointments; without to-dos they take every row.
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 4, todos: 1, budget: 3, appointmentCap: 1), .init(appointments: 2, todos: 1))
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 4, todos: 0, budget: 3, appointmentCap: 1), .init(appointments: 3, todos: 0))
        // Fewer appointments than their rows: the to-dos get the rest.
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 1, todos: 12, budget: 9, appointmentCap: 4), .init(appointments: 1, todos: 8))
        // Large: nine rows, at most four appointments while there are to-dos.
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 6, todos: 9, budget: 9, appointmentCap: 4), .init(appointments: 4, todos: 5))
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 0, todos: 12, budget: 9, appointmentCap: 4), .init(appointments: 0, todos: 9))
        // To-dos always keep a row.
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 5, todos: 2, budget: 3, appointmentCap: 9), .init(appointments: 2, todos: 1))
        // One row: the appointment gets it, not a to-do (the medium widget on an iPhone SE).
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 2, todos: 3, budget: 1, appointmentCap: 2), .init(appointments: 1, todos: 0))
        XCTAssertEqual(WidgetSnapshot.todayRows(appointments: 0, todos: 3, budget: 1, appointmentCap: 2), .init(appointments: 0, todos: 1))
    }

    func testTheSnapshotCarriesTheAppointmentsOnceWithoutDeclinedOnes() throws {
        let context = try TestStore.context()
        let standup = CalendarAppointment(id: "e1", title: "Standup", start: at(9, 30), end: at(10), isAllDay: false, calendarName: "Work", externalID: "S", calendarColor: "#1BADF8")
        var declined = CalendarAppointment(id: "e2", title: "Declined", start: at(11), end: at(12), isAllDay: false, calendarName: "Work")
        declined.isDeclined = true
        let late = CalendarAppointment(id: "e3", title: "Late call", start: at(23, 30), end: at(0, 30, day: 2), isAllDay: false, calendarName: "Work")
        let breakfast = CalendarAppointment(id: "e4", title: "Breakfast", start: at(8), end: at(9), isAllDay: false, calendarName: "Home")
        // Today's reading and tomorrow's both carry the call that runs past midnight.
        let snapshot = WidgetSync.snapshot([], appointments: [standup, declined, late, breakfast, late], isReadOnly: { _ in false }, now: at(7))
        XCTAssertEqual(snapshot.appointments.map(\.title), ["Breakfast", "Standup", "Late call"])
        XCTAssertEqual(snapshot.appointments[1].id, standup.key)
        XCTAssertEqual(snapshot.appointments[1].start, at(9, 30))
        // The calendar's color comes along (for the widget's square); unknown stays nil (navy there).
        XCTAssertEqual(snapshot.appointments[1].calendarColor, "#1BADF8")
        XCTAssertNil(snapshot.appointments[0].calendarColor)
        XCTAssertNotNil(CalendarColorHex.rgb("#1BADF8"))
        XCTAssertNil(CalendarColorHex.rgb("blue"))
        // The widget says "Now · until …" in the app's words (`AppointmentTime`, also Today's timeline).
        XCTAssertEqual(AppointmentTime.runningUntil(at(10)), String(localized: "Now · until \(AppointmentTime.time(at(10)))"))
        XCTAssertEqual(TodayPlan.time(at(10)), AppointmentTime.time(at(10)))
        // Without appointments (no calendar access) the snapshot has none, as before.
        XCTAssertEqual(WidgetSync.snapshot(try context.fetch(FetchDescriptor<Note>()), isReadOnly: { _ in false }).appointments, [])
    }

    func testASnapshotWrittenBeforeTheAppointmentsStillReads() throws {
        let old = #"{"generatedAt":0,"inbox":[],"inboxCount":3,"openTodoCount":1,"todos":[{"id":"A","title":"Once","isRepeating":false,"isReadOnly":false}]}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        XCTAssertEqual(snapshot.inboxCount, 3)
        XCTAssertEqual(snapshot.appointments, [])
        // And one with them goes there and back.
        let withAppointments = WidgetSnapshot(appointments: [appointment("Standup", at(9), at(10))])
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(withAppointments)), withAppointments)
    }

    // MARK: The files in the app group

    func testSnapshotIsOnlyWrittenWhenItChanged() {
        XCTAssertNil(WidgetStore.snapshot())
        var snapshot = WidgetSnapshot(inboxCount: 2)
        XCTAssertTrue(WidgetStore.write(snapshot))
        XCTAssertEqual(WidgetStore.snapshot()?.inboxCount, 2)
        // Only a newer time: nothing to reload.
        snapshot.generatedAt = Date(timeIntervalSinceNow: 60)
        XCTAssertFalse(WidgetStore.write(snapshot))
        snapshot.inboxCount = 3
        XCTAssertTrue(WidgetStore.write(snapshot))
    }

    func testQueuedTicksReplaceEachOtherAndCanBeTakenOut() {
        WidgetStore.queueCompletion(.init(id: "A", due: "2026-11-21"))
        WidgetStore.queueCompletion(.init(id: "B"))
        WidgetStore.queueCompletion(.init(id: "A", due: "2026-11-22"))
        XCTAssertEqual(WidgetStore.pendingCompletions().map(\.id), ["B", "A"])
        XCTAssertEqual(WidgetStore.pendingCompletions().last?.due, "2026-11-22")
        let handled = WidgetStore.pendingCompletions()
        // Ticked again while the app was applying the others: that tick stays.
        WidgetStore.queueCompletion(.init(id: "B", date: Date(timeIntervalSinceNow: 5)))
        WidgetStore.removeCompletions(handled)
        XCTAssertEqual(WidgetStore.pendingCompletions().map(\.id), ["B"])
        WidgetStore.removeCompletions(WidgetStore.pendingCompletions())
        XCTAssertTrue(WidgetStore.pendingCompletions().isEmpty)
    }

    // MARK: Applying a tick

    func testATickIsDoneLikeInTheApp() throws {
        let context = try TestStore.context()
        let note = todo("Invoice", due: "2026-11-20", in: context)
        note.text = "- [ ] Print\n- [ ] Send"
        try context.save()

        XCTAssertTrue(WidgetSync.apply(.init(id: note.id.uuidString, due: "2026-11-20"), in: context))
        XCTAssertTrue(note.isDone)
        XCTAssertNotNil(note.todoDoneAt)
        XCTAssertEqual(Todos.progress(note.text).done, 2, "done ticks every subtask")
        // Done already: nothing more happens.
        XCTAssertFalse(WidgetSync.apply(.init(id: note.id.uuidString, due: "2026-11-20"), in: context))
    }

    func testARepeatingTodoMovesOnOnceAndNotForAStaleTick() throws {
        let context = try TestStore.context()
        let today = Todos.dueKey(Date())
        let note = todo("Plants", due: today, in: context)
        note.todoRepeat = .daily
        try context.save()

        XCTAssertTrue(WidgetSync.apply(.init(id: note.id.uuidString, due: today), in: context))
        XCTAssertFalse(note.isDone, "a repeating to-do stays open")
        XCTAssertNotNil(note.todoDue)
        XCTAssertGreaterThan(note.todoDue!, today)
        let next = note.todoDue
        // The same tick again (it showed the old due day): no second occurrence skipped.
        XCTAssertFalse(WidgetSync.apply(.init(id: note.id.uuidString, due: today), in: context))
        XCTAssertEqual(note.todoDue, next)
    }

    func testViewOnlyDeletedAndUnknownEntriesStayAsTheyAre() throws {
        let context = try TestStore.context()
        let shared = todo("Shared", in: context)
        let deleted = todo("Deleted", in: context)
        deleted.deletedAt = Date()
        let plain = Note()
        context.insert(plain)
        try context.save()

        XCTAssertFalse(WidgetSync.apply(.init(id: shared.id.uuidString), in: context, isReadOnly: { _ in true }))
        XCTAssertFalse(shared.isDone)
        XCTAssertFalse(WidgetSync.apply(.init(id: deleted.id.uuidString), in: context))
        XCTAssertFalse(deleted.isDone)
        XCTAssertFalse(WidgetSync.apply(.init(id: plain.id.uuidString), in: context))
        XCTAssertNil(plain.todoState)
        XCTAssertFalse(WidgetSync.apply(.init(id: UUID().uuidString), in: context))
        XCTAssertFalse(WidgetSync.apply(.init(id: "nonsense"), in: context))
    }

    func testATickFromBeforeTheToDoChangedIsNotApplied() throws {
        let context = try TestStore.context()
        let note = todo("Reopened", in: context)
        let tick = WidgetStore.Completion(id: note.id.uuidString, date: Date(timeIntervalSinceNow: -60))
        note.updatedAt = Date()
        try context.save()
        XCTAssertFalse(WidgetSync.apply(tick, in: context))
        XCTAssertFalse(note.isDone)
        XCTAssertTrue(WidgetSync.apply(.init(id: note.id.uuidString), in: context))
    }

    func testPendingTicksAreAppliedAndTheQueueEmptied() throws {
        let context = try TestStore.context()
        let a = todo("A", in: context)
        let b = todo("B", in: context)
        try context.save()
        WidgetStore.queueCompletion(.init(id: a.id.uuidString))
        WidgetStore.queueCompletion(.init(id: b.id.uuidString))
        WidgetStore.queueCompletion(.init(id: UUID().uuidString))

        XCTAssertEqual(WidgetSync.applyPending(in: context, isReadOnly: { $0.title == "B" }), 1)
        XCTAssertTrue(a.isDone)
        XCTAssertFalse(b.isDone)
        XCTAssertTrue(WidgetStore.pendingCompletions().isEmpty, "what cannot be applied is dropped, not kept")
    }

    // MARK: Add to Inbox

    func testAddToInboxBecomesANoteOfTheUsersOwn() throws {
        try WidgetSync.addToInbox("  Buy a new kettle \n")
        try WidgetSync.addToInbox("   ")
        let pending = ShareInbox.pending()
        XCTAssertEqual(pending.map(\.text), ["Buy a new kettle"])
        XCTAssertEqual(pending.first?.source, ShareInbox.Entry.ownWords)

        let context = try TestStore.context()
        ShareImport.importInbox(context: context, processing: ProcessingService(container: context.container))
        let notes = try context.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(notes.map(\.text), ["Buy a new kettle"])
        XCTAssertEqual(notes.first?.source, .note)
        XCTAssertTrue(notes.first?.isInInbox ?? false)
        XCTAssertTrue(notes.first?.canBeTodo ?? false, "own words can become a to-do, unlike shared text")
        XCTAssertTrue(ShareInbox.pending().isEmpty)
    }
}
