import SwiftData
import XCTest
@testable import Porridge

/// The marks of an entry (`TodoMarks`): reserved "@" keys in `todoSuggestionsRaw`, string values only, everything
/// else kept; and the quick due day "This Weekend" with due days for several to-dos at once.
@MainActor
final class TodoMarksTests: XCTestCase {
    private let later = TodoMark("@later", todoOnly: true)
    private let lasting = TodoMark("@lasting", todoOnly: false)

    // MARK: Marks

    func testSetReadAndRemoveKeepEverythingElse() {
        let start = #"{"@future":"x","@number":3,"send the offer":"taken"}"#
        let set = TodoMarks.setting(later, to: "soon", in: start)
        XCTAssertEqual(TodoMarks.value(later, in: set), "soon")
        XCTAssertEqual(set, #"{"@future":"x","@later":"soon","@number":3,"send the offer":"taken"}"#,
                       "unknown keys, a value that is no string and the suggestions' states stay")
        XCTAssertEqual(TodoSuggestions.states(TodoMarks.setting(later, to: "soon", in: #"{"a b":"taken"}"#))["a b"], "taken")

        let removed = TodoMarks.setting(later, to: nil, in: set)
        XCTAssertEqual(removed, #"{"@future":"x","@number":3,"send the offer":"taken"}"#)
        XCTAssertNil(TodoMarks.value(later, in: removed))
        // Empty counts as nothing.
        XCTAssertEqual(TodoMarks.setting(later, to: "", in: set), removed)
    }

    func testOnlyStringsAndNilWhenNothingIsLeft() {
        XCTAssertNil(TodoMarks.value(later, in: #"{"@later":7}"#), "a value that is no string is no value")
        XCTAssertNil(TodoMarks.value(later, in: "not json"))
        XCTAssertNil(TodoMarks.value(later, in: nil))

        let one = TodoMarks.setting(later, to: "soon", in: nil)
        XCTAssertEqual(one, #"{"@later":"soon"}"#)
        XCTAssertNil(TodoMarks.setting(later, to: nil, in: one), "back to nothing, as before")
        // Taking away what is not there changes nothing: "{}" (suggestions offered) stays "{}", nil stays nil.
        XCTAssertEqual(TodoMarks.setting(later, to: nil, in: "{}"), "{}")
        XCTAssertNil(TodoMarks.setting(later, to: nil, in: nil))
        // The same value again writes nothing.
        let raw = #"{"z":"taken", "@later":"soon"}"#
        XCTAssertEqual(TodoMarks.setting(later, to: "soon", in: raw), raw)
    }

    func testTheRepeatRuleIsAMark() {
        let note = Note()
        note.todoSuggestionsRaw = #"{"@repeat":"month:1:31"}"#
        XCTAssertEqual(note.todoRepeat, TodoRepeat(unit: .month, anchorDay: 31), "stored rules read as before")
        XCTAssertEqual(note.mark(.repeatRule), "month:1:31")
        note.setMark(.repeatRule, TodoRepeat.weekly.raw)
        XCTAssertEqual(note.todoRepeat, .weekly)
        XCTAssertTrue(TodoMark.known.contains(.repeatRule))
        XCTAssertTrue(TodoMark.repeatRule.isTodoOnly)
    }

    func testTurningBackClearsOnlyTheTodosOwnMarks() throws {
        let context = try TestStore.context()
        let note = Note()
        note.todoState = .open
        context.insert(note)
        note.todoRepeat = .daily
        note.setMark(lasting, "kept")
        note.todoSuggestionsRaw = TodoMarks.setting(TodoMark(ReminderLegacy.fromKey, todoOnly: false), to: "ABC", in: note.todoSuggestionsRaw)
        Todos.setTodo(false, note, in: context)
        XCTAssertNil(note.todoRepeat)
        XCTAssertEqual(note.mark(lasting), "kept")
        XCTAssertEqual(TodoSuggestions.states(note.todoSuggestionsRaw)[ReminderLegacy.fromKey], "ABC", "where it came from stays")
        XCTAssertNil(TodoSuggestions.states(note.todoSuggestionsRaw)[TodoRepeat.storageKey])

        // Only a repeat rule: nothing is left.
        let plain = Note()
        plain.todoState = .open
        context.insert(plain)
        plain.todoRepeat = .weekly
        Todos.setTodo(false, plain, in: context)
        XCTAssertNil(plain.todoSuggestionsRaw)
    }

    // MARK: This Weekend

    func testThisWeekendIsTheComingSaturday() {
        for firstWeekday in [1, 2] {
            let calendar = calendar(firstWeekday: firstWeekday)
            func weekend(_ text: String) -> String { Todos.dueKey(for: .thisWeekend, now: at(text, calendar), calendar: calendar) }
            XCTAssertEqual(weekend("2026-11-23 08:00"), "2026-11-28", "Monday")
            XCTAssertEqual(weekend("2026-11-27 23:59"), "2026-11-28", "Friday night")
            XCTAssertEqual(weekend("2026-11-28 00:00"), "2026-12-05", "Saturday: the next week's")
            XCTAssertEqual(weekend("2026-11-29 12:00"), "2026-12-05", "Sunday: the next week's")
            // Across a month and a year.
            XCTAssertEqual(weekend("2026-12-30 09:00"), "2027-01-02", "Wednesday before New Year")
            XCTAssertEqual(weekend("2027-01-31 09:00"), "2027-02-06", "Sunday at a month's end")
            XCTAssertEqual(weekend("2028-02-26 09:00"), "2028-03-04", "Saturday before a leap day")
        }
        // Across the changes of summer time (Berlin: 28 March 2027, 25 October 2026).
        let calendar = calendar(firstWeekday: 2)
        XCTAssertEqual(Todos.dueKey(for: .thisWeekend, now: at("2027-03-28 00:30", calendar), calendar: calendar), "2027-04-03")
        XCTAssertEqual(Todos.dueKey(for: .thisWeekend, now: at("2026-10-24 23:30", calendar), calendar: calendar), "2026-10-31")
        XCTAssertEqual(Todos.daysToWeekend(from: at("2026-11-29 12:00", calendar), calendar: calendar), 6)
        XCTAssertEqual(Todos.DueChoice.allCases, [.today, .tomorrow, .thisWeekend, .nextWeek], "between Tomorrow and Next Week")
    }

    // MARK: Several at once

    func testDueForSeveralOffersOneUndo() throws {
        let context = try TestStore.context()
        let toast = UndoToast()
        let a = todo("A", due: "2026-11-20"), b = todo("B", due: nil), note = Note()
        [a, b, note].forEach(context.insert)
        try context.save()

        Undoable.due("2026-12-05", [a, b, note], in: context, toast: toast)
        XCTAssertEqual(a.todoDueDay, "2026-12-05")
        XCTAssertEqual(b.todoDueDay, "2026-12-05")
        XCTAssertNil(note.todoDueDay, "a note that is no to-do keeps none")
        XCTAssertEqual(toast.current?.message, "Due date set for 2 to-dos")
        toast.undo()
        XCTAssertEqual(a.todoDueDay, "2026-11-20", "each gets its own day back")
        XCTAssertNil(b.todoDueDay)

        Undoable.due(nil, [a, b], in: context, toast: toast)
        XCTAssertNil(a.todoDue)
        XCTAssertEqual(toast.current?.message, "Due date cleared for 2 to-dos")

        // One alone: as from its chip, no toast.
        let quiet = UndoToast()
        Undoable.due("2026-12-01", [a], in: context, toast: quiet)
        XCTAssertEqual(a.todoDueDay, "2026-12-01")
        XCTAssertNil(quiet.current)
    }

    // MARK: Helpers

    private func todo(_ title: String, due: String?) -> Note {
        let note = Note()
        note.title = title
        note.todoState = .open
        note.todoDueDay = due
        return note
    }

    private func calendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = firstWeekday
        return calendar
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
