import SwiftData
import UIKit
import XCTest
@testable import Porridge

/// Part T8 (owner, 2026-11-28, "todo auch mit mehr Funktionen"): "Make To-do" makes a line, the selected lines or
/// a part of a line a to-do of its own and puts a link to it in place; on a to-do's subtask "Make Separate To-do"
/// (`LineTodos`, `LineTodoMaker`, `NoteTextCoordinator.makeLineTodos`).
@MainActor
final class LineTodoTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_US")
    private var now: Date {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 11; parts.day = 28; parts.hour = 10
        return calendar.date(from: parts)!
    }

    // MARK: Reading the lines (pure)

    private func target(_ markdown: String, cursorIn text: String? = nil, select: String? = nil, inTodo: Bool = false) -> LineTodos.Target? {
        let range: Range<Int>
        if let select, let found = markdown.range(of: select) {
            let lower = markdown.distance(from: markdown.startIndex, to: found.lowerBound)
            range = lower..<(lower + select.count)
        } else if let text, let found = markdown.range(of: text) {
            let at = markdown.distance(from: markdown.startIndex, to: found.upperBound)
            range = at..<at
        } else {
            range = 0..<0
        }
        return LineTodos.target(in: markdown, selection: range, inTodo: inTodo)
    }

    private func applied(_ markdown: String, _ target: LineTodos.Target?, ids: [UUID]) -> String? {
        guard let target else { return nil }
        let links = zip(ids, target.items).map { EntryLinks.markdown(id: $0, title: LineTodos.made($1, now: now, calendar: calendar, locale: locale).title) }
        return LineTodos.applying(target, links: links, to: markdown)?.markdown
    }

    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    private func link(_ id: UUID, _ title: String) -> String { EntryLinks.markdown(id: id, title: title) }

    func testALineBecomesATitleWithoutMarksAndItsDayAsDueDay() throws {
        let found = try XCTUnwrap(target("Intro\n- **Buy** [milk](https://shop.example) tomorrow\nEnd", cursorIn: "Buy"))
        XCTAssertEqual(found.items.map(\.title), ["Buy milk tomorrow"])
        XCTAssertEqual(found.menuTitle, "Make To-do")
        let made = LineTodos.made(found.items[0], now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(made.title, "Buy milk")
        XCTAssertEqual(made.dueDay, "2026-11-29")
        XCTAssertNil(made.remind)
        XCTAssertFalse(made.done)
        let timed = LineTodos.made(LineTodos.Item(title: "Call Anna tomorrow 3pm"), now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(timed.title, "Call Anna")
        XCTAssertEqual(timed.remind, "2026-11-29T15:00")
        XCTAssertEqual(LineTodos.made(LineTodos.Item(title: "Plan the weekend"), now: now, calendar: calendar, locale: locale).dueDay, nil)
    }

    func testEachLineKindKeepsItsMarkAndAChecklistLineBecomesABullet() {
        let cases: [(String, String)] = [
            ("Buy milk", ""),
            ("- Buy milk", "- "),
            ("* Buy milk", "* "),
            ("  - Buy milk", "  - "),
            ("3. Buy milk", "3. "),
            ("1) Buy milk", "1) "),
            ("## Buy milk", "## "),
            ("> Buy milk", "> "),
            ("- [ ] Buy milk", "- "),
            ("  - [x] Buy milk", "  - "),
        ]
        for (line, mark) in cases {
            XCTAssertEqual(applied(line, target(line, cursorIn: "milk"), ids: [a]), mark + link(a, "Buy milk"), line)
        }
        let done = target("- [x] Buy milk", cursorIn: "milk")
        XCTAssertEqual(done?.items.first?.done, true, "a ticked line makes a done to-do")
    }

    func testSeveralSelectedLinesEachBecomeOneAndEmptyOnesAreLeftOut() throws {
        let markdown = "Plan\n- Call Anna\n\n- Book flights\nAfter"
        let found = try XCTUnwrap(target(markdown, select: "Call Anna\n\n- Book"))
        XCTAssertEqual(found.items.map(\.title), ["Call Anna", "Book flights"])
        XCTAssertEqual(found.menuTitle, "Make 2 To-dos")
        XCTAssertEqual(applied(markdown, found, ids: [a, b]), "Plan\n- \(link(a, "Call Anna"))\n\n- \(link(b, "Book flights"))\nAfter")
        // A selection ending at the start of the next line ends with the line before.
        let lines = try XCTUnwrap(target("One two\nThree four", select: "One two\n"))
        XCTAssertEqual(lines.items.map(\.title), ["One two"])
    }

    func testAPartOfALineSelectedBecomesTheToDoAndASingleWordMeansTheLine() throws {
        let markdown = "Today: call the bank and buy milk"
        let part = try XCTUnwrap(target(markdown, select: "call the bank "))
        XCTAssertEqual(part.items.map(\.title), ["call the bank"])
        XCTAssertEqual(applied(markdown, part, ids: [a]), "Today: \(link(a, "call the bank")) and buy milk")
        let word = try XCTUnwrap(target(markdown, select: "bank"))
        XCTAssertEqual(word.items.map(\.title), ["Today: call the bank and buy milk"], "a word alone is the line")
        XCTAssertEqual(target("- [ ] Buy milk", select: "Buy milk")?.edits.first?.columns, nil, "the whole text is the line")
    }

    func testAToDosSubtaskGoesWithItsSubtasks() throws {
        let markdown = "- [ ] Trip\n  - [x] Book flights\n    - [ ] Compare prices\n    - [x] Pay\n  - [ ] Pack\n- [ ] Other"
        let found = try XCTUnwrap(target(markdown, cursorIn: "Book flights", inTodo: true))
        XCTAssertEqual(found.menuTitle, "Make Separate To-do")
        XCTAssertEqual(found.items.count, 1)
        XCTAssertEqual(found.items[0].title, "Book flights")
        XCTAssertTrue(found.items[0].done, "a ticked subtask is a done to-do")
        XCTAssertEqual(found.items[0].subtasks, "- [ ] Compare prices\n- [x] Pay")
        XCTAssertEqual(applied(markdown, found, ids: [a]), "- [ ] Trip\n  - \(link(a, "Book flights"))\n  - [ ] Pack\n- [ ] Other")
        // In a note (no to-do) a checklist line is a line: the lines under it stay.
        let plain = try XCTUnwrap(target(markdown, cursorIn: "Book flights", inTodo: false))
        XCTAssertEqual(plain.menuTitle, "Make To-do")
        XCTAssertEqual(plain.items[0].subtasks, "")
        // Several subtasks: the ones under a chosen one go with it, not each on its own.
        let two = try XCTUnwrap(target(markdown, select: "Book flights\n    - [ ] Compare prices\n    - [x] Pay\n  - [ ] Pack", inTodo: true))
        XCTAssertEqual(two.items.map(\.title), ["Book flights", "Pack"])
        XCTAssertEqual(two.menuTitle, "Make 2 Separate To-dos")
        XCTAssertEqual(applied(markdown, two, ids: [a, b]), "- [ ] Trip\n  - \(link(a, "Book flights"))\n  - \(link(b, "Pack"))\n- [ ] Other")
    }

    func testNotOfferedOnEmptyLinesCodeBlocksAndLinksAlone() {
        XCTAssertNil(target("One\n\nTwo", cursorIn: "One\n"), "an empty line")
        XCTAssertNil(target("   ", cursorIn: " "), "spaces only")
        XCTAssertNil(target("```\nbuy milk\n```", cursorIn: "milk"), "code")
        XCTAssertNil(target("```swift\nlet x = 1\n```", cursorIn: "swift"), "a fence")
        XCTAssertNil(target("- \(link(a, "Milk"))", cursorIn: "Milk"), "a line that is a link to an entry")
        XCTAssertNil(target("---", cursorIn: "--"), "a divider")
        XCTAssertNil(target("| a | b |\n|---|---|\n| c | d |", cursorIn: "c"), "a table")
        XCTAssertNil(target("![Image](attachment:x.png)", cursorIn: "Image"), "an image")
        XCTAssertNil(target("- [ ] ", cursorIn: "] "), "an empty subtask")
        XCTAssertNotNil(target("Text\n```\ncode\n```\nMore", cursorIn: "More"), "after a code block")
    }

    func testRevertingPutsBackTheLinesAndWhereChangedTheText() throws {
        let markdown = "Plan\n- [ ] Trip\n  - [ ] Sub\nEnd"
        let found = try XCTUnwrap(target(markdown, cursorIn: "Trip", inTodo: true))
        let after = try XCTUnwrap(applied(markdown, found, ids: [a]))
        XCTAssertEqual(LineTodos.reverting(found, ids: [a], in: after), markdown)
        XCTAssertEqual(LineTodos.reverting(found, ids: [a], in: "New first line\n" + after), "New first line\n" + markdown, "found by its link")
        let changed = after.replacingOccurrences(of: "- [", with: "- See [")
        XCTAssertEqual(LineTodos.reverting(found, ids: [a], in: changed), "Plan\n- See Trip\nEnd", "a changed line gets its text back")
    }

    // MARK: Making them in the editor

    private var context: ModelContext!
    private var window: UIWindow!
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!
    private var source: Note!
    private var toast: UndoToast!
    private var lookup: ((UUID) -> EntryLinks.Target?)!

    override func setUp() {
        super.setUp()
        lookup = EntryLinks.lookup
    }

    override func tearDown() {
        coordinator?.stopObserving()
        undo?.removeAllActions()
        undo?.groupsByEvent = true
        window = nil
        EntryLinks.lookup = lookup
        BowlSharing.shared.debugReadOnly = nil
        super.tearDown()
    }

    private func makeEditor(_ markdown: String, todo: Bool = false, bowl: String? = nil, configure: (Note) -> Void = { _ in }) throws {
        context = try TestStore.context()
        let context = context!
        EntryLinks.lookup = { id in
            MainActor.assumeIsolated {
                EntryLinks.target(of: try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first)
            }
        }
        source = Note()
        source.title = "Source"
        source.text = markdown
        if todo { source.todoState = .open }
        if let bowl { source.projectIDs = [bowl] }
        configure(source)
        context.insert(source)
        try context.save()
        controller = NoteEditorController()
        let note = source!
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { note.text }, set: { note.text = $0 }), controller: controller)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 800))
        textView = NotePlatformTextView(usingTextLayoutManager: true)
        textView.frame = window.bounds
        textView.coordinator = coordinator
        textView.delegate = coordinator
        window.addSubview(textView)
        coordinator.textView = textView
        coordinator.load(markdown)
        controller.bind(coordinator)
        coordinator.observeAppEnd()
        textView.isEditable = true
        window.makeKeyAndVisible()
        textView.becomeFirstResponder()
        toast = UndoToast()
        let maker = LineTodoMaker(note: source, context: context)
        maker.toast = toast
        controller.lineTodoMaker = maker
        undo = try XCTUnwrap(textView.undoManager)
        undo.removeAllActions()
        undo.groupsByEvent = false
    }

    private var shown: String { textView.text }
    private var markdown: String { NoteMarkdown.markdown(from: textView.noteStorage!) }

    private func cursor(in text: String) {
        let range = (shown as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not shown")
        textView.selectedRange = NSRange(location: range.location + range.length, length: 0)
    }

    private func todos() -> [Note] {
        ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { $0.id != source.id }
    }

    private func make() -> [Note] {
        undo.beginUndoGrouping()
        let made = controller.makeLineTodos()
        undo.endUndoGrouping()
        return made
    }

    func testMakeToDoMakesItInTheNotesBowlWithItsOriginAndALinkInPlace() throws {
        let bowl = UUID().uuidString
        try makeEditor("Shopping\n- Buy milk tomorrow\n- Bread", bowl: bowl)
        cursor(in: "milk")
        XCTAssertEqual(controller.lineTodoTitle, "Make To-do")
        let made = make()
        XCTAssertEqual(made.count, 1)
        let todo = try XCTUnwrap(todos().first)
        XCTAssertEqual(todo.title, "Buy milk")
        XCTAssertTrue(todo.isTodo)
        XCTAssertFalse(todo.isDone)
        XCTAssertEqual(todo.todoDueDay, Todos.dueKey(Calendar.current.date(byAdding: .day, value: 1, to: Date())!))
        XCTAssertEqual(todo.todoSourceID, source.id.uuidString)
        XCTAssertEqual(todo.projectIDs, [bowl], "the note's bowl")
        XCTAssertNotNil(todo.filedAt)
        XCTAssertEqual(markdown, "Shopping\n- \(link(todo.id, "Buy milk"))\n- Bread")
        XCTAssertEqual(source.text, markdown, "the note has the link")
        XCTAssertTrue(shown.contains("\u{FFFC}") && !shown.contains("milk tomorrow"), "shown as a link: \(shown)")
        XCTAssertEqual(toast.current?.message, "To-do made")
    }

    func testInTheInboxItStaysInTheInboxAndASeenOnlyBowlIsNone() throws {
        try makeEditor("Call Anna")
        cursor(in: "Anna")
        _ = make()
        XCTAssertEqual(todos().first?.projectIDs, [], "the Inbox")
        let bowl = UUID()
        let note = Note()
        note.projectIDs = [bowl.uuidString]
        BowlSharing.shared.debugReadOnly = bowl.uuidString
        XCTAssertEqual(LineTodos.bowl(of: note), [], "a bowl seen only gives the Inbox")
        XCTAssertFalse(LineTodoMaker(note: note, context: context).canMake, "nothing is made in a note seen only")
    }

    func testUndoBringsBackTheLineAndTakesTheToDoAwayRedoMakesItAgain() throws {
        try makeEditor("Plan\n- [ ] Buy milk\nEnd")
        cursor(in: "milk")
        _ = make()
        let id = try XCTUnwrap(todos().first?.id)
        XCTAssertEqual(markdown, "Plan\n- \(link(id, "Buy milk"))\nEnd")
        XCTAssertEqual(undo.undoActionName, "Make To-do")

        undo.undo()
        coordinator.flush()
        XCTAssertEqual(markdown, "Plan\n- [ ] Buy milk\nEnd")
        XCTAssertEqual(source.text, "Plan\n- [ ] Buy milk\nEnd")
        XCTAssertTrue(todos().isEmpty, "no to-do left behind")
        XCTAssertNil(toast.current, "the toast goes with it")

        undo.redo()
        coordinator.flush()
        XCTAssertEqual(markdown, "Plan\n- \(link(id, "Buy milk"))\nEnd")
        XCTAssertEqual(todos().map(\.id), [id], "made again with the same id")
        XCTAssertEqual(todos().first?.title, "Buy milk")
    }

    func testTheToastsUndoBringsBackTheLineAndTakesTheToDoAway() throws {
        try makeEditor("Plan\n- Buy milk\nEnd")
        cursor(in: "milk")
        _ = make()
        XCTAssertEqual(todos().count, 1)
        toast.undo()
        XCTAssertEqual(markdown, "Plan\n- Buy milk\nEnd")
        XCTAssertEqual(source.text, "Plan\n- Buy milk\nEnd")
        XCTAssertTrue(todos().isEmpty)

        // Typed after it: the line is found by its link.
        cursor(in: "milk")
        _ = make()
        cursor(in: "End")
        undo.beginUndoGrouping()
        textView.insertText("!")
        undo.endUndoGrouping()
        coordinator.flush()
        toast.undo()
        XCTAssertEqual(markdown, "Plan\n- Buy milk\nEnd!")
        XCTAssertEqual(source.text, "Plan\n- Buy milk\nEnd!")
        XCTAssertTrue(todos().isEmpty)
    }

    /// The to-do the toast's Undo took away is gone for good: a row of a list that still holds it (the To-dos page in a
    /// tab not shown) draws nothing instead of reading its bowls, which stopped the app (2026-11-29). A draft never
    /// stored and a stored entry are not gone.
    func testAToDoTakenAwayByUndoIsGoneForGoodADraftIsNot() throws {
        try makeEditor("Plan\n- Buy milk\nEnd")
        cursor(in: "milk")
        _ = make()
        let held = try XCTUnwrap(todos().first)
        XCTAssertFalse(held.isGoneForGood, "a stored to-do")
        toast.undo()
        XCTAssertTrue(todos().isEmpty)
        XCTAssertTrue(held.isGoneForGood, "the list's old object of the to-do taken away")
        XCTAssertFalse(Note().isGoneForGood, "a draft, never stored")
        XCTAssertFalse(source.isGoneForGood)
    }

    /// A list that still holds the to-do the toast's Undo took away reads it once more (the Inbox's row: its bowls via
    /// `isInInbox`, its tags, its due day): every value is still there instead of stopping the app (found by the full
    /// test run on a79f101, 2026-11-30: Make To-do, Undo, Done, back to the list).
    func testAToDoTakenAwayByUndoCanStillBeReadByAListThatHoldsIt() throws {
        try makeEditor("Plan\n- Buy milk tomorrow\nEnd")
        cursor(in: "milk")
        _ = make()
        // Held the way a list holds it: fetched again after the save, nothing of it read yet.
        let held = try XCTUnwrap(todos().first)
        toast.undo()
        XCTAssertTrue(todos().isEmpty)
        XCTAssertTrue(held.isGoneForGood)
        XCTAssertTrue(held.isInInbox, "its bowls")
        XCTAssertEqual(held.title, "Buy milk")
        XCTAssertNotNil(held.todoDue)
        XCTAssertTrue(held.tags.isEmpty)
        XCTAssertTrue(held.attachments.isEmpty)
        XCTAssertTrue(held.suggestedProjectIDs.isEmpty)
        XCTAssertEqual(held.todoSourceID, source.id.uuidString)
    }

    /// What is read before an entry is deleted for good is every stored value of the model (`Note.storedValues`).
    func testEveryStoredValueOfAnEntryIsReadBeforeItIsDeletedForGood() throws {
        let schema = Schema([Note.self])
        let attributes = try XCTUnwrap(schema.entities.first { $0.name == "Note" }).attributes.map(\.name)
        let read = Note.storedValues.map { String(describing: $0).components(separatedBy: ".").last ?? "" }
        XCTAssertEqual(Set(read), Set(attributes))
        XCTAssertEqual(read.count, attributes.count)
    }

    func testSeparateToDoOfASubtaskWithItsSubtasksAndTicked() throws {
        try makeEditor("- [ ] Trip\n  - [x] Book flights\n    - [ ] Compare\n- [ ] Pack", todo: true)
        cursor(in: "flights")
        XCTAssertEqual(controller.lineTodoTitle, "Make Separate To-do")
        _ = make()
        let todo = try XCTUnwrap(todos().first)
        XCTAssertEqual(todo.title, "Book flights")
        XCTAssertTrue(todo.isDone, "a ticked subtask is made done")
        XCTAssertNotNil(todo.todoDoneAt)
        XCTAssertEqual(todo.text, "- [ ] Compare")
        XCTAssertEqual(Todos.subtasks(in: todo.text).count, 1)
        XCTAssertEqual(markdown, "- [ ] Trip\n  - \(link(todo.id, "Book flights"))\n- [ ] Pack")
    }

    func testSeveralSelectedLines() throws {
        try makeEditor("Call Anna\nBook flights\n\nPack")
        let all = NSRange(location: 0, length: (shown as NSString).length)
        textView.selectedRange = all
        XCTAssertEqual(controller.lineTodoTitle, "Make 3 To-dos")
        _ = make()
        let made = todos()
        XCTAssertEqual(Set(made.map(\.title)), ["Call Anna", "Book flights", "Pack"])
        XCTAssertEqual(toast.current?.message, "3 to-dos made")
        XCTAssertEqual(markdown.components(separatedBy: "\n").count, 4)
        XCTAssertTrue(markdown.components(separatedBy: "\n")[2].isEmpty, "the empty line stays")
    }

    func testNotOfferedWhereNoTaskCanBeMade() throws {
        try makeEditor("```\nbuy milk\n```\n\nText")
        cursor(in: "milk")
        XCTAssertNil(controller.lineTodoTitle, "in code")
        textView.selectedRange = NSRange(location: (shown as NSString).range(of: "Text").location - 1, length: 0)
        XCTAssertNil(controller.lineTodoTitle, "on an empty line")
        cursor(in: "Text")
        XCTAssertEqual(controller.lineTodoTitle, "Make To-do")
        textView.isEditable = false
        XCTAssertNil(controller.lineTodoTitle, "read only")
        XCTAssertTrue(controller.makeLineTodos().isEmpty)
        textView.isEditable = true
        controller.lineTodoMaker = nil
        XCTAssertNil(controller.lineTodoTitle, "an editor without a maker (a summary's)")

        try makeEditor("Read this later") { $0.url = "https://example.com" }
        cursor(in: "later")
        XCTAssertNil(controller.lineTodoTitle, "a saved link never makes tasks")
        try makeEditor("Deleted line") { $0.deletedAt = Date() }
        cursor(in: "line")
        XCTAssertNil(controller.lineTodoTitle, "Recently Deleted")
        XCTAssertTrue(todos().isEmpty)
    }
}
