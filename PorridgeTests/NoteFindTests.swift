import UIKit
import XCTest
@testable import Porridge

/// Find and Replace in a real text view (`NoteFind.swift`): matches are in the text as shown, a replacement keeps the
/// formatting it lands in and a link's address, never touches a list's mark or a code fence, Replace and Replace All
/// are one step of Undo each and are written at once, and a note that cannot be edited is only searched.
@MainActor
final class NoteFindTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!

    private func makeEditor(_ markdown: String, editable: Bool = true) throws {
        stored = markdown
        controller = NoteEditorController()
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored }, set: { [unowned self] in stored = $0 }), controller: controller)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 800))
        textView = NotePlatformTextView(usingTextLayoutManager: true)
        textView.frame = window.bounds
        textView.coordinator = coordinator
        textView.delegate = coordinator
        textView.isFindInteractionEnabled = true
        window.addSubview(textView)
        coordinator.textView = textView
        coordinator.load(markdown)
        controller.bind(coordinator)
        coordinator.observeAppEnd()
        textView.isEditable = editable
        window.makeKeyAndVisible()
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

    private var shown: String { textView.noteStorage?.string ?? "" }

    private func ranges(_ query: String) -> [NSRange] {
        coordinator.foundRanges(of: query, options: [.caseInsensitive])
    }

    private func textRange(_ range: NSRange) throws -> UITextRange {
        let start = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: range.location))
        let end = try XCTUnwrap(textView.position(from: start, offset: range.length))
        return try XCTUnwrap(textView.textRange(from: start, to: end))
    }

    /// One user action, as the run loop groups it in the app.
    private func step(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    private func undoStep() {
        undo.undo()
        coordinator.flush()
    }

    private func redoStep() {
        undo.redo()
        coordinator.flush()
    }

    func testReplaceInBoldTextKeepsItsMarksAndIsOneStepOfUndo() throws {
        let markdown = "Say **hello world** and _world_ now"
        try makeEditor(markdown)
        XCTAssertEqual(shown, "Say hello world and world now", "the marks are not in the text that is searched")
        XCTAssertTrue(ranges("**").isEmpty, "hidden marks are never found")
        let found = ranges("world")
        XCTAssertEqual(found.count, 2)
        // Replace (one) through the find session's selector.
        let first = try textRange(found[0])
        step { textView.noteReplaceFoundText(in: first, document: nil, withText: "there") }
        XCTAssertEqual(stored, "Say **hello there** and _world_ now", "written at once, bold kept")
        XCTAssertEqual(undo.undoActionName, "Replace")
        XCTAssertEqual(textView.selectedRange, NSRange(location: found[0].location, length: 5), "the replaced text is selected")
        undoStep()
        XCTAssertEqual(stored, markdown)
        XCTAssertFalse(undo.canUndo, "one step")
        redoStep()
        XCTAssertEqual(stored, "Say **hello there** and _world_ now")
    }

    func testReplaceAllInLinkTextLeavesTheAddress() throws {
        let markdown = "See [the docs](https://example.com/docs \"Docs\") and <https://docs.example.com> or docs"
        try makeEditor(markdown)
        XCTAssertFalse(shown.contains("example.com/docs"), "a link's address is not shown")
        step { textView.noteReplaceAll(queryString: "docs", options: UITextSearchOptions(), withText: "guide") }
        // The autolink shows its address as its text: that text is what is replaced there.
        XCTAssertEqual(stored, "See [the guide](https://example.com/docs \"Docs\") and <https://guide.example.com> or guide")
        XCTAssertEqual(undo.undoActionName, "Replace All")
        undoStep()
        XCTAssertEqual(stored, markdown, "Replace All is one step of Undo")
        XCTAssertFalse(undo.canUndo)
        redoStep()
        XCTAssertTrue(stored.contains("[the guide](https://example.com/docs \"Docs\")"))
    }

    func testReplaceAllWithFormattingAndTagsAsStored() throws {
        let markdown = "# cat\n\n- a ~~cat~~\n- ==cat== #cat\n\nNo cats here: `cat`"
        try makeEditor(markdown)
        var count = 0
        step { count = coordinator.replaceFound(coordinator.foundRanges(of: "cat", options: [], wholeWords: true), with: "dog", actionName: "Replace All") }
        XCTAssertEqual(count, 5, "\"cats\" is not the whole word")
        XCTAssertEqual(stored, "# dog\n\n- a ~~dog~~\n- ==dog== #dog\n\nNo cats here: `dog`")
        undoStep()
        XCTAssertEqual(stored, markdown)
    }

    func testListMarksCheckboxesAndFencesAreNotReplaced() throws {
        let markdown = "1. one\n2. two\n\n- [ ] do 1.\n\n```swift\nlet swift = 1.\n```"
        try makeEditor(markdown)
        let marks = ranges("1.")
        XCTAssertFalse(marks.isEmpty)
        // The number of the first item is a mark: it cannot be replaced, the "1." in the text can.
        let first = try XCTUnwrap(marks.first)
        XCTAssertFalse(coordinator.canReplaceFound(first))
        XCTAssertFalse(textView.noteShouldReplaceFoundText(in: try textRange(first), document: nil, withText: "x"))
        step { coordinator.replaceFound(marks, with: "x", actionName: "Replace All") }
        XCTAssertEqual(stored, "1. one\n2. two\n\n- [ ] do x\n\n```swift\nlet swift = x\n```")
        // The fence's language holds the block together: only the code's own word changes.
        let swift = ranges("swift")
        step { coordinator.replaceFound(swift, with: "kotlin", actionName: "Replace All") }
        XCTAssertEqual(stored, "1. one\n2. two\n\n- [ ] do x\n\n```swift\nlet kotlin = x\n```")
        // Nothing over a line's end.
        XCTAssertFalse(coordinator.canReplaceFound(NSRange(location: 0, length: (shown as NSString).range(of: "two").location + 1)))
    }

    func testViewOnlyIsOnlySearched() throws {
        let markdown = "Read **only** text"
        try makeEditor(markdown, editable: false)
        XCTAssertFalse(textView.noteSupportsTextReplacement)
        XCTAssertEqual(ranges("only").count, 1, "found")
        XCTAssertEqual(coordinator.replaceFound(ranges("only"), with: "x", actionName: "Replace All"), 0)
        textView.noteReplaceAll(queryString: "only", options: UITextSearchOptions(), withText: "x")
        XCTAssertEqual(stored, markdown)
        XCTAssertFalse(undo.canUndo)
        textView.isEditable = true
        XCTAssertTrue(textView.noteSupportsTextReplacement)
    }

    func testFindSessionSelectorsAndShortcuts() throws {
        try makeEditor("Text")
        for name in ["supportsTextReplacement", "shouldReplaceFoundTextInRange:inDocument:withText:",
                     "replaceFoundTextInRange:inDocument:withText:", "replaceAllOccurrencesOfQueryString:usingOptions:withText:"] {
            XCTAssertTrue(textView.responds(to: Selector(name)), name)
        }
        XCTAssertNotNil(textView.findInteraction)
        // ⌘F and ⌥⌘F are the app's (Search or Ask, Entry › Find in Note): the text view does not take them.
        XCTAssertFalse(textView.target(forAction: #selector(UIResponder.find(_:)), withSender: nil) as AnyObject? === textView)
        XCTAssertFalse(textView.target(forAction: #selector(UIResponder.findAndReplace(_:)), withSender: nil) as AnyObject? === textView)
    }

    func testFoundRangesByWords() {
        let text = "cat catalog bobcat Cat_x cat" as NSString
        XCTAssertEqual(NoteTextCoordinator.foundRanges(of: "cat", in: text, options: []).count, 4)
        XCTAssertEqual(NoteTextCoordinator.foundRanges(of: "cat", in: text, options: [.caseInsensitive]).count, 5)
        XCTAssertEqual(NoteTextCoordinator.foundRanges(of: "cat", in: text, options: [], wholeWords: true).map(\.location), [0, 25])
        XCTAssertEqual(NoteTextCoordinator.foundRanges(of: "cat", in: text, options: [], wordStarts: true).map(\.location), [0, 4, 25])
        XCTAssertEqual(NoteTextCoordinator.foundRanges(of: "aa", in: "aaaa", options: []).count, 2, "no overlaps")
    }
}
