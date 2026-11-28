import UIKit
import XCTest
@testable import Porridge

/// Undo and Redo of the editor's own changes (Return in a list, numbers, boxes, moved lines, kinds, blocks): each is
/// one step beside the typing steps, which stay; only a text loaded from outside empties Undo.
@MainActor
final class EditorUndoTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!

    private func makeEditor(_ markdown: String) throws {
        coordinator?.stopObserving()
        undo?.removeAllActions()
        undo?.groupsByEvent = true
        stored = markdown
        controller = NoteEditorController()
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored }, set: { [unowned self] in stored = $0 }), controller: controller)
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
        undo = try XCTUnwrap(textView.undoManager, "the text view has no undo manager here")
        undo.removeAllActions()
        undo.groupsByEvent = false
    }

    override func tearDown() {
        coordinator?.stopObserving()
        undo?.removeAllActions()
        undo?.groupsByEvent = true
        window = nil
        super.tearDown()
    }

    /// One user action: one group of Undo, as one event of the run loop would make it.
    private func step(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    /// Keys as the keyboard sends them (the delegate asked first, as the keyboard does), each a step of its own.
    private func type(_ text: String) {
        for character in text { step { key(String(character)) } }
    }

    private func key(_ text: String) {
        if coordinator.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: text) {
            textView.insertText(text)
        }
    }

    private var shown: String { textView.text }
    private var markdown: String { NoteMarkdown.markdown(from: textView.noteStorage!) }

    private func cursor(atEndOf text: String) {
        let range = (shown as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not shown")
        textView.selectedRange = NSRange(location: range.location + range.length, length: 0)
    }

    /// A step as the run loop groups it (no group open when it starts, as after a tap).
    private func eventStep(_ action: () -> Void) {
        undo.groupsByEvent = true
        action()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        undo.groupsByEvent = false
    }

    private func undoStep() {
        coordinator.flush()
        undo.undo()
        coordinator.flush()
    }

    private func redoStep() {
        undo.redo()
        coordinator.flush()
    }

    // MARK: Return in a list

    func testReturnInAListIsOneStepAndTheTypingBeforeStays() throws {
        try makeEditor("- One")
        cursor(atEndOf: "One")
        type("x")
        XCTAssertEqual(markdown, "- Onex")
        step { key("\n") }
        XCTAssertEqual(markdown, "- Onex\n- ")
        type("y")
        XCTAssertEqual(markdown, "- Onex\n- y")
        coordinator.flush()
        XCTAssertEqual(stored, "- Onex\n- y")

        undoStep()
        XCTAssertEqual(markdown, "- Onex\n- ")
        undoStep()
        XCTAssertEqual(markdown, "- Onex", "Return taken back alone")
        XCTAssertEqual(textView.selectedRange, NSRange(location: (shown as NSString).length, length: 0), "the cursor where it was")
        XCTAssertEqual(stored, "- Onex", "the note has what is shown")
        XCTAssertTrue(undo.canUndo, "the typing before is still there")
        undoStep()
        XCTAssertEqual(markdown, "- One")
        XCTAssertEqual(stored, "- One")

        redoStep()
        XCTAssertEqual(markdown, "- Onex")
        redoStep()
        XCTAssertEqual(markdown, "- Onex\n- ")
        XCTAssertEqual(stored, "- Onex\n- ")
    }

    /// Return in a numbered list renumbers the items after it: one step with the new item, and the typing earlier
    /// in the note can still be undone.
    func testReturnInANumberedListKeepsTheTypingBefore() throws {
        try makeEditor("Intro\n1. a\n2. b")
        cursor(atEndOf: "Intro")
        type("!")
        cursor(atEndOf: "a")
        step { key("\n") }
        XCTAssertEqual(markdown, "Intro!\n1. a\n2. \n3. b")
        XCTAssertEqual(undo.undoActionName, "Typing")

        undoStep()
        XCTAssertEqual(markdown, "Intro!\n1. a\n2. b", "the new item and the new numbers in one step")
        XCTAssertTrue(undo.canUndo)
        undoStep()
        XCTAssertEqual(markdown, "Intro\n1. a\n2. b")
        XCTAssertEqual(stored, "Intro\n1. a\n2. b")
        redoStep()
        redoStep()
        XCTAssertEqual(markdown, "Intro!\n1. a\n2. \n3. b")
    }

    /// Pasting lines into a numbered list renumbers it; the typing before the paste stays undoable.
    func testPasteIntoANumberedListKeepsTheTypingBefore() throws {
        try makeEditor("Intro\n1. a\n2. b")
        cursor(atEndOf: "Intro")
        type("!")
        cursor(atEndOf: "a")
        step { coordinator.pasteMarkdown("1. x\n2. y", always: true) }
        XCTAssertEqual(markdown, "Intro!\n1. a\n2. x\n3. y\n4. b")
        undoStep()
        XCTAssertEqual(markdown, "Intro!\n1. a\n2. b")
        undoStep()
        XCTAssertEqual(markdown, "Intro\n1. a\n2. b")
    }

    // MARK: Lines, boxes, kinds

    func testMoveLineCanBeUndoneAndRedone() throws {
        try makeEditor("- [ ] a\n- [x] b\n- [ ] c")
        cursor(atEndOf: "a")
        type("1")
        step { controller.perform(.moveLine(up: false)) }
        XCTAssertEqual(stored, "- [x] b\n- [ ] a1\n- [ ] c")
        XCTAssertEqual(undo.undoActionName, "Move Line")
        undoStep()
        XCTAssertEqual(markdown, "- [ ] a1\n- [x] b\n- [ ] c")
        XCTAssertEqual(stored, "- [ ] a1\n- [x] b\n- [ ] c")
        undoStep()
        XCTAssertEqual(markdown, "- [ ] a\n- [x] b\n- [ ] c", "typing before the move")
        redoStep()
        redoStep()
        XCTAssertEqual(stored, "- [x] b\n- [ ] a1\n- [ ] c")
    }

    func testAddSubtaskIsOneStep() throws {
        try makeEditor("Plan\n- [ ] a")
        step { controller.perform(.appendChecklistItem) }
        coordinator.flush()
        XCTAssertEqual(stored, "Plan\n- [ ] a\n- [ ] ")
        XCTAssertEqual(undo.undoActionName, "Add Subtask")
        undoStep()
        XCTAssertEqual(stored, "Plan\n- [ ] a")
    }

    func testTickingABoxCanBeUndone() throws {
        try makeEditor("Note\n- [ ] a\n- [ ] b")
        cursor(atEndOf: "Note")
        type("s")
        let box = (shown as NSString).range(of: "a").location - 1
        let point = coordinator.frame(ofCharacterAt: box).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
        var ticked = false
        step { ticked = coordinator.toggleCheckbox(near: box, at: point) }
        XCTAssertTrue(ticked)
        coordinator.flush()
        XCTAssertEqual(stored, "Notes\n- [x] a\n- [ ] b")
        XCTAssertEqual(undo.undoActionName, "Check Item")
        undoStep()
        XCTAssertEqual(stored, "Notes\n- [ ] a\n- [ ] b")
        undoStep()
        XCTAssertEqual(stored, "Note\n- [ ] a\n- [ ] b", "typing before the tick")
        redoStep()
        redoStep()
        XCTAssertEqual(stored, "Notes\n- [x] a\n- [ ] b")
    }

    /// "- " at the start of a line becomes a list item; Undo takes back that key press, then the one before.
    func testTheListShortcutCanBeUndone() throws {
        try makeEditor("Top\n")
        textView.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
        type("-")
        type(" ")
        XCTAssertEqual(coordinator.kind(of: coordinator.paragraphRange(at: textView.selectedRange.location)).0, .bullet)
        XCTAssertEqual(undo.undoActionName, "Format")
        // The space and what it did are one key press: one step back to the "-" typed before it.
        undoStep()
        XCTAssertEqual(shown, "Top\n-")
        XCTAssertEqual(coordinator.kind(of: coordinator.paragraphRange(at: 4)).0, .paragraph)
        XCTAssertTrue(undo.canUndo)
        undoStep()
        XCTAssertEqual(shown, "Top\n")
        redoStep()
        redoStep()
        XCTAssertEqual(coordinator.kind(of: coordinator.paragraphRange(at: textView.selectedRange.location)).0, .bullet)
    }

    func testKindIndentAndBoldAreSteps() throws {
        try makeEditor("- a\n- b")
        cursor(atEndOf: "b")
        step { controller.perform(.shift(deeper: true)) }
        XCTAssertEqual(markdown, "- a\n  - b")
        XCTAssertEqual(undo.undoActionName, "Indent")
        step { controller.perform(.setKind(.numbered)) }
        XCTAssertEqual(markdown, "- a\n  1. b")
        textView.selectedRange = (shown as NSString).range(of: "a")
        step { controller.perform(.toggleInline("**")) }
        XCTAssertEqual(markdown, "- **a**\n  1. b")
        XCTAssertEqual(undo.undoActionName, "Bold")
        undoStep()
        XCTAssertEqual(markdown, "- a\n  1. b")
        undoStep()
        XCTAssertEqual(markdown, "- a\n  - b")
        undoStep()
        XCTAssertEqual(markdown, "- a\n- b")
        XCTAssertEqual(stored, "- a\n- b")
    }

    func testCodeBlockAndDividerAreSteps() throws {
        try makeEditor("Text")
        cursor(atEndOf: "Text")
        type("!")
        step { controller.perform(.insertCodeBlock) }
        XCTAssertEqual(markdown, "Text!\n```\n\n```\n")
        step { controller.perform(.insertBlock(.divider)) }
        XCTAssertTrue(markdown.contains("---"))
        undoStep()
        XCTAssertEqual(markdown, "Text!\n```\n\n```\n")
        undoStep()
        XCTAssertEqual(markdown, "Text!")
        undoStep()
        XCTAssertEqual(markdown, "Text")
    }

    /// A new table cancelled in its editor leaves no step; one kept is one step.
    func testANewTableIsOneStep() throws {
        try makeEditor("Text")
        cursor(atEndOf: "Text")
        type("!")
        step { controller.insertTable() }
        XCTAssertEqual(undo.undoActionName, "Insert Table")
        let request = try XCTUnwrap(controller.tableRequest)
        eventStep { controller.finishTable(request, table: nil) }
        XCTAssertEqual(markdown, "Text!")
        XCTAssertEqual(undo.undoActionName, "Typing", "only the typing is left to undo")

        step { controller.insertTable() }
        let second = try XCTUnwrap(controller.tableRequest)
        var table = second.table
        table.header[0] = "Name"
        eventStep { controller.finishTable(second, table: table) }
        XCTAssertTrue(markdown.contains("Name"))
        undoStep()
        XCTAssertEqual(markdown, "Text!", "the table goes in one step")
    }

    // MARK: Loading, the bar

    func testLoadingAnotherTextEmptiesUndo() throws {
        try makeEditor("- One")
        cursor(atEndOf: "One")
        type("x")
        step { key("\n") }
        XCTAssertTrue(undo.canUndo)
        XCTAssertTrue(controller.canUndo, "the bar's Undo is on")
        coordinator.load("Something else")
        XCTAssertFalse(undo.canUndo)
        XCTAssertFalse(controller.canUndo)
    }

    func testTheBarsUndoAndRedo() throws {
        try makeEditor("- One")
        cursor(atEndOf: "One")
        step { key("\n") }
        XCTAssertTrue(controller.canUndo)
        XCTAssertFalse(controller.canRedo)
        controller.undo()
        coordinator.flush()
        XCTAssertEqual(stored, "- One")
        XCTAssertTrue(controller.canRedo)
        controller.redo()
        coordinator.flush()
        XCTAssertEqual(stored, "- One\n- ")
    }

    // MARK: Blocks as they are typed (E6)

    private var blockCount: Int {
        var count = 0
        textView.noteStorage!.enumerateAttribute(.noteRawBlock, in: NSRange(location: 0, length: textView.noteStorage!.length)) { value, _, _ in
            if value != nil { count += 1 }
        }
        return count
    }

    /// Undo steps (the typing after a block) until the text is `text`.
    private func undo(until text: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<30 where markdown != text && undo.canUndo { undoStep() }
        XCTAssertEqual(markdown, text, file: file, line: line)
    }

    private var cursorKind: NoteBlock.Kind {
        coordinator.kind(of: coordinator.paragraphRange(at: textView.selectedRange.location)).0
    }

    /// "```swift" and Return: a code block with its closing fence, the cursor inside; Undo leaves the fence as typed.
    func testATypedFenceOpensACodeBlock() throws {
        try makeEditor("x\nafter")
        cursor(atEndOf: "x")
        step { key("\n") }
        type("```swift")
        step { key("\n") }
        XCTAssertEqual(markdown, "x\n```swift\n\n```\nafter")
        XCTAssertEqual(cursorKind, .code)
        XCTAssertEqual(undo.undoActionName, "Insert Code Block")
        type("let a = 1")
        XCTAssertEqual(markdown, "x\n```swift\nlet a = 1\n```\nafter")
        coordinator.flush()
        XCTAssertEqual(stored, "x\n```swift\nlet a = 1\n```\nafter")
        undo(until: "x\n```swift\n\n```\nafter")
        undoStep()
        XCTAssertEqual(markdown, "x\n```swift\nafter", "the fence as typed")
        XCTAssertEqual(cursorKind, .paragraph)
        redoStep()
        XCTAssertEqual(markdown, "x\n```swift\n\n```\nafter")
        // A fence with a backtick after it is inline code, not a block.
        try makeEditor("")
        type("```a```")
        step { key("\n") }
        XCTAssertEqual(markdown, "```a```\n")
    }

    /// "---" and Return on a line of its own: a divider; under a line of text it is a Setext underline and stays text.
    func testATypedDividerAndTheSetextUnderline() throws {
        try makeEditor("")
        type("***")
        step { key("\n") }
        XCTAssertEqual(blockCount, 1)
        XCTAssertEqual(markdown, "***\n", "the divider as typed")
        XCTAssertEqual(undo.undoActionName, "Insert Divider")
        type("after")
        XCTAssertEqual(markdown, "***\nafter")
        undo(until: "***\n")
        undoStep()
        XCTAssertEqual(markdown, "***")
        XCTAssertEqual(blockCount, 0)
        redoStep()
        XCTAssertEqual(blockCount, 1)

        try makeEditor("")
        type("Text")
        step { key("\n") }
        type("---")
        step { key("\n") }
        XCTAssertEqual(blockCount, 0, "under text: a Setext underline, no divider")
        XCTAssertEqual(markdown, "Text\n---\n")
        XCTAssertEqual(NoteMarkdown.markdown(from: NoteMarkdown.attributed(from: markdown)), markdown, "opened again the same")
    }

    /// A row, then its row of dashes and Return: a table; a row typed under it and Return joins it.
    func testATypedTableBecomesATable() throws {
        try makeEditor("Intro\n")
        textView.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
        type("| a | b |")
        step { key("\n") }
        XCTAssertEqual(blockCount, 0)
        type("|---|---|")
        step { key("\n") }
        XCTAssertEqual(blockCount, 1)
        XCTAssertEqual(markdown, "Intro\n| a | b |\n|---|---|\n", "the table as typed")
        XCTAssertEqual(undo.undoActionName, "Insert Table")
        undoStep()
        XCTAssertEqual(markdown, "Intro\n| a | b |\n|---|---|")
        XCTAssertEqual(blockCount, 0)
        redoStep()
        type("| 1 | 2 |")
        step { key("\n") }
        XCTAssertEqual(blockCount, 1)
        XCTAssertEqual(markdown, "Intro\n| a | b |\n|---|---|\n| 1 | 2 |\n")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n| a | b |\n|---|---|\n| 1 | 2 |\n")
        undoStep()
        XCTAssertEqual(markdown, "Intro\n| a | b |\n|---|---|\n| 1 | 2 |")
        XCTAssertEqual(blockCount, 1)
    }

    // MARK: Marks as written (E6)

    func testNewItemsTakeTheMarkOfTheirList() throws {
        try makeEditor("* a")
        cursor(atEndOf: "a")
        step { key("\n") }
        type("b")
        XCTAssertEqual(markdown, "* a\n* b")
        step { controller.perform(.shift(deeper: true)) }
        XCTAssertEqual(markdown, "* a\n  * b", "indented, the mark stays")

        try makeEditor("1) a")
        cursor(atEndOf: "a")
        step { key("\n") }
        type("b")
        XCTAssertEqual(markdown, "1) a\n2) b")

        try makeEditor(">> c")
        cursor(atEndOf: "> c")
        type("d")
        XCTAssertEqual(markdown, ">> cd", "a nested quote is not rewritten")
        controller.isEditing = true
        textView.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertEqual(coordinator.cursorOffset(), 1, "at the quote's start: after its \">\"")
    }

    func testNumbersCountOnFromTheListsStart() throws {
        try makeEditor("5. a\n6. b")
        cursor(atEndOf: "a")
        step { key("\n") }
        type("x")
        XCTAssertEqual(markdown, "5. a\n6. x\n7. b")
        XCTAssertEqual(shown, "5.\ta\n6.\tx\n7.\tb")
        undoStep()
        undoStep()
        XCTAssertEqual(markdown, "5. a\n6. b")
        // Typed at a line's start: "3. " starts at 3, "1) " keeps its parenthesis, "* " its star.
        try makeEditor("")
        type("3. x")
        step { key("\n") }
        type("y")
        XCTAssertEqual(markdown, "3. x\n4. y")
        try makeEditor("")
        type("1) x")
        XCTAssertEqual(markdown, "1) x")
        try makeEditor("")
        type("+ x")
        XCTAssertEqual(markdown, "+ x")
        try makeEditor("")
        type("#### Four")
        XCTAssertEqual(markdown, "#### Four")
        XCTAssertEqual(cursorKind, .heading(4))
    }

    /// Checklist lines are written `- [ ] `/`- [x] ` whatever mark they were read with: `Todos.subtasks` reads the same
    /// subtasks from the note after an edit.
    func testSubtasksReadTheSameLinesAfterAnEdit() throws {
        let note = "Plan\n* [ ] a\n+ [x] b\n  - [ ] c\n1) step\n* item"
        try makeEditor(note)
        let before = Todos.subtasks(in: note)
        XCTAssertEqual(before.map(\.text), ["a", "b", "c"])
        cursor(atEndOf: "Plan")
        type("!")
        coordinator.flush()
        XCTAssertEqual(stored, "Plan!\n- [ ] a\n- [x] b\n  - [ ] c\n1) step\n* item")
        XCTAssertEqual(Todos.subtasks(in: stored), before)
    }

    // MARK: Keyboard shortcuts (E6)

    func testKeyCommandsHaveTitlesAndLeaveTheAppsShortcuts() throws {
        let items = NoteKeyCommands.items
        var seen = Set<String>()
        for item in items {
            XCTAssertFalse(item.title.isEmpty)
            XCTAssertTrue(seen.insert("\(item.modifiers.rawValue) \(item.input)").inserted, "\(item.title): its keys twice")
        }
        // ⌘1–⌘6, ⌘F, ⌘K, ⇧⌘K, ⌘N, ⇧⌘N, ⌘R, ⌘, are the app's.
        var app: [(String, UIKeyModifierFlags)] = (1...6).map { ("\($0)", .command) }
        app += [("f", .command), ("k", .command), ("k", [.command, .shift]), ("n", .command), ("n", [.command, .shift]), ("r", .command), (",", .command)]
        for (input, modifiers) in app {
            XCTAssertFalse(items.contains { $0.input == input && $0.modifiers == modifiers }, "\(input) is the app's")
        }
        XCTAssertEqual(Set(items.compactMap { if case .kind(let kind) = $0.action { kind.headingLevel } else { nil } }), [0, 1, 2, 3, 4, 5, 6])

        try makeEditor("- a\n- b")
        let commands = textView.keyCommands ?? []
        for item in items {
            XCTAssertTrue(commands.contains { $0.input == item.input && $0.modifierFlags == item.modifiers && $0.discoverabilityTitle == item.title },
                          "\(item.title) is a command of the text view")
        }
        cursor(atEndOf: "b")
        step { coordinator.performKeyCommand(.tab(deeper: true)) }
        XCTAssertEqual(markdown, "- a\n  - b")
        step { coordinator.performKeyCommand(.tab(deeper: false)) }
        XCTAssertEqual(markdown, "- a\n- b")
        let heading4 = UIKeyCommand(input: "4", modifierFlags: [.command, .alternate], action: #selector(NotePlatformTextView.performNoteKeyCommand(_:)))
        XCTAssertTrue(textView.canPerformAction(#selector(NotePlatformTextView.performNoteKeyCommand(_:)), withSender: heading4))
        step { textView.performNoteKeyCommand(heading4) }
        XCTAssertEqual(markdown, "- a\n#### b")
        textView.selectedRange = (shown as NSString).range(of: "a")
        step { coordinator.performKeyCommand(.inline("~~")) }
        XCTAssertEqual(markdown, "- ~~a~~\n#### b")
        textView.isEditable = false
        XCTAssertFalse((textView.keyCommands ?? []).contains { $0.action == #selector(NotePlatformTextView.performNoteKeyCommand(_:)) }, "none while it cannot be edited")
    }

    // MARK: What a step keeps

    func testAStepKeepsOnlyWhatChanged() {
        let font = NoteMarkdown.baseFont(kind: .paragraph)
        let old = NSAttributedString(string: "abc def ghi", attributes: [.font: font])
        let new = NSMutableAttributedString(attributedString: old)
        new.replaceCharacters(in: NSRange(location: 4, length: 3), with: "XY")
        let ranges = NoteUndo.changedRanges(from: old, to: new)
        XCTAssertEqual(ranges?.old, NSRange(location: 4, length: 3))
        XCTAssertEqual(ranges?.new, NSRange(location: 4, length: 2))
        XCTAssertNil(NoteUndo.changedRanges(from: old, to: NSAttributedString(attributedString: old)))
        // Only an attribute changed.
        let bold = NSMutableAttributedString(attributedString: old)
        bold.addAttribute(.font, value: NoteMarkdown.font(kind: .paragraph, bold: true, italic: false), range: NSRange(location: 8, length: 3))
        XCTAssertEqual(NoteUndo.changedRanges(from: old, to: bold)?.old, NSRange(location: 8, length: 3))
        // A long note: one changed line keeps a short piece.
        let long = NoteMarkdown.attributed(from: Array(repeating: "- [ ] item with some words", count: 500).joined(separator: "\n"))
        let again = NoteMarkdown.attributed(from: Array(repeating: "- [ ] item with some words", count: 500).joined(separator: "\n") + "!")
        let changed = NoteUndo.changedRanges(from: long, to: again)
        XCTAssertLessThan(changed?.new.length ?? .max, 5, "checkboxes loaded again count as the same")
    }
}
