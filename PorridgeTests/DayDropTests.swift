import XCTest
@testable import Porridge

/// Dragging onto a day (woday stage 5, `DayDrop`): only to-dos take a day (E1, no Later), each target's result, the
/// reminder and the repeat moving along, one undo toast, several at once and the bowls shared to view only.
@MainActor
final class DayDropTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Monday, 30 November 2026, 10:00.
    private var now: Date { berlin.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10))! }

    override func tearDown() {
        BowlSharing.shared.debugReadOnly = nil
        super.tearDown()
    }

    private func todo(_ title: String, due: String? = nil, remind: String? = nil, done: Bool = false) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.todoState = done ? .done : .open
        note.todoDueDay = due
        if let remind { note.setMark(.remind, remind) }
        return note
    }

    private func note(_ title: String) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        return note
    }

    // MARK: Targets

    func testAgendaBlocksAndTheirTargets() {
        XCTAssertNil(DayDrop.target(for: .overdue, now: now, calendar: berlin), "Overdue takes nothing")
        XCTAssertNil(DayDrop.target(for: .done, now: now, calendar: berlin), "a bowl's Done takes nothing")
        XCTAssertEqual(DayDrop.target(for: .today, now: now, calendar: berlin), .day("2026-11-30"))
        XCTAssertEqual(DayDrop.target(for: .tomorrow, now: now, calendar: berlin), .day("2026-12-01"))
        let thursday = berlin.date(from: DateComponents(year: 2026, month: 12, day: 3))!
        XCTAssertEqual(DayDrop.target(for: .day(thursday), now: now, calendar: berlin), .day("2026-12-03"))
        XCTAssertEqual(DayDrop.target(for: .later, now: now, calendar: berlin), .later("2026-12-08"), "the first day after the week")
        XCTAssertEqual(DayDrop.target(for: .none, now: now, calendar: berlin), .noDate)
    }

    func testOnlyTodosGetADay() {
        let link = note("Best induction hobs 2026")
        link.source = .link
        let plain = note("Standup thoughts")
        let plan = DayDrop.plan([link, plain], on: .day("2026-12-03"), now: now, calendar: berlin)
        XCTAssertFalse(plan.accepts)
        XCTAssertEqual(plan.refused.count, 2)
        XCTAssertEqual(plan.hint, "Only to-dos get a day")
    }

    func testMixedDragTakesTheTodosOnlyAndNeverMakesATodo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let a = todo("Water the olive tree", due: "2026-12-01")
        let plain = note("Ideas for the offsite dinner")
        [a, plain].forEach(context.insert)
        try context.save()
        let plan = DayDrop.plan([a, plain], on: .day("2026-12-03"), now: now, calendar: berlin)
        XCTAssertTrue(plan.accepts)
        XCTAssertNil(plan.hint, "something moves: no hint")
        XCTAssertTrue(DayDrop.perform([a, plain], on: .day("2026-12-03"), in: context, now: now, calendar: berlin, toast: toast))
        XCTAssertEqual(a.todoDueDay, "2026-12-03")
        XCTAssertFalse(plain.isTodo, "a note never becomes a to-do")
        XCTAssertNil(plain.todoDueDay)
    }

    func testDoneAndSameDayAreNotTaken() {
        let done = todo("Return the drill", due: "2026-11-28", done: true)
        let same = todo("Send agenda", due: "2026-12-03")
        let plan = DayDrop.plan([done, same], on: .day("2026-12-03"), now: now, calendar: berlin)
        XCTAssertFalse(plan.accepts, "nothing would change: no highlight")
        XCTAssertEqual(plan.unchanged.count, 2)
        XCTAssertNil(plan.hint)
    }

    // MARK: Results

    func testDropOnADayMovesTheReminderAndTheRepeatWithOneUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let a = todo("Call plumber", due: "2026-11-27", remind: "2026-11-27T09:30")
        let b = todo("Upload receipts", due: "2026-11-20")
        b.todoRepeat = TodoRepeat(unit: .month, anchorDay: 20)
        [a, b].forEach(context.insert)
        try context.save()

        XCTAssertTrue(DayDrop.perform([a, b], on: .day("2026-12-03"), in: context, now: now, calendar: berlin, toast: toast))
        XCTAssertEqual(a.todoDueDay, "2026-12-03")
        XCTAssertEqual(a.todoReminder?.day, "2026-12-03", "the reminder moves along at its time")
        XCTAssertEqual(a.todoReminder?.hour, 9)
        XCTAssertEqual(b.todoDueDay, "2026-12-03")
        let day = try XCTUnwrap(TodoRepeat.Day("2026-12-03"))
        XCTAssertEqual(b.todoRepeat?.effectiveAnchor(for: day), day.day, "the new day is the repeat's anchor")
        XCTAssertNotNil(toast.current)
        toast.undo()
        XCTAssertEqual(a.todoDueDay, "2026-11-27")
        XCTAssertEqual(a.todoReminder?.day, "2026-11-27")
        XCTAssertEqual(b.todoDueDay, "2026-11-20")
    }

    func testDropOnTodayFromOverdue() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let late = todo("Pay the invoice", due: "2026-11-25")
        context.insert(late)
        try context.save()
        let target = try XCTUnwrap(DayDrop.target(for: .today, now: now, calendar: berlin))
        XCTAssertTrue(DayDrop.perform([late], on: target, in: context, now: now, calendar: berlin, toast: toast))
        XCTAssertEqual(late.todoDueDay, "2026-11-30")
    }

    func testDropOnNoDateTakesTheDayAndTheReminderAway() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let a = todo("Ask Jonas", due: "2026-12-02", remind: "2026-12-02T08:00")
        context.insert(a)
        try context.save()
        XCTAssertTrue(DayDrop.perform([a], on: .noDate, in: context, now: now, calendar: berlin, toast: toast))
        XCTAssertNil(a.todoDue)
        XCTAssertNil(a.todoReminder, "no reminder without a due day")
        XCTAssertEqual(toast.current?.message, "No Due Date")
        toast.undo()
        XCTAssertEqual(a.todoDue, "2026-12-02")
        XCTAssertEqual(a.todoReminder?.day, "2026-12-02")
        // Already without a day: nothing to take.
        let none = todo("Venue quote")
        XCTAssertFalse(DayDrop.plan([none], on: .noDate, now: now, calendar: berlin).accepts)
    }

    func testDropOnLaterKeepsALaterDayAndMovesTheOthers() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let far = todo("Renew passport", due: "2027-01-15")
        let soon = todo("Book the bus", due: "2026-12-01")
        [far, soon].forEach(context.insert)
        try context.save()
        let target = try XCTUnwrap(DayDrop.target(for: .later, now: now, calendar: berlin))
        let plan = DayDrop.plan([far, soon], on: target, now: now, calendar: berlin)
        XCTAssertEqual(plan.todos.map(\.title), ["Book the bus"])
        XCTAssertEqual(plan.unchanged.map(\.title), ["Renew passport"])
        DayDrop.perform([far, soon], on: target, in: context, now: now, calendar: berlin, toast: toast)
        XCTAssertEqual(far.todoDueDay, "2027-01-15", "a later day stays")
        XCTAssertEqual(soon.todoDueDay, "2026-12-08")
        // The day after the week is in Later.
        let blocks = Todos.agenda([soon], now: now, calendar: berlin)
        XCTAssertEqual(blocks.map(\.kind), [.later])
    }

    func testSeveralWithOneToast() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let a = todo("A", due: "2026-11-30")
        let b = todo("B")
        [a, b].forEach(context.insert)
        try context.save()
        DayDrop.perform([a, b], on: .day("2026-12-01"), in: context, now: now, calendar: berlin, toast: toast)
        XCTAssertEqual(toast.current?.message, "Moved 2 to-dos to tomorrow")
        toast.undo()
        XCTAssertEqual(a.todoDueDay, "2026-11-30")
        XCTAssertNil(b.todoDue)
    }

    func testViewOnlyBowlStays() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let bowl = UUID().uuidString
        let shared = todo("Shared one", due: "2026-12-01")
        shared.projectIDs = [bowl]
        let mine = todo("Mine", due: "2026-12-01")
        [shared, mine].forEach(context.insert)
        try context.save()
        BowlSharing.shared.debugReadOnly = bowl
        XCTAssertFalse(DayDrop.plan([shared], on: .day("2026-12-03"), now: now, calendar: berlin).accepts)
        DayDrop.perform([shared, mine], on: .day("2026-12-03"), in: context, now: now, calendar: berlin, toast: toast)
        XCTAssertEqual(shared.todoDueDay, "2026-12-01", "view only: it stays")
        XCTAssertEqual(mine.todoDueDay, "2026-12-03")
    }

    // MARK: The agenda while dragging

    func testEmptyDaysStandWhileDragging() {
        let a = todo("Return the drill", due: "2026-12-01")
        let plain = Todos.agenda([a], now: now, calendar: berlin)
        XCTAssertEqual(plain.map(\.kind), [.tomorrow])
        let dragging = Todos.agenda([a], emptyDays: true, now: now, calendar: berlin)
        XCTAssertEqual(dragging.count, Todos.agendaDays + 2, "today to today + 7, and No Date")
        XCTAssertEqual(dragging.first?.kind, .today)
        XCTAssertTrue(dragging.first?.notes.isEmpty ?? false)
        XCTAssertEqual(dragging[1].notes.map(\.title), ["Return the drill"])
        XCTAssertEqual(dragging.last?.kind, Todos.AgendaBlock.Kind.none)
    }
}
