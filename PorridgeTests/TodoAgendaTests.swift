import XCTest
@testable import Porridge

/// The To-dos page as an agenda (woday stage 4): its blocks by due day (`Todos.agenda`), their words, the order in a
/// block, and the menu's Show (`TodoBowlFilter`).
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

    private func agenda(_ notes: [Note], now: String, sorting: TodoSorting = .dueDate, includesDone: Bool = false) -> [Todos.AgendaBlock] {
        Todos.agenda(notes, sorting: sorting, includesDone: includesDone, now: at(now), calendar: berlin, locale: english)
    }

    private func titles(_ blocks: [Todos.AgendaBlock]) -> [String] {
        blocks.map { "\($0.title): " + $0.notes.map(\.title).joined(separator: ", ") }
    }

    // MARK: Blocks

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
        // Sort By Title within the day (numbers as the Finder sorts them).
        XCTAssertEqual(titles(agenda([plain, high, late, early], now: "2026-11-30 08:00", sorting: .title)), ["Today: at 9, at 15, high, plain"])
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

    func testSearchKeepsBlocksWithMatchesOnly() {
        let blocks = agenda([todo("Buy milk", due: "2026-11-30"), todo("Call Paul", due: "2026-12-01")], now: "2026-11-30 09:00")
        let found = TodoSearch.filter(blocks: blocks, query: "milk")
        XCTAssertEqual(titles(found), ["Today: Buy milk"])
        XCTAssertEqual(TodoSearch.filter(blocks: blocks, query: "  ").count, 2)
    }

    // MARK: Show

    func testShowInboxOneBowlAndAll() {
        let kitchen = NoteFolder(name: "Kitchen Renovation")
        let garden = NoteFolder(name: "Garden")
        let names = [Projects.key(kitchen): kitchen.name, Projects.key(garden): garden.name]
        let inKitchen = todo("tiler", due: "2026-11-29", bowls: [Projects.key(kitchen)])
        let inGarden = todo("olive", due: "2026-12-02", bowls: [Projects.key(garden)])
        let inInbox = todo("drill", due: "2026-12-01")
        // Its bowl is gone: it counts as Inbox, as in Group By Bowl.
        let orphan = todo("orphan", bowls: ["GONE"])
        let all = [inKitchen, inGarden, inInbox, orphan]
        let now = at("2026-11-30 09:00")

        let everything = Todos.folder(all, bowlNames: names, now: now, calendar: berlin)
        XCTAssertEqual(everything.shown, 4)
        let inbox = Todos.folder(all, bowlNames: names, show: .inbox, now: now, calendar: berlin)
        XCTAssertEqual(inbox.agenda?.flatMap(\.notes).map(\.title), ["drill", "orphan"])
        XCTAssertEqual(inbox.open, 4)
        XCTAssertEqual(inbox.shown, 2)
        let one = Todos.folder(all, bowlNames: names, show: .bowl(Projects.key(kitchen)), now: now, calendar: berlin)
        XCTAssertEqual(one.agenda?.map(\.title), ["Overdue"])
        XCTAssertEqual(one.overdue, 1)
        // Show narrows the other groupings too.
        XCTAssertEqual(Todos.folder(all, grouping: .bowl, bowlNames: names, show: .bowl(Projects.key(garden)), now: now, calendar: berlin)
            .groups.map(\.title), ["Garden"])
        XCTAssertNil(Todos.folder(all, grouping: .priority, bowlNames: names, now: now, calendar: berlin).agenda)
        // A bowl without an open to-do: nothing shown, though the page is not empty.
        let empty = NoteFolder(name: "Empty")
        let none = Todos.folder(all, bowlNames: names, show: .bowl(Projects.key(empty)), now: now, calendar: berlin)
        XCTAssertEqual(none.shown, 0)
        XCTAssertFalse(none.isEmpty)
    }

    func testShowFallsBackForAGoneOrArchivedBowl() {
        let kitchen = NoteFolder(name: "Kitchen Renovation")
        let old = NoteFolder(name: "Old")
        old.archivedAt = Date()
        let chosen = TodoBowlFilter.bowl(Projects.key(kitchen))
        XCTAssertEqual(chosen.resolved(among: [kitchen, old]), chosen)
        XCTAssertEqual(chosen.resolved(among: [old]), .all)
        XCTAssertEqual(TodoBowlFilter.bowl(Projects.key(old)).resolved(among: [kitchen, old]), .all)
        XCTAssertEqual(TodoBowlFilter.inbox.resolved(among: []), .inbox)
        XCTAssertEqual(chosen.name(among: [kitchen]), "Kitchen Renovation")
        XCTAssertEqual(TodoBowlFilter.inbox.name(among: []), "Inbox")
        XCTAssertNil(TodoBowlFilter.all.name(among: [kitchen]))
    }

    func testShowOffersNoArchivedBowlPinnedFirst() {
        let b = NoteFolder(name: "b bowl"), a = NoteFolder(name: "A bowl"), pinned = NoteFolder(name: "Pinned"), old = NoteFolder(name: "Old")
        pinned.isPinned = true
        old.archivedAt = Date()
        let offered = TodoBowlFilter.offered([b, old, pinned, a])
        XCTAssertEqual(offered.pinned.map(\.name), ["Pinned"])
        XCTAssertEqual(offered.others.map(\.name), ["A bowl", "b bowl"])
    }

    func testShowIsKeptOnThisDevice() {
        let defaults = UserDefaults.standard
        let old = defaults.string(forKey: TodoBowlFilter.key)
        defer { defaults.set(old, forKey: TodoBowlFilter.key) }
        defaults.removeObject(forKey: TodoBowlFilter.key)
        XCTAssertEqual(TodoBowlFilter.current, .all)
        TodoBowlFilter.current = .bowl("ABC")
        XCTAssertEqual(defaults.string(forKey: "todosShowBowl"), "bowl:ABC")
        XCTAssertEqual(TodoBowlFilter.current, .bowl("ABC"))
        TodoBowlFilter.current = .inbox
        XCTAssertEqual(TodoBowlFilter.current, .inbox)
        defaults.set("nonsense", forKey: TodoBowlFilter.key)
        XCTAssertEqual(TodoBowlFilter.current, .all)
        defaults.set("bowl:", forKey: TodoBowlFilter.key)
        XCTAssertEqual(TodoBowlFilter.current, .all)
    }
}
