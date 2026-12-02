import SwiftData
import XCTest
@testable import Porridge

/// The priority of to-dos (`TodoPriority`, the mark `@priority`), their order (`Todos.dueOrder`), its words in the
/// chat, the export and the widget's copy. Fixed clock and zone (Berlin).
@MainActor
final class TodoPriorityTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    /// Wednesday, 25 November 2026, 10:00 in Berlin.
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10))!

    private func todo(_ title: String, due: String? = nil, remind: String? = nil, priority: TodoPriority? = nil,
                      in context: ModelContext) -> Note {
        let note = EntryFixtures.todo(title, due: due, in: context)
        note.setMark(.remind, remind)
        note.todoPriority = priority
        return note
    }

    private func titles(_ notes: [Note]) -> [String] { notes.map(\.title) }

    // MARK: The mark

    func testPriorityIsAMarkOfTheToDo() throws {
        let context = try TestStore.context()
        let note = todo("Pay rent", in: context)
        XCTAssertNil(note.todoPriority)
        XCTAssertNil(note.todoSuggestionsRaw, "no priority, no mark")

        note.todoPriority = .high
        XCTAssertEqual(note.mark(.priority), "high")
        XCTAssertEqual(note.todoPriority, .high)
        note.setMark(.repeatRule, "week:1")
        note.todoPriority = .low
        XCTAssertEqual(note.mark(.priority), "low")
        XCTAssertEqual(note.mark(.repeatRule), "week:1", "the other marks stay")

        // Anything else stored counts as none.
        note.setMark(.priority, "urgent")
        XCTAssertNil(note.todoPriority)

        // Taken away: the field is as before.
        note.setMark(.repeatRule, nil)
        note.todoPriority = .medium
        note.todoPriority = nil
        XCTAssertNil(note.todoSuggestionsRaw)

        // Only a to-do has one; turned back into a note it loses it (to-do only), a done one keeps it.
        note.todoPriority = .high
        Todos.setDone(true, note, in: context)
        XCTAssertEqual(note.todoPriority, .high, "a done to-do keeps its priority")
        Todos.setTodo(false, note, in: context)
        XCTAssertNil(note.mark(.priority), "a note again loses it")
        XCTAssertTrue(TodoMark.priority.isTodoOnly)
        XCTAssertTrue(TodoMark.known.contains(.priority))
    }

    func testSetPriorityAndUndoForSeveral() throws {
        let context = try TestStore.context()
        let a = todo("A", priority: .low, in: context)
        let b = todo("B", in: context)
        let plain = EntryFixtures.note("A note", in: context)

        // One alone: no toast.
        let toast = UndoToast()
        Undoable.priority(.high, [a], in: context, toast: toast)
        XCTAssertEqual(a.todoPriority, .high)
        XCTAssertNil(toast.current)

        // Several: one toast, Undo puts back each one's own; a note is left alone.
        Undoable.priority(.medium, [a, b, plain], in: context, toast: toast)
        XCTAssertEqual(toast.current?.message, "Priority set for 2 to-dos")
        XCTAssertEqual([a.todoPriority, b.todoPriority], [.medium, .medium])
        XCTAssertNil(plain.mark(.priority))
        toast.undo()
        XCTAssertEqual(a.todoPriority, .high)
        XCTAssertNil(b.todoPriority)

        Undoable.priority(nil, [a, b], in: context, toast: toast)
        XCTAssertEqual(toast.current?.message, "Priority cleared for 2 to-dos")
        XCTAssertNil(a.todoPriority)
        toast.undo()
        XCTAssertEqual(a.todoPriority, .high)

        // Setting the same changes nothing.
        let before = a.updatedAt
        Todos.setPriority(.high, a, in: context)
        XCTAssertEqual(a.updatedAt, before)
    }

    // MARK: Order

    func testOrderIsDayThenTimeThenPriority() throws {
        let context = try TestStore.context()
        let plain = todo("plain today", due: "2026-11-25", in: context)
        let high = todo("high today", due: "2026-11-25", priority: .high, in: context)
        let at15 = todo("15:00 today", due: "2026-11-25", remind: "2026-11-25T15:00", in: context)
        let at9 = todo("9:00 today low", due: "2026-11-25", remind: "2026-11-25T09:00", priority: .low, in: context)
        let medium = todo("medium today", due: "2026-11-25", priority: .medium, in: context)
        let tomorrowHigh = todo("high tomorrow", due: "2026-11-26", priority: .high, in: context)
        let late = todo("late", due: "2026-11-20", in: context)
        let undated = todo("undated", in: context)
        let undatedHigh = todo("undated high", priority: .high, in: context)
        let done = todo("done", due: "2026-11-01", priority: .high, in: context)
        done.todoState = .done

        let sorted = Todos.byDue([plain, high, at15, at9, medium, tomorrowHigh, late, undated, undatedHigh, done])
        XCTAssertEqual(titles(sorted), [
            "late", "9:00 today low", "15:00 today", "high today", "medium today", "plain today",
            "high tomorrow", "undated high", "undated", "done",
        ])

        // Today's group shows the same order.
        let today = Todos.dueGroups([plain, high, at15, at9, medium], now: now, calendar: calendar).first
        XCTAssertEqual(today?.title, "Today")
        XCTAssertEqual(titles(today?.notes ?? []), ["9:00 today low", "15:00 today", "high today", "medium today", "plain today"])

        // Equal ones keep the order they came in.
        let x = todo("x", due: "2026-11-25", priority: .low, in: context)
        let y = todo("y", due: "2026-11-25", priority: .low, in: context)
        XCTAssertEqual(titles(Todos.byDue([y, x])), ["y", "x"])
    }

    // MARK: Words elsewhere

    func testChatExportIndexAndDetails() throws {
        let context = try TestStore.context()
        let note = todo("Pay rent", due: "2037-01-15", priority: .high, in: context)
        XCTAssertTrue(ChatRetrieval.todoLine(note).contains("due 15 January 2037, high priority: Pay rent"), ChatRetrieval.todoLine(note))
        XCTAssertTrue(note.exportText.contains("[ ] To-do, due 15 January 2037, high priority"), note.exportText)
        let plain = todo("Water plants", in: context)
        XCTAssertFalse(ChatRetrieval.todoLine(plain).contains("priority"))
        XCTAssertFalse(plain.exportText.contains("priority"))

        // The index cuts a to-do again when its priority changes; one without stays as it was.
        let hash = note.indexHash
        note.todoPriority = .low
        XCTAssertNotEqual(note.indexHash, hash)
        let plainHash = plain.indexHash
        plain.setMark(.repeatRule, nil)
        XCTAssertEqual(plain.indexHash, plainHash)

        // The head's value and Details' row.
        let value = EntryMeta.values(for: note, context: EntryContext()).first { $0.kind == .priority }
        XCTAssertEqual(value?.text, "Low Priority")
        XCTAssertNil(EntryMeta.values(for: plain, context: EntryContext()).first { $0.kind == .priority })

        // Row marks and VoiceOver.
        XCTAssertEqual(TodoPriority.ordered.map(\.marks), ["!!!", "!!", "!"])
        XCTAssertEqual(TodoPriority.high.accessibilityLabel, "High priority")
    }

    func testWidgetCarriesPriorityAndReminderAndReadsOldCopies() throws {
        let context = try TestStore.context()
        let today = Todos.dueKey(Date())
        let note = todo("Pay rent", due: today, remind: today + "T15:00", priority: .medium, in: context)
        let snapshot = WidgetSync.snapshot([note], isReadOnly: { _ in false })
        let row = try XCTUnwrap(snapshot.todos.first)
        XCTAssertEqual(row.priority, "medium")
        XCTAssertEqual(row.priorityMarks, "!!")
        XCTAssertEqual(row.remind, today + "T15:00")
        XCTAssertEqual(row.reminderTime(locale: Locale(identifier: "de_DE")), "15:00")
        var tomorrow = row
        tomorrow.remind = Todos.dueKey(Date().addingTimeInterval(86_400 * 2)) + "T15:00"
        XCTAssertNil(tomorrow.reminderTime(), "the time only on its day")

        // Round trip, and a copy written by the version before (without the new keys) still reads.
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: data), snapshot)
        let old = #"{"generatedAt":0,"inboxCount":0,"inbox":[],"openTodoCount":1,"todos":[{"id":"A","title":"Old","due":"2026-11-25","isRepeating":false,"isReadOnly":false}]}"#
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.todos.first?.title, "Old")
        XCTAssertNil(decoded.todos.first?.priority)
        XCTAssertNil(decoded.todos.first?.priorityMarks)
        XCTAssertNil(decoded.todos.first?.reminderTime())
    }
}
