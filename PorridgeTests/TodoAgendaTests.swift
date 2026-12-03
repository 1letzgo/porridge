import XCTest
@testable import Porridge

/// A bowl's To-dos as an agenda (woday stage 4; until 2026-12-02 also the To-dos page): its blocks by due day
/// (`Todos.agenda`), their words, the order in a block.
@MainActor
final class TodoAgendaTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }

    private let english = Locale(identifier: "en_GB")

    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = berlin
        formatter.timeZone = berlin.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func todo(_ title: String, due: String? = nil, done: Bool = false, remind: String? = nil, priority: TodoPriority? = nil,
                      bowls: [String] = []) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.todoState = done ? .done : .open
        note.todoDueDay = due
        note.projectIDs = bowls
        if let remind { note.setMark(.remind, remind) }
        if let priority { note.todoPriority = priority }
        return note
    }

    private func agenda(_ notes: [Note], now: String, includesDone: Bool = false) -> [Todos.AgendaBlock] {
        Todos.agenda(notes, includesDone: includesDone, now: at(now), calendar: berlin, locale: english)
    }

    private func titles(_ blocks: [Todos.AgendaBlock]) -> [String] {
        blocks.map { "\($0.title): " + $0.notes.map(\.title).joined(separator: ", ") }
    }

    // MARK: Blocks

    /// The blocks' identifiers are the English titles, whatever language the blocks are shown in.
    func testIdentifiersAreEnglish() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))!
        let notes = [todo("late", due: "2026-11-29"), todo("today", due: "2026-11-30"), todo("tomorrow", due: "2026-12-01"),
                     todo("wednesday", due: "2026-12-02"), todo("later", due: "2027-01-15"), todo("undated"), todo("done", done: true)]
        let blocks = Todos.agenda(notes, includesDone: true, now: now, calendar: .current, locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(blocks.map(\.fixedTitle), ["Overdue", "Today", "Tomorrow", "Wed", "Later", "No Date", "Done"])
        XCTAssertEqual(blocks[3].title, "Mi")
    }

    func testBlocksFromOverdueToNoDate() {
        let notes = [
            todo("undated"), todo("cleared", due: "none"), todo("in January", due: "2027-01-15"), todo("in eight days", due: "2026-12-08"),
            todo("in seven days", due: "2026-12-07"), todo("wednesday", due: "2026-12-02"), todo("tomorrow", due: "2026-12-01"),
            todo("today", due: "2026-11-30"), todo("yesterday", due: "2026-11-29"), todo("saturday", due: "2026-11-28"),
        ]
        let blocks = agenda(notes, now: "2026-11-30 09:41")
        XCTAssertEqual(titles(blocks), [
            "Overdue: saturday, yesterday", "Today: today", "Tomorrow: tomorrow", "Wed: wednesday", "Mon: in seven days",
            "Later: in eight days, in January", "No Date: undated, cleared",
        ])
        XCTAssertEqual(blocks.map(\.detail), ["2", "Mon 30", "Tue 1", "2 Dec", "7 Dec", "2", "2"])
        XCTAssertEqual(blocks.map(\.heading), ["Overdue", "Today", "Tomorrow", "Wed 2 Dec", "Mon 7 Dec", "Later", "No Date"])
        XCTAssertEqual(blocks.map(\.kind).first, .overdue)
        XCTAssertEqual(blocks[3].kind, .day(berlin.date(from: DateComponents(year: 2026, month: 12, day: 2))!))
        // The column's colors and the footer's due day: red Overdue, green Today; the day only in Overdue and Later.
        XCTAssertEqual(blocks.map(\.isLate), [true, false, false, false, false, false, false])
        XCTAssertEqual(blocks.map(\.isToday), [false, true, false, false, false, false, false])
        XCTAssertEqual(blocks.map(\.showsDueDay), [true, false, false, false, false, true, false])
        // VoiceOver hears the day whole, with the count.
        XCTAssertTrue(blocks[3].accessibilityLabel.hasPrefix("Wednesday"), blocks[3].accessibilityLabel)
        XCTAssertTrue(blocks[3].accessibilityLabel.contains("December"))
        XCTAssertTrue(blocks[3].accessibilityLabel.hasSuffix(", 1 to-do"))
        XCTAssertTrue(blocks[1].accessibilityLabel.hasPrefix("Today, Monday"), blocks[1].accessibilityLabel)
        XCTAssertEqual(blocks[0].accessibilityLabel, "Overdue, 2 to-dos")
        XCTAssertEqual(blocks.last?.accessibilityLabel, "No Due Date, 2 to-dos")
        // Ids stay apart, so the list keeps each block.
        XCTAssertEqual(Set(blocks.map(\.id)).count, blocks.count)
    }

    func testEmptyBlocksAreLeftOutAndNothingIsEmpty() {
        XCTAssertTrue(agenda([], now: "2026-11-30 09:41").isEmpty)
        XCTAssertEqual(titles(agenda([todo("friday", due: "2026-12-04")], now: "2026-11-30 09:41")), ["Fri: friday"])
    }

    func testMidnightMovesEveryDayOn() {
        let notes = [todo("monday", due: "2026-11-30"), todo("tuesday", due: "2026-12-01"), todo("next tuesday", due: "2026-12-08"),
                     todo("next wednesday", due: "2026-12-09")]
        XCTAssertEqual(titles(agenda(notes, now: "2026-11-30 23:59")),
                       ["Today: monday", "Tomorrow: tuesday", "Later: next tuesday, next wednesday"])
        XCTAssertEqual(titles(agenda(notes, now: "2026-12-01 00:00")),
                       ["Overdue: monday", "Today: tuesday", "Tue: next tuesday", "Later: next wednesday"])
    }

    func testDaylightSavingDaysCountAsOneDay() {
        // 29 March 2026 has 23 hours in Berlin, 25 October 2026 has 25.
        let spring = [todo("sunday", due: "2026-03-29"), todo("a week on", due: "2026-04-04"), todo("eight days on", due: "2026-04-05")]
        XCTAssertEqual(titles(agenda(spring, now: "2026-03-28 12:00")), ["Tomorrow: sunday", "Sat: a week on", "Later: eight days on"])
        XCTAssertEqual(titles(agenda([todo("monday", due: "2026-03-30")], now: "2026-03-29 23:30")), ["Tomorrow: monday"])
        let autumn = [todo("sunday", due: "2026-10-25"), todo("a week on", due: "2026-10-31"), todo("eight days on", due: "2026-11-01")]
        XCTAssertEqual(titles(agenda(autumn, now: "2026-10-24 23:30")), ["Tomorrow: sunday", "Sat: a week on", "Later: eight days on"])
        XCTAssertEqual(titles(agenda([todo("monday", due: "2026-10-26")], now: "2026-10-25 23:30")), ["Tomorrow: monday"])
    }

    func testRepeatingTodoIsOnlyOnItsNextDay() {
        let water = todo("water the olive tree", due: "2026-12-02")
        water.todoRepeat = .weekly
        let blocks = agenda([water], now: "2026-11-30 09:41")
        XCTAssertEqual(titles(blocks), ["Wed: water the olive tree"])
        XCTAssertEqual(blocks.flatMap(\.notes).count, 1)
    }

    // MARK: Order in a block

    func testOrderInADayByReminderThenPriority() {
        let plain = todo("plain", due: "2026-11-30")
        let high = todo("high", due: "2026-11-30", priority: .high)
        let late = todo("at 15", due: "2026-11-30", remind: "2026-11-30T15:00")
        let early = todo("at 9", due: "2026-11-30", remind: "2026-11-30T09:00")
        XCTAssertEqual(titles(agenda([plain, high, late, early], now: "2026-11-30 08:00")), ["Today: at 9, at 15, high, plain"])
        // Overdue: the earliest day first, whatever came first.
        let older = todo("older", due: "2026-11-01"), newer = todo("newer", due: "2026-11-29")
        XCTAssertEqual(titles(agenda([newer, older], now: "2026-11-30 08:00")), ["Overdue: older, newer"])
    }

    func testDoneOnlyForABowlLastAndNewestFirst() {
        let open = todo("open", due: "2026-11-30")
        let doneEarlier = todo("done earlier", done: true)
        doneEarlier.todoDoneAt = at("2026-11-28 10:00")
        let doneLater = todo("done later", due: "2026-11-30", done: true)
        doneLater.todoDoneAt = at("2026-11-30 08:00")
        let deleted = todo("deleted", due: "2026-11-30")
        deleted.deletedAt = at("2026-11-30 08:00")
        let note = Note()
        note.title = "a note"
        XCTAssertEqual(titles(agenda([doneEarlier, open, doneLater, deleted, note], now: "2026-11-30 09:00")), ["Today: open"])
        let bowl = agenda([doneEarlier, open, doneLater, deleted, note], now: "2026-11-30 09:00", includesDone: true)
        XCTAssertEqual(titles(bowl), ["Today: open", "Done: done later, done earlier"])
        XCTAssertEqual(bowl.last?.kind, .done)
        XCTAssertEqual(bowl.last?.detail, "2")
    }
}
