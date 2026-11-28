import SwiftData
import XCTest
@testable import Porridge

/// The To-dos page's search (`TodoSearch`) and its Logbook of the done to-dos (`Todos.logbookGroups`, `Undoable.notDone`).
@MainActor
final class TodoLogbookTests: XCTestCase {
    // MARK: Search

    func testSearchFindsTitleAndSubtasks() {
        let tyres = todo("Change the tyres", text: "- [ ] book the garage\n- [x] buy new ones")
        let oil = todo("Prüfe Ölstand")
        let call = todo("Call Anna", text: "Some words about tyres in the text, not in a subtask")
        let all = [tyres, oil, call]

        XCTAssertEqual(TodoSearch.filter(all, query: "tyres").map(\.title), ["Change the tyres"], "the text outside subtasks does not count")
        XCTAssertEqual(TodoSearch.filter(all, query: "garage").map(\.title), ["Change the tyres"], "an open subtask")
        XCTAssertEqual(TodoSearch.filter(all, query: "NEW ones").map(\.title), ["Change the tyres"], "a ticked subtask, any case")
        XCTAssertEqual(TodoSearch.filter(all, query: "  ").count, 3, "nothing typed: every one")
        XCTAssertEqual(TodoSearch.filter(all, query: "").count, 3)
    }

    func testSearchIgnoresDiacriticsAndCase() {
        let oil = todo("Prüfe Ölstand")
        XCTAssertTrue(TodoSearch.matches(oil, words: TodoSearch.words("pruefe")) == false, "no transliteration, only marks")
        XCTAssertTrue(TodoSearch.matches(oil, words: TodoSearch.words("prufe olstand")))
        XCTAssertTrue(TodoSearch.matches(oil, words: TodoSearch.words("ÖLSTAND")))
        XCTAssertTrue(TodoSearch.matches(todo("Cafe"), words: TodoSearch.words("café")), "both ways")
    }

    func testEveryWordMustOccur() {
        let tyres = todo("Change the tyres", text: "- [ ] book the garage")
        let garage = todo("Clean the garage")
        let found = TodoSearch.filter([tyres, garage], query: "garage tyres")
        XCTAssertEqual(found.map(\.title), ["Change the tyres"], "one word in the title, one in a subtask")
        XCTAssertEqual(TodoSearch.filter([tyres, garage], query: "garage").count, 2)
        XCTAssertTrue(TodoSearch.filter([tyres, garage], query: "garage bicycle").isEmpty)
    }

    func testGroupsStayAndEmptyOnesFallAway() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = at("2026-11-28 10:00", calendar)
        let late = todo("Pay the invoice", due: "2026-11-01")
        let today = todo("Water the plants", due: "2026-11-28")
        let soon = todo("Pay the rent", due: "2026-12-01")
        let undated = todo("Read the book")
        let groups = Todos.dueGroups([late, today, soon, undated], now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.title), ["Overdue", "Today", "Upcoming", "No Due Date"])

        let paying = TodoSearch.filter(groups: groups, query: "pay")
        XCTAssertEqual(paying.map(\.title), ["Overdue", "Upcoming"])
        XCTAssertEqual(paying.flatMap(\.notes).map(\.title), ["Pay the invoice", "Pay the rent"])
        XCTAssertTrue(TodoSearch.filter(groups: groups, query: "nothing like it").isEmpty, "no match: no group (the page says No To-dos Found)")
        XCTAssertEqual(TodoSearch.filter(groups: groups, query: "").map(\.title), groups.map(\.title))
    }

    // MARK: Logbook

    func testLogbookGroupsByTheDayDoneNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let locale = Locale(identifier: "en_GB")
        let now = at("2026-11-28 10:00", calendar) // a Saturday
        let morning = done("This morning", at: at("2026-11-28 07:00", calendar))
        let justNow = done("Just now", at: at("2026-11-28 09:59", calendar))
        let lateYesterday = done("Late yesterday", at: at("2026-11-27 23:30", calendar))
        let threeDays = done("Three days ago", at: at("2026-11-25 12:00", calendar))
        let thirtyDays = done("Thirty days ago", at: at("2026-10-29 12:00", calendar))
        let lastYear = done("Last year", at: at("2025-12-31 23:00", calendar))
        let open = todo("Still open")
        let deleted = done("Deleted", at: at("2026-11-28 08:00", calendar))
        deleted.deletedAt = now
        let note = Note()
        note.title = "A note"

        let book = Todos.logbookGroups(
            [thirtyDays, morning, open, lastYear, lateYesterday, deleted, note, threeDays, justNow],
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(book.groups.map(\.title), ["Today", "Yesterday", "Wednesday", "29 October", "31 December 2025"])
        XCTAssertEqual(book.groups[0].notes.map(\.title), ["Just now", "This morning"], "newest first within the day")
        XCTAssertEqual(book.groups.flatMap(\.notes).map(\.title),
                       ["Just now", "This morning", "Late yesterday", "Three days ago", "Thirty days ago", "Last year"],
                       "not the open one, not the deleted one, not a note")
        XCTAssertEqual(book.total, 6)
        XCTAssertFalse(book.hasMore)
    }

    func testLogbookTitlesAcrossTheYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let locale = Locale(identifier: "en_GB")
        let now = at("2027-01-02 00:30", calendar) // a Saturday, just after midnight
        func title(_ text: String) -> String { Todos.logbookTitle(at(text, calendar), now: now, calendar: calendar, locale: locale) }
        XCTAssertEqual(title("2027-01-02 00:10"), "Today")
        XCTAssertEqual(title("2027-01-01 23:59"), "Yesterday")
        XCTAssertEqual(title("2026-12-31 23:59"), "Thursday", "the last year's day, two days back: a weekday")
        XCTAssertEqual(title("2026-12-27 12:00"), "Sunday", "six days back")
        XCTAssertEqual(title("2026-12-26 12:00"), "26 December 2026", "seven days back: the date, with the year")
        XCTAssertEqual(title("2026-12-03 12:00"), "3 December 2026", "thirty days back, last year")
        let summer = at("2027-06-15 12:00", calendar)
        XCTAssertEqual(Todos.logbookTitle(at("2027-05-16 12:00", calendar), now: summer, calendar: calendar, locale: locale), "16 May",
                       "thirty days back, this year: no year")
    }

    func testLogbookShowsTheFirstAndMore() {
        let base = Date(timeIntervalSince1970: 1_795_000_000)
        let notes = (0..<5).map { done("Done \($0)", at: base.addingTimeInterval(Double(-$0) * 60)) }
        let first = Todos.logbookGroups(notes, limit: 3, now: base)
        XCTAssertEqual(first.shown, 3)
        XCTAssertEqual(first.total, 5)
        XCTAssertTrue(first.hasMore)
        XCTAssertEqual(first.groups.flatMap(\.notes).map(\.title), ["Done 0", "Done 1", "Done 2"])
        XCTAssertFalse(Todos.logbookGroups(notes, limit: 3 + Todos.logbookPage, now: base).hasMore)
        XCTAssertEqual(Todos.logbookPage, 200)
    }

    func testMarkAsNotDoneBringsItBackWithUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let doneAt = Date(timeIntervalSince1970: 1_795_000_000)
        let note = done("Send the offer", at: doneAt)
        note.text = "- [x] write it\n- [x] send it"
        context.insert(note)
        try context.save()
        XCTAssertEqual(Todos.logbookGroups([note]).total, 1)
        XCTAssertTrue(Todos.folder([note]).isEmpty)

        Undoable.notDone([note], in: context, toast: toast)
        XCTAssertFalse(note.isDone)
        XCTAssertNil(note.todoDoneAt)
        XCTAssertEqual(note.text, "- [x] write it\n- [x] send it", "unticking leaves the subtasks as they are")
        XCTAssertEqual(toast.current?.message, "Not done: “Send the offer”")
        XCTAssertTrue(Todos.logbookGroups([note]).isEmpty, "it leaves the Logbook")
        XCTAssertEqual(Todos.folder([note]).groups.flatMap(\.notes).map(\.title), ["Send the offer"], "and is on the To-dos page again")

        toast.undo()
        XCTAssertTrue(note.isDone)
        XCTAssertEqual(note.todoDoneAt, doneAt, "back on its own day")
        XCTAssertEqual(Todos.logbookGroups([note]).total, 1)

        // The row's box in the Logbook (`ticksLeaveList`) goes the same way; an open one is no matter of it.
        let other = UndoToast()
        Undoable.notDone([todo("Open")], in: context, toast: other)
        XCTAssertNil(other.current, "nothing to open again: no toast")
    }

    func testTheLogbookIsAPageOfTheTodosStack() {
        XCTAssertEqual(ListPage.logbook.place, .todos)
        XCTAssertNil(Place(root: .logbook), "no place of its own")
        let place = TabBarPlace.of(page: .logbook, entryInFront: false, showsToday: true, meeting: nil, chatHasConversation: false)
        XCTAssertEqual(place, .page)
        XCTAssertEqual(TabBarAction.for(TabBarSituation(place: place)), .add, "the round button is \"+\" there")
    }

    // MARK: Helpers

    private func todo(_ title: String, text: String = "", due: String? = nil) -> Note {
        let note = Note()
        note.title = title
        note.text = text
        note.todoState = .open
        note.todoDueDay = due
        return note
    }

    private func done(_ title: String, at date: Date) -> Note {
        let note = todo(title)
        note.todoState = .done
        note.todoDoneAt = date
        return note
    }

    private func at(_ text: String, _ calendar: Calendar) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }
}
