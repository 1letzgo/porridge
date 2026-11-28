import SwiftData
import XCTest
@testable import Porridge

/// Part T7 (owner, 2026-11-28, "todo auch mit mehr Funktionen"): "Add To-do" for Shortcuts and Siri (`TodoShortcut`,
/// `Todos.add`), the rounds of repeating to-dos in the Logbook (`TodoDoneLog`, `@doneLog`) and the ring of the box
/// (`Todos.Progress.fraction`).
@MainActor
final class TodoShortcutTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_US")

    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    /// The narrow space the system puts before "PM" as a plain one.
    private func spaced(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

    private func plan(_ request: TodoShortcut.Request, now: String = "2026-11-28 10:00") -> TodoShortcut.Plan? {
        TodoShortcut.plan(request, now: at(now), calendar: calendar, locale: locale)
    }

    // MARK: Add To-do

    func testTheTitleIsReadForADayWithoutADueDate() throws {
        let found = try XCTUnwrap(plan(.init(title: "Call Mom tomorrow 3pm")))
        XCTAssertEqual(found.title, "Call Mom")
        XCTAssertEqual(found.dueDay, "2026-11-29")
        XCTAssertEqual(found.remind, "2026-11-29T15:00")
        XCTAssertEqual(spaced(TodoShortcut.confirmation(found, now: at("2026-11-28 10:00"), calendar: calendar, locale: locale)),
                       "Added “Call Mom”, due Tomorrow at 3:00 PM.")

        let plain = try XCTUnwrap(plan(.init(title: "  Buy milk\n")))
        XCTAssertEqual(plain.title, "Buy milk")
        XCTAssertNil(plain.dueDay)
        XCTAssertNil(plain.remind)
        XCTAssertEqual(TodoShortcut.confirmation(plain), "Added “Buy milk” to your inbox.")
        XCTAssertEqual(plan(.init(title: "Read 1984"))?.title, "Read 1984", "the parser's careful rules hold")
        XCTAssertNil(plan(.init(title: " \n ")), "nothing to add")
        XCTAssertEqual(plan(.init(title: "Two\nlines"))?.title, "Two lines")
    }

    func testADueDateWithAndWithoutATime() throws {
        // A date picked without a time comes at midnight: a due day, no reminder; the title is kept as it is.
        let day = try XCTUnwrap(plan(.init(title: "Pay rent tomorrow", due: at("2026-12-01 00:00"))))
        XCTAssertEqual(day.title, "Pay rent tomorrow", "a Due Date given: the title is not read")
        XCTAssertEqual(day.dueDay, "2026-12-01")
        XCTAssertNil(day.remind)

        let timed = try XCTUnwrap(plan(.init(title: "Dentist", due: at("2026-12-01 09:30"))))
        XCTAssertEqual(timed.dueDay, "2026-12-01")
        XCTAssertEqual(timed.remind, "2026-12-01T09:30")
        XCTAssertEqual(spaced(TodoShortcut.confirmation(timed, now: at("2026-11-28 10:00"), calendar: calendar, locale: locale)),
                       "Added “Dentist”, due Tue at 9:30 AM.")
    }

    func testSubtasksFromNotesAndAList() {
        XCTAssertEqual(TodoShortcut.text(notes: "Bring the receipts.", subtasks: []), "Bring the receipts.", "prose stays text")
        XCTAssertEqual(TodoShortcut.text(notes: "- Milk\n* Eggs\n• Bread\n1. Butter\n2) Jam\n☑ Salt\n- [x] Flour\n  - Oat milk", subtasks: []),
                       "- [ ] Milk\n- [ ] Eggs\n- [ ] Bread\n- [ ] Butter\n- [ ] Jam\n- [x] Salt\n- [x] Flour\n  - [ ] Oat milk")
        XCTAssertEqual(TodoShortcut.text(notes: "Shop:\n- Milk\n-5 degrees\n- ", subtasks: []),
                       "Shop:\n- [ ] Milk\n-5 degrees\n-", "no bullet without a space, no empty subtask")
        XCTAssertEqual(TodoShortcut.text(notes: "```\n- code\n```", subtasks: []), "```\n- code\n```", "code blocks stay")
        XCTAssertEqual(TodoShortcut.text(notes: nil, subtasks: ["Milk", " ", "- Eggs", "Bread\nButter"]),
                       "- [ ] Milk\n- [ ] Eggs\n- [ ] Bread\n- [ ] Butter", "a list: each item a subtask")
        XCTAssertEqual(TodoShortcut.text(notes: "For Sunday.", subtasks: ["Milk"]), "For Sunday.\n\n- [ ] Milk")
        XCTAssertEqual(TodoShortcut.text(notes: "- Milk", subtasks: ["Eggs"]), "- [ ] Milk\n- [ ] Eggs")
        XCTAssertEqual(Todos.progress(TodoShortcut.text(notes: "- a\n- [x] b", subtasks: ["c"])), Todos.Progress(done: 1, total: 3))
    }

    func testAddMakesAnOpenTodoInTheInbox() throws {
        let context = try TestStore.context()
        let request = TodoShortcut.Request(title: "Call Mom tomorrow 3pm", priority: .high, notes: "- Ask about Sunday", subtasks: ["Flowers"])
        let found = try XCTUnwrap(plan(request))
        let note = Todos.add(found, in: context, now: at("2026-11-28 10:00"))
        let stored = try context.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(stored.map(\.id), [note.id], "saved in the store")
        XCTAssertTrue(note.isTodo)
        XCTAssertFalse(note.isDone)
        XCTAssertEqual(note.displayTitle, "Call Mom")
        XCTAssertEqual(note.todoDue, "2026-11-29")
        XCTAssertEqual(note.todoReminder?.raw, "2026-11-29T15:00")
        XCTAssertEqual(note.todoPriority, .high)
        XCTAssertEqual(note.text, "- [ ] Ask about Sunday\n- [ ] Flowers")
        XCTAssertEqual(note.todoProgress, Todos.Progress(done: 0, total: 2))
        XCTAssertTrue(note.projectIDs.isEmpty, "into the Inbox")
        XCTAssertTrue(Inbox.notes([note]).contains { $0.id == note.id })
        XCTAssertEqual(note.source, .note)

        // A reminder on another day than the due day is not kept (it is always on the due day).
        let odd = Todos.add(.init(title: "Odd", dueDay: "2026-12-01", remind: "2026-12-02T09:00", text: ""), in: context)
        XCTAssertNil(odd.todoReminder)
        XCTAssertEqual(odd.todoDue, "2026-12-01")
    }

    func testABowlChosenTakesTheTodo() throws {
        let context = try TestStore.context()
        let garden = NoteFolder(name: "Garden")
        let archived = NoteFolder(name: "Old")
        archived.archivedAt = Date()
        let shared = NoteFolder(name: "Shared")
        let alpha = NoteFolder(name: "alpha 10")
        let alpha2 = NoteFolder(name: "alpha 9")
        for folder in [garden, archived, shared, alpha, alpha2] { context.insert(folder) }
        // Only active bowls that may be changed here, by name as the Finder sorts names.
        let choosable = TodoShortcut.bowls([garden, archived, shared, alpha, alpha2], isReadOnly: { $0 == shared.id })
        XCTAssertEqual(choosable.map(\.name), ["alpha 9", "alpha 10", "Garden"])
        let found = try XCTUnwrap(plan(.init(title: "Water the plants tomorrow", bowlID: garden.id)))
        XCTAssertEqual(found.bowlID, garden.id)
        let note = Todos.add(found, in: context, now: at("2026-11-28 10:00"))
        XCTAssertEqual(note.projectIDs, [garden.id.uuidString])
        XCTAssertEqual(note.filedAt, at("2026-11-28 10:00"))
        XCTAssertFalse(Inbox.notes([note]).contains { $0.id == note.id }, "not in the Inbox")
        XCTAssertEqual(TodoShortcut.confirmation(found, bowl: "Garden", now: at("2026-11-28 10:00"), calendar: calendar, locale: locale),
                       "Added “Water the plants” to Garden, due Tomorrow.")
        let plain = try XCTUnwrap(plan(.init(title: "Rake", bowlID: garden.id)))
        XCTAssertEqual(TodoShortcut.confirmation(plain, bowl: "Garden"), "Added “Rake” to Garden.")
        let timed = try XCTUnwrap(plan(.init(title: "Mow", due: at("2026-11-29 15:00"), bowlID: garden.id)))
        XCTAssertEqual(spaced(TodoShortcut.confirmation(timed, bowl: "Garden", now: at("2026-11-28 10:00"), calendar: calendar, locale: locale)),
                       "Added “Mow” to Garden, due Tomorrow at 3:00 PM.")
        // Without a bowl: the Inbox, as before.
        XCTAssertNil(try XCTUnwrap(plan(.init(title: "Call"))).bowlID)
    }

    func testPriorityOptions() {
        XCTAssertEqual(TodoPriorityOption.allCases.map(\.priority), [.high, .medium, .low])
        XCTAssertEqual(PorridgeShortcuts.appShortcuts.count, 10, "the system's most")
    }

    // MARK: Rounds of repeating to-dos

    func testDoneLogAppendsAndKeepsTheLast30() {
        let start = at("2026-11-01 08:00")
        var raw: String?
        for day in 0..<35 {
            raw = TodoDoneLog.appending(start.addingTimeInterval(Double(day) * 86_400), to: raw)
        }
        let dates = TodoDoneLog.dates(raw)
        XCTAssertEqual(dates.count, TodoDoneLog.limit)
        XCTAssertEqual(TodoDoneLog.limit, 30)
        XCTAssertEqual(dates.first, start.addingTimeInterval(5 * 86_400), "the oldest five fell away")
        XCTAssertEqual(dates.last, start.addingTimeInterval(34 * 86_400))
        XCTAssertEqual(TodoDoneLog.text(at("2026-11-28 15:03")), "2026-11-28T14:03:00Z", "UTC, ISO 8601")
        XCTAssertEqual(raw?.split(separator: ",").count, 30, "one string, comma separated")
        // A day alone (another version) is noon of it; what cannot be read is left out.
        XCTAssertEqual(TodoDoneLog.dates("2026-11-20,junk,2026-11-21T08:00:00Z", calendar: calendar),
                       [at("2026-11-20 12:00"), at("2026-11-21 09:00")])
        XCTAssertTrue(TodoDoneLog.dates(nil).isEmpty)
    }

    func testTickingARepeatingTodoLogsTheRoundAndUndoTakesItBack() throws {
        let context = try TestStore.context()
        let note = Note()
        note.title = "Water the plants"
        note.todoState = .open
        note.todoDueDay = Todos.dueKey(Date())
        note.todoRepeat = TodoRepeat(unit: .day, interval: 1)
        context.insert(note)
        try context.save()
        let toast = UndoToast()

        Undoable.done([note], in: context, toast: toast)
        XCTAssertFalse(note.isDone, "a repeating to-do moves on")
        XCTAssertEqual(note.todoDoneLog.count, 1)
        XCTAssertLessThan(abs(note.todoDoneLog[0].timeIntervalSinceNow), 5)
        XCTAssertNotNil(note.mark(.doneLog))
        XCTAssertTrue(TodoMark.known.contains(.doneLog))
        XCTAssertTrue(TodoMark.doneLog.isTodoOnly)

        toast.undo()
        XCTAssertTrue(note.todoDoneLog.isEmpty, "Undo takes the round out again")
        XCTAssertNil(note.mark(.doneLog))
        XCTAssertEqual(note.todoDue, Todos.dueKey(Date()), "and the to-do is back on this round")

        Todos.setDone(true, note, in: context)
        Todos.setDone(true, note, in: context)
        XCTAssertEqual(note.todoDoneLog.count, 2, "each round is logged")
        // A to-do turned back into a note loses its log with its other to-do marks.
        Todos.setTodo(false, note, in: context)
        XCTAssertNil(note.mark(.doneLog))
    }

    func testARuleOnADoneTodoLogsWhenItWasDone() throws {
        let context = try TestStore.context()
        let note = Note()
        note.title = "Backup"
        note.todoState = .done
        // A fixed moment with more than half a second: stored is its whole second, the fraction cut off.
        let doneAt = at("2026-11-28 09:00").timeIntervalSince1970 + 0.75
        note.todoDoneAt = Date(timeIntervalSince1970: doneAt)
        context.insert(note)
        Todos.setRepeat(TodoRepeat(unit: .week, interval: 1), note, in: context)
        XCTAssertFalse(note.isDone)
        XCTAssertEqual(note.todoDoneLog.map(\.timeIntervalSince1970), [doneAt.rounded(.down)], "it stays in the Logbook as a round")
        XCTAssertEqual(TodoDoneLog.text(Date(timeIntervalSince1970: 1_764_338_592.999)), "2025-11-28T14:03:12Z", "cut off, never rounded up")
        XCTAssertEqual(TodoDoneLog.wholeSecond(Date(timeIntervalSince1970: -0.5)).timeIntervalSince1970, -1)
    }

    func testTheLogbookListsRoundsOnTheirDays() {
        let now = at("2026-11-28 10:00")
        let plants = Note()
        plants.title = "Water the plants"
        plants.todoState = .open
        plants.todoRepeat = TodoRepeat(unit: .day, interval: 1)
        plants.projectIDs = ["garden"]
        plants.setMark(.doneLog, [at("2026-11-26 08:00"), at("2026-11-28 08:00")].map(TodoDoneLog.text).joined(separator: ","))
        let offer = Note()
        offer.title = "Send the offer"
        offer.todoState = .done
        offer.todoDoneAt = at("2026-11-28 09:00")
        let deleted = Note()
        deleted.title = "Deleted"
        deleted.todoState = .open
        deleted.deletedAt = now
        deleted.setMark(.doneLog, TodoDoneLog.text(at("2026-11-28 07:00")))
        let note = Note()
        note.title = "Once a to-do"
        note.todoState = TodoState.none
        note.setMark(.doneLog, TodoDoneLog.text(at("2026-11-28 07:00")))

        let book = Todos.logbookGroups([plants, offer, deleted, note], now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(book.groups.map(\.title), ["Today", "Thursday"])
        XCTAssertEqual(book.groups[0].entries.map(\.note.title), ["Send the offer", "Water the plants"], "newest first")
        XCTAssertEqual(book.groups[0].entries.map(\.isRound), [false, true])
        XCTAssertEqual(book.groups[1].entries.map(\.note.title), ["Water the plants"])
        XCTAssertEqual(book.total, 3, "not a deleted one, not a note")
        XCTAssertEqual(Set(book.groups.flatMap(\.entries).map(\.id)).count, 3, "each round has an id of its own")

        // Paged as before: the rounds count.
        let first = Todos.logbookGroups([plants, offer], limit: 2, now: now, calendar: calendar)
        XCTAssertEqual(first.shown, 2)
        XCTAssertTrue(first.hasMore)

        // The search finds rounds and done ones by title and subtasks.
        XCTAssertEqual(Todos.logbookGroups([plants, offer], query: "PLANTS", now: now, calendar: calendar).total, 2)
        XCTAssertEqual(Todos.logbookGroups([plants, offer], query: "offer", now: now, calendar: calendar).groups.flatMap(\.notes).map(\.title),
                       ["Send the offer"])
        XCTAssertTrue(Todos.logbookGroups([plants, offer], query: "nothing", now: now, calendar: calendar).isEmpty)
    }

    // MARK: The ring

    func testRingFraction() {
        XCTAssertEqual(Todos.Progress(done: 0, total: 0).fraction, 0)
        XCTAssertEqual(Todos.Progress(done: 1, total: 2).fraction, 0.5)
        XCTAssertEqual(Todos.Progress(done: 2, total: 5).fraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(Todos.Progress(done: 5, total: 5).fraction, 1)
        XCTAssertEqual(Todos.progress("- [x] a\n- [ ] b").fraction, 0.5)
        // The ring's outline starts at twelve o'clock.
        let path = TodoRingShape(cornerRadius: 8).path(in: CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertEqual(path.trimmedPath(from: 0, to: 0.001).boundingRect.midX, 20, accuracy: 0.5)
        XCTAssertEqual(path.trimmedPath(from: 0, to: 0.001).boundingRect.minY, 0, accuracy: 0.5)
        XCTAssertGreaterThan(path.trimmedPath(from: 0.1, to: 0.11).boundingRect.midX, 20, "and runs clockwise")
    }
}
