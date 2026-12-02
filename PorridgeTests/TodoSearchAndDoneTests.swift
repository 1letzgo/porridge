import SwiftData
import XCTest
@testable import Porridge

/// The to-dos' search (`TodoSearch`, the Shortcuts' to-do query), what was done (`Todos.logbookEntries`, Today's
/// "Done Today") and opening a done one again (`Undoable.notDone`). The Logbook page went with the To-dos page
/// (2026-12-02).
@MainActor
final class TodoSearchAndDoneTests: XCTestCase {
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

    // MARK: Done

    func testDoneEntriesAreNewestFirstWithoutOpenDeletedOrNotes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = at("2026-11-28 10:00", calendar)
        let morning = done("This morning", at: at("2026-11-28 07:00", calendar))
        let justNow = done("Just now", at: at("2026-11-28 09:59", calendar))
        let lastYear = done("Last year", at: at("2025-12-31 23:00", calendar))
        let open = todo("Still open")
        let deleted = done("Deleted", at: at("2026-11-28 08:00", calendar))
        deleted.deletedAt = now
        let note = Note()
        note.title = "A note"
        let entries = Todos.logbookEntries([morning, open, lastYear, deleted, note, justNow])
        XCTAssertEqual(entries.map(\.note.title), ["Just now", "This morning", "Last year"], "not the open one, not the deleted one, not a note")
    }

    func testMarkAsNotDoneBringsItBackWithUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let doneAt = Date(timeIntervalSince1970: 1_795_000_000)
        let note = done("Send the offer", at: doneAt)
        note.text = "- [x] write it\n- [x] send it"
        context.insert(note)
        try context.save()
        XCTAssertEqual(Todos.logbookEntries([note]).count, 1)
        XCTAssertTrue(Todos.agenda([note]).isEmpty)

        Undoable.notDone([note], in: context, toast: toast)
        XCTAssertFalse(note.isDone)
        XCTAssertNil(note.todoDoneAt)
        XCTAssertEqual(note.text, "- [x] write it\n- [x] send it", "unticking leaves the subtasks as they are")
        XCTAssertEqual(toast.current?.message, "Not done: “Send the offer”")
        XCTAssertTrue(Todos.logbookEntries([note]).isEmpty, "it is no longer done")
        XCTAssertEqual(Todos.agenda([note]).flatMap(\.notes).map(\.title), ["Send the offer"], "and open again")

        toast.undo()
        XCTAssertTrue(note.isDone)
        XCTAssertEqual(note.todoDoneAt, doneAt, "back on its own day")
        XCTAssertEqual(Todos.logbookEntries([note]).count, 1)

        // The row's box in Today's "Done Today" (`ticksLeaveList`) goes the same way; an open one is no matter of it.
        let other = UndoToast()
        Undoable.notDone([todo("Open")], in: context, toast: other)
        XCTAssertNil(other.current, "nothing to open again: no toast")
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
