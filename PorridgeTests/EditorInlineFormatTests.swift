import UIKit
import XCTest
@testable import Porridge

/// Struck through, highlighted and code in a real text view: spans formatted as their closing mark is typed (one step
/// of Undo that leaves the marks as typed), the toggles of the format menu, the cursor in the Markdown (dictation, AI
/// rewrite, templates) and the time a key takes in a long note.
@MainActor
final class EditorInlineFormatTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!

    private func makeEditor(_ markdown: String) throws {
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

    private func step(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    /// Keys as the keyboard sends them, each a step of its own.
    private func type(_ text: String) {
        for character in text {
            step {
                let key = String(character)
                if coordinator.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: key) {
                    textView.insertText(key)
                }
            }
        }
    }

    private var shown: String { textView.text }
    private var markdown: String { NoteMarkdown.markdown(from: textView.noteStorage!) }
    private var caret: Int { textView.selectedRange.location }

    private func attribute(_ key: NSAttributedString.Key, at text: String) -> Any? {
        let range = (shown as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return textView.noteStorage!.attribute(key, at: range.location, effectiveRange: nil)
    }

    private func endOfText() {
        textView.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
    }

    private func undoStep() {
        coordinator.flush()
        undo.undo()
        coordinator.flush()
    }

    // MARK: Formatting as it is typed

    func testTypingTheClosingMarkFormatsTheSpan() throws {
        for (typed, word, key, mark) in [
            ("~~gone~~", "gone", NSAttributedString.Key.noteStrike, "Strikethrough"),
            ("==this==", "this", .noteHighlight, "Highlight"),
            ("`let x`", "let x", .noteCode, "Code"),
        ] {
            try makeEditor("Note\n")
            endOfText()
            type("a " + typed)
            XCTAssertEqual(shown, "Note\na " + word, typed)
            XCTAssertNotNil(attribute(key, at: word), typed)
            XCTAssertEqual(caret, (shown as NSString).length, "the cursor after the span")
            XCTAssertEqual(undo.undoActionName, mark)
            // Typed on: without the format.
            type(" b")
            XCTAssertEqual(markdown, "Note\na " + typed + " b")
            XCTAssertNil(attribute(key, at: " b"), typed)
            coordinator.flush()
            XCTAssertEqual(stored, "Note\na " + typed + " b")
        }
    }

    func testBoldAndItalicFormatAsTheyAreTyped() throws {
        try makeEditor("")
        type("x **bold**")
        XCTAssertEqual(shown, "x bold")
        XCTAssertEqual(NoteMarkdown.isBold(try XCTUnwrap(attribute(.font, at: "bold") as? UIFont)), true)
        type(" _it_ and ***both***")
        XCTAssertEqual(shown, "x bold it and both")
        XCTAssertEqual(markdown, "x **bold** _it_ and ***both***")
        let font = try XCTUnwrap(attribute(.font, at: "both") as? UIFont)
        XCTAssertTrue(NoteMarkdown.isBold(font) && NoteMarkdown.isItalic(font))
        type("!")
        XCTAssertFalse(NoteMarkdown.isBold(try XCTUnwrap(attribute(.font, at: "!") as? UIFont)), "typed on plain")
    }

    func testUndoBringsBackTheMarksAsTyped() throws {
        try makeEditor("")
        type("a ~~x~~")
        XCTAssertEqual(shown, "a x")
        undoStep()
        XCTAssertEqual(shown, "a ~~x~~", "the marks as typed, the last key included")
        XCTAssertNil(attribute(.noteStrike, at: "x"))
        XCTAssertEqual(caret, 7)
        // Typing on does not format them again.
        type(" b")
        XCTAssertEqual(shown, "a ~~x~~ b")
        XCTAssertEqual(stored, "a ~~x~~")
        coordinator.flush()
        XCTAssertEqual(stored, "a ~~x~~ b")
        // Redo after Undo formats again.
        try makeEditor("")
        type("==y==")
        undoStep()
        XCTAssertEqual(shown, "==y==")
        undo.redo()
        XCTAssertEqual(shown, "y")
        XCTAssertNotNil(attribute(.noteHighlight, at: "y"))
    }

    func testNoFormattingInCodeAddressesOrWithoutAPair() throws {
        try makeEditor("```\n\n```")
        textView.selectedRange = NSRange(location: 4, length: 0)
        type("**x**")
        XCTAssertEqual(markdown, "```\n**x**\n```", "a code block keeps its marks")
        try makeEditor("")
        type("`a **b**")
        XCTAssertEqual(shown, "`a b", "an open backtick is text; bold after it is bold")
        type("`")
        XCTAssertEqual(shown, "a **b**", "the code span takes the stars as text")
        XCTAssertNotNil(attribute(.noteCode, at: "**b**"))
        try makeEditor("")
        type("see https://x.com/a_b_ and a == b")
        XCTAssertEqual(shown, "see https://x.com/a_b_ and a == b")
        try makeEditor("")
        type("2 * 3 * 4 and snake_case_x")
        XCTAssertEqual(shown, "2 * 3 * 4 and snake_case_x")
    }

    func testFormattingInAListItemKeepsTheItem() throws {
        try makeEditor("- [ ] task\n- item")
        endOfText()
        type(" ==now==")
        XCTAssertEqual(markdown, "- [ ] task\n- item ==now==")
        XCTAssertTrue(shown.hasSuffix("\n•\titem now"), shown)
        XCTAssertEqual(coordinator.kind(of: coordinator.paragraphRange(at: caret)).0, .bullet)
    }

    // MARK: Toggles

    func testTogglesWrapTheSelectionAndTakeItOff() throws {
        try makeEditor("one two three")
        textView.selectedRange = (shown as NSString).range(of: "two")
        step { controller.perform(.toggleInline("~~")) }
        XCTAssertEqual(markdown, "one ~~two~~ three")
        XCTAssertEqual(undo.undoActionName, "Strikethrough")
        step { controller.perform(.toggleInline("==")) }
        XCTAssertEqual(markdown, "one ~~==two==~~ three")
        step { controller.perform(.toggleInline("~~")) }
        XCTAssertEqual(markdown, "one ==two== three")
        textView.selectedRange = (shown as NSString).range(of: "three")
        step { controller.perform(.toggleInline("`")) }
        XCTAssertEqual(markdown, "one ==two== `three`")
        XCTAssertEqual(undo.undoActionName, "Code")
        // The cursor in a span (no selection): its format goes.
        textView.selectedRange = NSRange(location: (shown as NSString).range(of: "two").location + 1, length: 0)
        step { controller.perform(.toggleInline("==")) }
        XCTAssertEqual(markdown, "one two `three`")
        // At the end of a span: only what is typed next is without it.
        endOfText()
        step { controller.perform(.toggleInline("`")) }
        type("!")
        XCTAssertEqual(markdown, "one two `three`!")
        textView.selectedRange = NSRange(location: (shown as NSString).range(of: "three").location + 2, length: 0)
        step { controller.perform(.toggleInline("`")) }
        XCTAssertEqual(markdown, "one two three!")
        undoStep()
        XCTAssertEqual(markdown, "one two `three`!")
        coordinator.flush()
        XCTAssertEqual(stored, "one two `three`!")
    }

    func testToggleWithoutSelectionIsForWhatIsTypedNext() throws {
        try makeEditor("a ")
        endOfText()
        step { controller.perform(.toggleInline("~~")) }
        type("gone")
        step { controller.perform(.toggleInline("~~")) }
        type(" kept")
        XCTAssertEqual(markdown, "a ~~gone~~ kept")
        step { controller.perform(.toggleInline("`")) }
        type("x")
        XCTAssertEqual(markdown, "a ~~gone~~ kept`x`")
    }

    func testAKindKeepsCodeAndHighlight() throws {
        try makeEditor("a `code` ==mark==")
        textView.selectedRange = NSRange(location: 0, length: 0)
        step { controller.perform(.setKind(.heading(2))) }
        XCTAssertEqual(markdown, "## a `code` ==mark==")
        XCTAssertNotNil(attribute(.backgroundColor, at: "code"))
        XCTAssertNotNil(attribute(.backgroundColor, at: "mark"))
        let font = try XCTUnwrap(attribute(.font, at: "code") as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    }

    // MARK: The cursor in the Markdown

    func testTheCursorCountsTheNewHiddenMarks() throws {
        let text = "a ~~gone~~ ==hi== `co de` **~~x~~** end"
        try makeEditor(text)
        controller.isEditing = true
        func offset(after visible: String) -> Int {
            let range = (shown as NSString).range(of: visible)
            textView.selectedRange = NSRange(location: range.location + range.length, length: 0)
            return coordinator.cursorOffset()
        }
        XCTAssertEqual(String(text.prefix(offset(after: "go"))), "a ~~go")
        XCTAssertEqual(String(text.prefix(offset(after: "gone"))), "a ~~gone")
        XCTAssertEqual(String(text.prefix(offset(after: "gone h"))), "a ~~gone~~ ==h")
        XCTAssertEqual(String(text.prefix(offset(after: "co"))), "a ~~gone~~ ==hi== `co")
        XCTAssertEqual(String(text.prefix(offset(after: "co de x"))), "a ~~gone~~ ==hi== `co de` **~~x")
        XCTAssertEqual(String(text.prefix(offset(after: "x e"))), "a ~~gone~~ ==hi== `co de` **~~x~~** e")
    }

    // MARK: Speed

    func testAKeyInALongNoteIsQuick() throws {
        let long = EditorRoundTripTests.longText()
        XCTAssertGreaterThan(long.utf16.count, 50_000)
        try makeEditor(long + "\n\nLast line ")
        endOfText()
        // A plain key, then the closing mark of a span.
        var plain: [TimeInterval] = [], closing: [TimeInterval] = []
        for round in 0..<5 {
            var started = Date()
            type("w")
            plain.append(Date().timeIntervalSince(started))
            type(" ~~s\(round)~")
            started = Date()
            type("~")
            closing.append(Date().timeIntervalSince(started))
        }
        XCTAssertTrue(markdown.hasSuffix("Last line w ~~s0~~w ~~s1~~w ~~s2~~w ~~s3~~w ~~s4~~"))
        let plainMS = Int(plain.sorted()[2] * 1000), closingMS = Int(closing.sorted()[2] * 1000)
        print("EditorInlineFormat: \(long.utf16.count) characters, a plain key \(plainMS) ms, a closing mark \(closingMS) ms (median of 5)")
        XCTAssertLessThan(closing.sorted()[2], 0.25)
    }
}
