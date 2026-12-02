import SwiftData
import UserNotifications
import XCTest
@testable import Porridge

/// A stand-in for the system's notification center: what is planned and shown, how often it was changed and asked.
@MainActor
private final class FakeNotificationCenter: TodoNotificationCenter {
    var planned: [String: TodoReminders.Plan] = [:]
    var shown: Set<String> = []
    var adds = 0
    var removes = 0
    var asks = 0
    var state: TodoNotificationPermission = .allowed
    var answer = true

    func pending() async -> [String: String] { planned.mapValues(\.fingerprint) }
    func delivered() async -> [String] { shown.sorted() }
    func add(_ plan: TodoReminders.Plan) async {
        planned[plan.id] = plan
        adds += 1
    }
    func removePending(_ ids: [String]) {
        ids.forEach { planned[$0] = nil }
        removes += ids.count
    }
    func removeDelivered(_ ids: [String]) { ids.forEach { shown.remove($0) } }
    func permission() async -> TodoNotificationPermission { state }
    func requestPermission() async -> Bool {
        asks += 1
        state = answer ? .allowed : .denied
        return answer
    }
}

/// The reminders of to-dos (`TodoReminder`, `TodoReminders`, `TodoReminderScheduler`): the stored form, what is
/// planned (the next 40, nothing past, done or deleted), planning only what differs, the reminder following the due
/// day, a repeat and "Tomorrow", Mark as Done, summer time, the switch and the permission. Fixed clock and zone
/// (Berlin), a stand-in center: no real notification, no system dialog.
@MainActor
final class TodoRemindersTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    /// Wednesday, 25 November 2026, 10:00 in Berlin.
    private lazy var now = at(2026, 11, 25, 10, 0)

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// The formatter puts a narrow no-break space before "PM".
    private func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private func todo(_ title: String, remind: String?, in context: ModelContext) -> Note {
        let note = EntryFixtures.todo(title, due: remind.map { String($0.prefix(10)) }, in: context)
        note.setMark(.remind, remind)
        return note
    }

    private func scheduler(_ center: FakeNotificationCenter, _ context: ModelContext, enabled: Bool = true) -> TodoReminderScheduler {
        let scheduler = TodoReminderScheduler(center: center)
        scheduler.attach(context)
        scheduler.now = { [unowned self] in now }
        scheduler.calendar = { [unowned self] in calendar }
        scheduler.isEnabled = { enabled }
        return scheduler
    }

    // MARK: The stored form

    func testStoredForm() {
        let reminder = TodoReminder("2026-11-26T15:05")
        XCTAssertEqual(reminder, TodoReminder(day: "2026-11-26", hour: 15, minute: 5))
        XCTAssertEqual(reminder?.raw, "2026-11-26T15:05")
        XCTAssertEqual(reminder?.on(day: "2026-12-01").raw, "2026-12-01T15:05")
        for bad in ["2026-11-26T25:00", "2026-11-26T15:60", "2026-11-26 15:00", "2026-11-26T5:00", "tomorrow", "", "none"] {
            XCTAssertNil(TodoReminder(bad), bad)
        }
        XCTAssertNil(TodoReminder(nil))
        XCTAssertEqual(TodoReminder(date: at(2026, 12, 3, 8, 45), calendar: calendar).raw, "2026-12-03T08:45")
        XCTAssertEqual(plain(TodoReminder("2026-11-26T15:00")?.timeText(calendar: calendar, locale: Locale(identifier: "en_US"))), "3:00 PM")
        XCTAssertEqual(TodoReminder("2026-11-26T15:00")?.timeText(calendar: calendar, locale: Locale(identifier: "de_DE")), "15:00")

        // Only a to-do has one.
        let note = Note()
        note.setMark(.remind, "2026-11-26T15:00")
        XCTAssertNil(note.todoReminder)
        note.todoState = .open
        XCTAssertEqual(note.todoReminder?.hour, 15)
    }

    func testLabelsAndPresets() throws {
        let context = try TestStore.context()
        let note = todo("Call Mom", remind: "2026-11-26T15:00", in: context)
        XCTAssertEqual(plain(TodoReminders.label(note, now: now, calendar: calendar, locale: Locale(identifier: "en_US"))), "Tomorrow, 3:00 PM")
        XCTAssertNil(TodoReminders.rowTime(note, now: now, calendar: calendar), "the row shows the time only on the day")
        note.todoDueDay = "2026-11-25"
        note.setMark(.remind, "2026-11-25T15:00")
        XCTAssertEqual(plain(TodoReminders.rowTime(note, now: now, calendar: calendar, locale: Locale(identifier: "en_US"))), "3:00 PM")

        // Presets: the times still ahead on the due day (today: from noon on); tomorrow all five.
        XCTAssertEqual(TodoReminders.presets(for: note, now: now, calendar: calendar).map(\.hour), [12, 15, 18, 20])
        note.todoDueDay = "2026-11-26"
        XCTAssertEqual(TodoReminders.presets(for: note, now: now, calendar: calendar).map(\.raw).first, "2026-11-26T09:00")
        // Late or without a due day: today.
        note.todoDueDay = "2026-11-20"
        XCTAssertEqual(TodoReminders.reminderDay(for: note, now: now, calendar: calendar), "2026-11-25")
        note.todoDueDay = nil
        XCTAssertEqual(TodoReminders.reminderDay(for: note, now: now, calendar: calendar), "2026-11-25")
    }

    // MARK: What is planned

    func testPlansTheNextFortyAndNothingPastDoneOrDeleted() throws {
        let context = try TestStore.context()
        let kitchen = EntryFixtures.bowl("Kitchen", in: context)
        var notes: [Note] = []
        // 45 reminders, one an hour from 11:00 on.
        for i in 0..<45 {
            let fire = now.addingTimeInterval(Double(i + 1) * 3600)
            notes.append(todo("Task \(i)", remind: TodoReminder(date: fire, calendar: calendar).raw, in: context))
        }
        EntryFixtures.file(notes[0], into: kitchen)
        let past = todo("Past", remind: "2026-11-25T09:59", in: context)
        let done = todo("Done", remind: "2026-11-25T11:30", in: context)
        done.todoState = .done
        let deleted = todo("Deleted", remind: "2026-11-25T11:30", in: context)
        deleted.deletedAt = now
        let note = todo("A note again", remind: "2026-11-25T11:30", in: context)
        note.todoState = TodoState.none
        let plain = todo("No reminder", remind: nil, in: context)
        plain.todoDueDay = "2026-11-25"

        let plans = TodoReminders.plans(for: notes + [past, done, deleted, note, plain], bowlNames: [Projects.key(kitchen): "Kitchen"],
                                        now: now, calendar: calendar)
        XCTAssertEqual(plans.count, TodoReminders.limit)
        XCTAssertEqual(TodoReminders.limit, 40, "the meetings keep their 20 of iOS's 64")
        XCTAssertEqual(plans.map(\.title), (0..<40).map { "Task \($0)" }, "the ones that ring first, in order")
        XCTAssertEqual(plans[0].body, "Kitchen", "the text names the bowl")
        XCTAssertEqual(plans[1].body, "To-do")
        XCTAssertEqual(plans[0].id, "todo-" + notes[0].id.uuidString)
        XCTAssertEqual(TodoReminders.noteID(fromIdentifier: plans[0].id), notes[0].id)
        XCTAssertEqual(plans[0].components, DateComponents(year: 2026, month: 11, day: 25, hour: 11, minute: 0))
        XCTAssertNil(TodoReminders.noteID(fromIdentifier: "meeting-x"))
    }

    func testPlansOnlyWhatDiffers() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let a = todo("Call Mom", remind: "2026-11-26T15:00", in: context)
        let b = todo("Water plants", remind: "2026-11-27T09:00", in: context)
        try context.save()
        // A notification of another kind is never touched.
        let scheduler = scheduler(center, context)
        await scheduler.refresh()
        XCTAssertEqual(Set(center.planned.keys), [TodoReminders.identifier(a.id), TodoReminders.identifier(b.id)])
        XCTAssertEqual(center.adds, 2)

        // Again: nothing changes.
        await scheduler.refresh()
        XCTAssertEqual(center.adds, 2)
        XCTAssertEqual(center.removes, 0)

        // A new title: only that one again.
        a.title = "Call Dad"
        await scheduler.refresh()
        XCTAssertEqual(center.adds, 3)
        XCTAssertEqual(center.removes, 1)
        XCTAssertEqual(center.planned[TodoReminders.identifier(a.id)]?.title, "Call Dad")

        // Done and deleted: gone, also from what was shown.
        center.shown = [TodoReminders.identifier(a.id), TodoReminders.identifier(b.id)]
        Todos.setDone(true, a, in: context)
        b.deletedAt = now
        await scheduler.refresh()
        XCTAssertTrue(center.planned.isEmpty)
        XCTAssertTrue(center.shown.isEmpty)
    }

    func testACopyInABowlIMayOnlySeeDoesNotRing() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let copy = todo("The owner's", remind: "2026-11-26T15:00", in: context)
        copy.shareCopyToken = "token"
        let mine = todo("Mine", remind: "2026-11-26T16:00", in: context)
        try context.save()
        var viewOnly = true
        let scheduler = scheduler(center, context)
        scheduler.isSilenced = { $0.shareCopyToken != nil && viewOnly }
        center.shown = [TodoReminders.identifier(copy.id)]
        await scheduler.refresh()
        XCTAssertEqual(Set(center.planned.keys), [TodoReminders.identifier(mine.id)])
        XCTAssertTrue(center.shown.isEmpty, "one shown before goes as well")

        // Allowed to edit the bowl: it rings like any to-do.
        viewOnly = false
        await scheduler.refresh()
        XCTAssertEqual(Set(center.planned.keys), [TodoReminders.identifier(mine.id), TodoReminders.identifier(copy.id)])
        XCTAssertEqual(TodoReminders.plans(for: [copy, mine], now: now, calendar: calendar) { $0 === copy }.map(\.noteID), [mine.id])
    }

    func testOnlyCopiesInABowlIMayNotEditAreSilenced() {
        let note = Note()
        XCTAssertFalse(TodoReminders.isSilenced(note), "nothing is shared here")
        note.shareCopyToken = "token"
        XCTAssertFalse(TodoReminders.isSilenced(note), "a copy in no bowl I may only see")
    }

    func testAShownReminderStaysWhileTheToDoIsOpen() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let rang = todo("Rang", remind: "2026-11-25T09:00", in: context)
        try context.save()
        center.shown = [TodoReminders.identifier(rang.id)]
        await scheduler(center, context).refresh()
        XCTAssertEqual(center.shown, [TodoReminders.identifier(rang.id)], "open, its time has come: it stays shown")
        XCTAssertTrue(center.planned.isEmpty, "a time past is not planned")
    }

    // MARK: The reminder follows the due day

    func testFollowsTheDueDay() throws {
        let context = try TestStore.context()
        let note = todo("Call Mom", remind: "2026-11-26T15:00", in: context)
        Todos.setDue("2026-12-01", note, in: context)
        XCTAssertEqual(note.mark(.remind), "2026-12-01T15:00", "a new due day takes the reminder along, same time")
        Todos.setDue(nil, note, in: context)
        XCTAssertNil(note.mark(.remind), "no due day, no reminder")
        XCTAssertEqual(note.todoDueDay, Todos.clearedDue)

        // Set without a due day: the reminder's day becomes the due day.
        let fresh = todo("Pay rent", remind: nil, in: context)
        Todos.setReminder(TodoReminder(day: "2026-11-30", hour: 8, minute: 0), fresh, in: context)
        XCTAssertEqual(fresh.todoDueDay, "2026-11-30")
        XCTAssertEqual(fresh.mark(.remind), "2026-11-30T08:00")
        // On another day: the due day moves to it.
        Todos.setReminder(TodoReminder(day: "2026-12-02", hour: 18, minute: 30), fresh, in: context)
        XCTAssertEqual(fresh.todoDueDay, "2026-12-02")
        Todos.setReminder(nil, fresh, in: context)
        XCTAssertNil(fresh.mark(.remind))
        XCTAssertEqual(fresh.todoDueDay, "2026-12-02", "No Reminder keeps the due day")

        // A note is no to-do: nothing set.
        let plain = EntryFixtures.note("Plain", in: context)
        Todos.setReminder(TodoReminder(day: "2026-11-30", hour: 8, minute: 0), plain, in: context)
        XCTAssertNil(plain.mark(.remind))
        // A to-do turned back into a note loses it.
        Todos.setReminder(TodoReminder(day: "2026-11-30", hour: 8, minute: 0), fresh, in: context)
        Todos.setTodo(false, fresh, in: context)
        XCTAssertNil(fresh.mark(.remind))
    }

    func testUndoOfSeveralDueDaysBringsTheReminderBack() throws {
        let context = try TestStore.context()
        let a = todo("A", remind: "2026-11-26T15:00", in: context)
        let b = todo("B", remind: nil, in: context)
        let toast = UndoToast()
        Undoable.due(nil, [a, b], in: context, toast: toast)
        XCTAssertNil(a.mark(.remind))
        toast.undo()
        XCTAssertEqual(a.mark(.remind), "2026-11-26T15:00")
        XCTAssertEqual(a.todoDueDay, "2026-11-26")
    }

    func testRepeatTakesTheReminderToTheNextRound() throws {
        let context = try TestStore.context()
        let note = todo("Water plants", remind: "2026-11-25T18:00", in: context)
        note.todoRepeat = .weekly
        Todos.rollOver(note, now: now, calendar: calendar)
        XCTAssertEqual(note.todoDueDay, "2026-12-02")
        XCTAssertEqual(note.mark(.remind), "2026-12-02T18:00")
        XCTAssertFalse(note.isDone)
    }

    // MARK: Actions

    func testTomorrowMovesDueAndReminder() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let note = todo("Call Mom", remind: "2026-11-25T09:30", in: context)
        try context.save()
        let id = TodoReminders.identifier(note.id)
        center.shown = [id]
        await scheduler(center, context).handle(action: TodoReminders.tomorrowAction, identifier: id)
        XCTAssertEqual(note.todoDueDay, "2026-11-26")
        XCTAssertEqual(note.mark(.remind), "2026-11-26T09:30")
        XCTAssertTrue(center.shown.isEmpty, "the notification goes")
        XCTAssertEqual(center.planned[id]?.components, DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 30))
    }

    func testMarkAsDoneFromTheNotification() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let note = todo("Call Mom", remind: "2026-11-25T09:30", in: context)
        let later = todo("Later", remind: "2026-11-27T09:30", in: context)
        try context.save()
        let scheduler = scheduler(center, context)
        await scheduler.refresh()
        XCTAssertEqual(center.planned.count, 1)
        let id = TodoReminders.identifier(note.id)
        center.shown = [id]
        await scheduler.handle(action: TodoReminders.doneAction, identifier: id)
        XCTAssertTrue(note.isDone)
        XCTAssertTrue(center.shown.isEmpty)
        XCTAssertEqual(Set(center.planned.keys), [TodoReminders.identifier(later.id)])

        // A repeating one moves on: due next week, reminder with it, planned again.
        let weekly = todo("Standup", remind: "2026-11-25T09:00", in: context)
        weekly.todoRepeat = .weekly
        try context.save()
        await scheduler.handle(action: TodoReminders.doneAction, identifier: TodoReminders.identifier(weekly.id))
        XCTAssertFalse(weekly.isDone)
        XCTAssertEqual(weekly.mark(.remind), "2026-12-02T09:00")
        XCTAssertNotNil(center.planned[TodoReminders.identifier(weekly.id)])

        // A tap opens the entry.
        await scheduler.handle(action: UNNotificationDefaultActionIdentifier, identifier: TodoReminders.identifier(later.id))
        XCTAssertEqual(EntryLinkRouter.take(), later.id)
    }

    // MARK: Summer time

    func testSummerTime() throws {
        let context = try TestStore.context()
        // Berlin moves from 2:00 to 3:00 on 28 March 2027, and back on 31 October 2027.
        now = at(2027, 3, 20, 10, 0)
        let skipped = todo("At 2:30", remind: "2027-03-28T02:30", in: context)
        let before = todo("Saturday", remind: "2027-03-27T15:00", in: context)
        let after = todo("Sunday", remind: "2027-03-28T15:00", in: context)
        let plans = TodoReminders.plans(for: [skipped, before, after], now: now, calendar: calendar)
        let byTitle = Dictionary(uniqueKeysWithValues: plans.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["At 2:30"]?.components.hour, 3, "an hour that does not exist rings at the next one")
        XCTAssertEqual(byTitle["Sunday"]?.components, DateComponents(year: 2027, month: 3, day: 28, hour: 15, minute: 0))
        XCTAssertEqual(byTitle["Sunday"]!.fireDate.timeIntervalSince(byTitle["Saturday"]!.fireDate), 23 * 3600,
                       "the same wall clock time, a day of 23 hours")
        // The same time in another zone: floating.
        var tokyo = calendar
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(TodoReminders.plans(for: [after], now: now, calendar: tokyo).first?.components.hour, 15)
    }

    // MARK: Switch and permission

    func testSwitchOffKeepsTheTimes() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        let note = todo("Call Mom", remind: "2026-11-26T15:00", in: context)
        try context.save()
        await scheduler(center, context).refresh()
        XCTAssertEqual(center.planned.count, 1)
        await scheduler(center, context, enabled: false).refresh()
        XCTAssertTrue(center.planned.isEmpty, "off: nothing planned")
        XCTAssertEqual(note.mark(.remind), "2026-11-26T15:00", "the time stays stored")
    }

    func testPermissionIsAskedOnceAndDeniedKeepsTheReminder() async throws {
        let context = try TestStore.context()
        let center = FakeNotificationCenter()
        center.state = .notDetermined
        center.answer = false
        let note = todo("Call Mom", remind: nil, in: context)
        try context.save()
        let scheduler = scheduler(center, context)
        await scheduler.refresh()
        XCTAssertEqual(center.asks, 0, "never asked by planning alone (launch)")
        Todos.setReminder(TodoReminder(day: "2026-11-26", hour: 15, minute: 0), note, in: context)
        await scheduler.reminderWasSet().value
        XCTAssertEqual(center.asks, 1)
        XCTAssertEqual(scheduler.permission, .denied)
        XCTAssertTrue(center.planned.isEmpty)
        XCTAssertEqual(note.mark(.remind), "2026-11-26T15:00", "denied: the reminder stays stored")
        await scheduler.reminderWasSet().value
        XCTAssertEqual(center.asks, 1, "asked only once")

        // Allowed later in Settings: planned at the next pass.
        center.state = .allowed
        await scheduler.refresh()
        XCTAssertEqual(center.planned.count, 1)
    }

    func testTestRunsNeverAsk() async {
        XCTAssertTrue(TodoReminderScheduler.isTestRun)
        XCTAssertTrue(TodoReminderScheduler.shared.center is InertTodoNotificationCenter)
        let permission = await TodoReminderScheduler.shared.center.permission()
        XCTAssertEqual(permission, .allowed)
    }

    // MARK: Words elsewhere

    func testChatAndExportNameTheTime() throws {
        let context = try TestStore.context()
        let note = todo("Call Mom", remind: "2026-11-26T15:00", in: context)
        XCTAssertTrue(ChatRetrieval.todoLine(note).contains("due 26 November 2026, reminder at 15:00"), ChatRetrieval.todoLine(note))
        XCTAssertTrue(note.exportText.contains("[ ] To-do, due 26 November 2026, reminder at 15:00"), note.exportText)
        let plain = todo("Call Dad", remind: nil, in: context)
        plain.todoDueDay = "2026-11-26"
        XCTAssertFalse(ChatRetrieval.todoLine(plain).contains("reminder"))
        XCTAssertEqual(EntryMeta.values(for: note, context: EntryContext()).first { $0.kind == .due }?.symbol, "bell")
    }
}
