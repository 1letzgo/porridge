import XCTest
@testable import Porridge

/// Today's cards and closing parts (`TodayPlan`, `TodaySettings`, `Undoable.moveDue`): "From Yesterday" in the morning,
/// "Still Open Today" from two hours before "Day Ends At", Hide for the day and "Captured Today"; nothing done is named.
@MainActor
final class TodayCardsTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Monday, 30 November 2026.
    private func monday(_ hour: Int, _ minute: Int = 0) -> Date { date(2026, 11, 30, hour, minute) }

    /// Made long before the days of these tests, so it is no one's "Captured".
    private let longAgo = Date(timeIntervalSince1970: 1_700_000_000)

    private func todo(_ title: String, due: String? = "2026-11-30", remind: String? = nil) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.todoState = .open
        note.todoDueDay = due
        note.createdAt = longAgo
        if let remind { note.setMark(.remind, remind) }
        return note
    }

    private func note(_ title: String, at created: Date) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.createdAt = created
        return note
    }

    private func plan(_ notes: [Note], _ appointments: [CalendarAppointment] = [], day: Date? = nil, now: Date,
                      cards: TodaySettings? = TodaySettings(), linked: [String: [Note]] = [:], showsAllCaptured: Bool = false) -> TodayPlan {
        TodayPlan.build(notes: notes, appointments: appointments, status: .granted, day: berlin.startOfDay(for: day ?? now), now: now,
                        calendar: berlin, linked: { linked[$0.title] ?? [] }, cards: cards, showsAllCaptured: showsAllCaptured)
    }

    // MARK: Evening

    func testTheEveningCardBeginsTwoHoursBeforeTheDayEnds() {
        let agenda = todo("Agenda")
        let before = plan([agenda], now: monday(19, 59))
        XCTAssertNil(before.card)
        XCTAssertEqual(before.todos.map(\.title), ["Agenda"])
        for now in [monday(20), monday(23, 59)] {
            let evening = plan([agenda], now: now)
            XCTAssertEqual(evening.card?.kind, .evening)
            XCTAssertEqual(evening.card?.title, "Still Open Today")
            XCTAssertEqual(evening.card?.notes.map(\.title), ["Agenda"])
            XCTAssertTrue(evening.todos.isEmpty, "the card takes To-dos' place")
        }
        // Past midnight the to-do is yesterday's: the morning card has it.
        let night = plan([agenda], now: date(2026, 12, 1, 0, 0))
        XCTAssertEqual(night.card?.kind, .leftover)
        XCTAssertEqual(night.card?.title, "From Yesterday")
        // An earlier end of the day moves the window; a time out of range counts as its nearest end.
        XCTAssertEqual(plan([agenda], now: monday(16), cards: TodaySettings(dayEndsAt: 18 * 60)).card?.kind, .evening)
        XCTAssertNil(plan([agenda], now: monday(15, 59), cards: TodaySettings(dayEndsAt: 18 * 60)).card)
        XCTAssertNil(plan([agenda], now: monday(21, 29), cards: TodaySettings(dayEndsAt: 26 * 60)).card)
        XCTAssertEqual(plan([agenda], now: monday(21, 30), cards: TodaySettings(dayEndsAt: 26 * 60)).card?.kind, .evening)
    }

    func testTheEveningCardTakesTheTodosWhoseTimeHasPassed() {
        let photos = todo("Photos", remind: "2026-11-30T17:00")
        let late = todo("Late call", remind: "2026-11-30T21:00")
        let agenda = todo("Agenda")
        let old = todo("Plumber", due: "2026-11-29")
        let result = plan([agenda, late, photos, old], now: monday(20, 15))
        XCTAssertEqual(result.card?.notes.map(\.title), ["Photos", "Plumber", "Agenda"], "the passed times first, then To-dos'")
        XCTAssertTrue(result.timeline.contains { $0.id == "todo-" + late.id.uuidString }, "a time still ahead stays in the timeline")
        XCTAssertFalse(result.timeline.contains { $0.id == "todo-" + photos.id.uuidString })
        XCTAssertEqual(result.card?.mainKey(now: monday(20, 15), calendar: berlin), "2026-12-01")
        XCTAssertEqual(result.card?.otherChoices, [.thisWeekend, .nextWeek])
    }

    func testEveningReviewOffKeepsTheTodos() {
        let agenda = todo("Agenda")
        let old = todo("Plumber", due: "2026-11-29")
        let result = plan([agenda, old], now: monday(20, 15), cards: TodaySettings(eveningReview: false))
        XCTAssertNil(result.card, "no evening card, and the morning card ended with the evening")
        XCTAssertEqual(Set(result.todos.map(\.title)), ["Agenda", "Plumber"])
    }

    // MARK: Morning

    func testTheMorningCardHasTheLateTodosOfToday() {
        let yesterday = todo("Plumber", due: "2026-11-29")
        let today = todo("Agenda")
        let morning = plan([today, yesterday], now: monday(8, 12))
        XCTAssertEqual(morning.card?.kind, .leftover)
        XCTAssertEqual(morning.card?.title, "From Yesterday")
        XCTAssertEqual(morning.card?.notes.map(\.title), ["Plumber"])
        XCTAssertEqual(morning.todos.map(\.title), ["Agenda"], "the late one is not twice")
        XCTAssertEqual(morning.card?.mainKey(now: monday(8, 12), calendar: berlin), "2026-11-30")
        XCTAssertEqual(morning.card?.otherChoices, [.tomorrow, .thisWeekend, .nextWeek])
        // One from before yesterday: "Still Open from Earlier".
        let earlier = plan([yesterday, todo("Tiler", due: "2026-11-26")], now: monday(9))
        XCTAssertEqual(earlier.card?.title, "Still Open from Earlier")
        XCTAssertEqual(earlier.card?.notes.count, 2)
        // Only today: not on another day, and not without late to-dos or without the cards.
        XCTAssertNil(plan([yesterday], day: date(2026, 11, 29, 0), now: monday(9)).card)
        XCTAssertNil(plan([yesterday], day: date(2026, 12, 1, 0), now: monday(9)).card)
        XCTAssertNil(plan([today], now: monday(9)).card)
        XCTAssertNil(plan([yesterday], now: monday(9), cards: nil).card)
    }

    func testHideHoldsForThatDayOnly() {
        let yesterday = todo("Plumber", due: "2026-11-29")
        let hidden = plan([yesterday], now: monday(9), cards: TodaySettings(hiddenLeftover: "2026-11-30"))
        XCTAssertNil(hidden.card)
        XCTAssertEqual(hidden.todos.map(\.title), ["Plumber"], "hidden, the late one is red under To-dos")
        // The next morning it is back.
        XCTAssertEqual(plan([yesterday], now: date(2026, 12, 1, 9), cards: TodaySettings(hiddenLeftover: "2026-11-30")).card?.kind, .leftover)
        // The evening card hidden: To-dos again, and still no morning card in the evening.
        let evening = plan([todo("Agenda"), yesterday], now: monday(20, 30), cards: TodaySettings(hiddenEvening: "2026-11-30"))
        XCTAssertNil(evening.card)
        XCTAssertEqual(evening.todos.count, 2)
        XCTAssertEqual(plan([todo("Agenda")], now: date(2026, 12, 1, 20, 30), cards: TodaySettings(hiddenEvening: "2026-11-30")).card?.kind, .evening,
                       "the next evening it is back, with what is still open by then")
    }

    // MARK: Done and Captured

    /// What was done that day counts for the week strip's ring (`TodayPlan.doneCount`) and stands under "Done Today"
    /// (owner, 2026-12-01: "Erledigte todo sollen auch angezeigt werden, aber in Done Today"): the done to-dos and the
    /// rounds done of repeating ones, newest first, each day its own; a day with only something done is not empty.
    func testDoneTodayListsDoneTodosAndRoundsOfTheDay() {
        let done = todo("Done")
        done.todoState = .done
        done.todoDoneAt = monday(9)
        let doneYesterday = todo("Old")
        doneYesterday.todoState = .done
        doneYesterday.todoDoneAt = date(2026, 11, 29, 18)
        let repeating = todo("Water plants")
        repeating.logDoneRound(monday(7))
        repeating.logDoneRound(monday(19))
        repeating.logDoneRound(date(2026, 11, 29, 7))
        let deleted = todo("Gone")
        deleted.todoState = .done
        deleted.todoDoneAt = monday(10)
        deleted.deletedAt = monday(11)
        let notes = [done, doneYesterday, repeating, deleted]
        func onDay(_ day: Date) -> (Date) -> Bool {
            let start = berlin.startOfDay(for: day)
            let end = berlin.date(byAdding: .day, value: 1, to: start)!
            return { $0 >= start && $0 < end }
        }
        XCTAssertEqual(TodayPlan.doneCount(notes, on: onDay(monday(20))), 3)
        XCTAssertEqual(TodayPlan.doneCount(notes, on: onDay(date(2026, 11, 29, 12))), 2, "a past day counts its own")
        let today = plan(notes, now: monday(20), cards: nil)
        XCTAssertEqual(today.done.map { $0.note.title + ($0.isRound ? " round" : "") }, ["Water plants round", "Done", "Water plants round"],
                       "newest first, a deleted one left out, yesterday's not")
        XCTAssertEqual(today.todos.map(\.title), ["Water plants"], "the repeating to-do is open again for its next round")
        let yesterday = plan(notes, day: date(2026, 11, 29, 0), now: monday(20), cards: nil)
        XCTAssertEqual(yesterday.done.map(\.note.title), ["Old", "Water plants"], "a past day lists its own")
        XCTAssertFalse(plan([done], now: monday(20)).isEmpty, "a day with only something done is not empty")
        XCTAssertEqual(plan([done], now: monday(20)).done.map(\.note.title), ["Done"])
        XCTAssertTrue(plan([done], day: date(2026, 12, 1, 0), now: monday(20)).isEmpty, "another day without anything is empty")
    }

    func testCapturedIsWhatCameInAndIsNotShownAlready() {
        let idea = note("Idea", at: monday(9))
        let link = note("Link", at: monday(10))
        let minutes = note("Minutes", at: monday(10, 5))
        let todoOfToday = todo("Agenda")
        todoOfToday.createdAt = monday(11)
        let done = todo("Done now")
        done.createdAt = monday(12)
        done.todoState = .done
        done.todoDoneAt = monday(12)
        let deleted = note("Deleted", at: monday(13))
        deleted.deletedAt = monday(14)
        let older = note("Older", at: date(2026, 11, 29, 22))
        let sync = CalendarAppointment(id: "Sync", title: "Sync", start: monday(10), end: monday(10, 30), isAllDay: false, calendarName: "Test")
        let notes = [idea, link, minutes, todoOfToday, done, deleted, older]
        let result = plan(notes, [sync], now: monday(15), linked: ["Sync": [minutes]])
        XCTAssertEqual(result.captured.map(\.title), ["Link", "Idea"], "newest first, nothing twice, no done to-do")
        XCTAssertEqual(result.capturedTotal, 2)
        // Under an appointment long over it is still not captured.
        let evening = plan(notes, [sync, CalendarAppointment(id: "Early", title: "Early", start: monday(8), end: monday(8, 15), isAllDay: false, calendarName: "Test")],
                           now: monday(20), linked: ["Sync": [minutes]])
        XCTAssertFalse(evening.captured.contains { $0.title == "Minutes" })
        // Five, then all.
        let many = (0..<7).map { note("N\($0)", at: monday(9, $0)) }
        let limited = plan(many, now: monday(15))
        XCTAssertEqual(limited.captured.map(\.title), ["N6", "N5", "N4", "N3", "N2"])
        XCTAssertEqual(limited.capturedTotal, 7)
        XCTAssertEqual(plan(many, now: monday(15), showsAllCaptured: true).captured.count, 7)
        // A past day has its own; a day to come none.
        XCTAssertEqual(plan([older], day: date(2026, 11, 29, 0), now: monday(15)).captured.map(\.title), ["Older"])
        XCTAssertTrue(plan(many, day: date(2026, 12, 1, 0), now: monday(15)).captured.isEmpty)
    }

    // MARK: Moving

    func testMovingTheCardsTodosWithOneUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let now = Date()
        let today = Todos.dueKey(now)
        let yesterday = Todos.dueKey(TodayDay.step(now, by: -1))
        let a = todo("A", due: yesterday, remind: yesterday + "T09:30")
        let b = todo("B", due: "2026-11-20")
        // Monthly on the 20th: moved by hand, it repeats from its new day.
        b.todoRepeat = TodoRepeat(unit: .month, anchorDay: 20)
        [a, b].forEach(context.insert)
        try context.save()

        Undoable.moveDue(today, [a, b], in: context, now: now, toast: toast)
        XCTAssertEqual(a.todoDueDay, today)
        XCTAssertEqual(a.todoReminder?.day, today, "the reminder moves along at its time")
        XCTAssertEqual(a.todoReminder?.hour, 9)
        XCTAssertEqual(b.todoDueDay, today)
        let todayDay = try XCTUnwrap(TodoRepeat.Day(today))
        XCTAssertEqual(b.todoRepeat?.effectiveAnchor(for: todayDay), todayDay.day, "the new day is the repeat's anchor")
        XCTAssertEqual(toast.current?.message, "Moved 2 to-dos to today")
        toast.undo()
        XCTAssertEqual(a.todoDueDay, yesterday)
        XCTAssertEqual(a.todoReminder?.day, yesterday)
        XCTAssertEqual(b.todoDueDay, "2026-11-20")

        // One alone still gets its toast.
        let tomorrow = Todos.dueKey(TodayDay.step(now, by: 1))
        Undoable.moveDue(tomorrow, [a], in: context, now: now, toast: toast)
        XCTAssertEqual(toast.current?.message, "Due Tomorrow")
    }

    func testMoveMessages() {
        let now = monday(20)
        let locale = Locale(identifier: "en_GB")
        XCTAssertEqual(TodayPlan.moveMessage("2026-11-30", count: 2, now: now, calendar: berlin, locale: locale), "Moved 2 to-dos to today")
        XCTAssertEqual(TodayPlan.moveMessage("2026-12-01", count: 3, now: now, calendar: berlin, locale: locale), "Moved 3 to-dos to tomorrow")
        XCTAssertEqual(TodayPlan.moveMessage("2026-12-03", count: 2, now: now, calendar: berlin, locale: locale), "Moved 2 to-dos to Thu 3 Dec")
        XCTAssertEqual(TodayPlan.moveMessage("2026-12-03", count: 1, now: now, calendar: berlin, locale: locale), "Due Thu 3 Dec")
        XCTAssertEqual(TodayPlan.moveMessage("2026-11-30", count: 1, now: now, calendar: berlin, locale: locale), "Due Today")
    }

    // MARK: Settings and the hint

    func testSettingsAreKeptOnTheDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TodayCardsTests"))
        defaults.removePersistentDomain(forName: "TodayCardsTests")
        defer { defaults.removePersistentDomain(forName: "TodayCardsTests") }
        XCTAssertEqual(TodaySettings.load(defaults), TodaySettings(), "22:00 and Evening Review on by default")
        TodaySettings.setDayEndsAt(17 * 60, defaults: defaults)
        XCTAssertEqual(TodaySettings.load(defaults).dayEndsAt, 18 * 60)
        TodaySettings.setDayEndsAt(23 * 60 + 30, defaults: defaults)
        XCTAssertEqual(TodaySettings.load(defaults).dayEndsAt, 23 * 60 + 30)
        TodaySettings.setEveningReview(false, defaults: defaults)
        XCTAssertFalse(TodaySettings.load(defaults).eveningReview)
        TodaySettings.hide(.leftover, on: "2026-11-30", defaults: defaults)
        let loaded = TodaySettings.load(defaults)
        XCTAssertTrue(loaded.isHidden(.leftover, on: "2026-11-30"))
        XCTAssertFalse(loaded.isHidden(.leftover, on: "2026-12-01"))
        XCTAssertFalse(loaded.isHidden(.evening, on: "2026-11-30"))
        XCTAssertEqual(TodaySettings.dayEndChoices.first, 18 * 60)
        XCTAssertEqual(TodaySettings.dayEndChoices.last, 23 * 60 + 30)
        XCTAssertEqual(TodaySettings.dayEndChoices.count, 12)
    }

    func testTheLateHintGivesWayToTheMorningCard() {
        let late = DailyHint(kind: .overdue, message: "1 to-do is overdue", systemImage: "calendar")
        let inbox = DailyHint(kind: .inbox, message: "12 entries in the Inbox", systemImage: "tray")
        let yesterday = todo("Plumber", due: "2026-11-29")
        let morning = plan([yesterday], now: monday(9))
        XCTAssertNil(morning.shows(late))
        XCTAssertEqual(morning.shows(inbox), inbox)
        XCTAssertEqual(plan([yesterday], now: monday(9), cards: TodaySettings(hiddenLeftover: "2026-11-30")).shows(late), late)
    }
}
