import UIKit
import XCTest
@testable import Porridge

/// A tap into the text and typing on (finding of a UI run on the simulator, 2026-11-28: the last word, "recording",
/// was replaced by what was typed after a tap, as if it had been selected or composed). Each way the editor itself sets
/// the cursor or the text around such a tap, with a real text view: none may leave a selection or a word being composed
/// that the next key replaces.
@MainActor
final class EditorTapTypingTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!

    private func makeEditor(_ markdown: String) {
        coordinator?.stopObserving()
        stored = markdown
        controller = NoteEditorController()
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored }, set: { [unowned self] in stored = $0 }),
                                          controller: controller)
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
    }

    override func tearDown() {
        coordinator?.stopObserving()
        window = nil
        super.tearDown()
    }

    private func key(_ text: String) {
        if coordinator.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: text) {
            textView.insertText(text)
        }
    }

    private func type(_ text: String) {
        for character in text { key(String(character)) }
    }

    /// The tap handler's own part (boxes, tables, links to entries, links) at a point of the text, then the selection the
    /// text view gives it, as UIKit calls the delegate.
    private func tap(at index: Int) {
        let point: CGPoint
        if let frame = coordinator.frame(ofCharacterAt: max(0, index - 1)) {
            point = CGPoint(x: frame.maxX + 1, y: frame.midY)
        } else {
            point = CGPoint(x: 10, y: 10)
        }
        XCTAssertFalse(coordinator.toggleCheckbox(near: index, at: point))
        XCTAssertFalse(coordinator.tapBlock(near: index, at: point))
        XCTAssertFalse(coordinator.tapEntryLink(near: index, at: point))
        XCTAssertFalse(coordinator.tapLink(near: index, at: point))
        textView.selectedRange = NSRange(location: index, length: 0)
        coordinator.selectionChanged()
    }

    func testTypingAfterATapAtTheEndAppends() {
        makeEditor("")
        textView.becomeFirstResponder()
        type("Words before recording")
        coordinator.flush()
        textView.resignFirstResponder()
        XCTAssertEqual(stored, "Words before recording")
        // Again into the text: below its one line (the end) and right after the last word.
        textView.becomeFirstResponder()
        tap(at: (textView.text as NSString).length)
        XCTAssertEqual(textView.selectedRange.length, 0)
        type(" mid")
        coordinator.flush()
        XCTAssertEqual(stored, "Words before recording mid")
    }

    func testAFormattedSpanLeavesNoSelection() {
        // A span closed right before (formatTypedSpan sets the cursor) and a tap after it.
        makeEditor("")
        textView.becomeFirstResponder()
        type("Words before **recording**")
        XCTAssertEqual(textView.text, "Words before recording")
        XCTAssertEqual(textView.selectedRange, NSRange(location: 22, length: 0))
        coordinator.flush()
        textView.resignFirstResponder()
        textView.becomeFirstResponder()
        tap(at: 22)
        type(" mid")
        coordinator.flush()
        XCTAssertEqual(stored, "Words before **recording** mid")
    }

    /// The finding's likely way: a word still being composed (marked text, as the keyboard holds the word it may
    /// correct) when the editor puts a text in from outside (`load`: the note changed while typing, a merge). The
    /// replaced text must not keep a marked range over the old place, else the next key replaces that word.
    func testALoadEndsAWordBeingComposed() {
        makeEditor("Words before ")
        textView.becomeFirstResponder()
        textView.selectedRange = NSRange(location: 13, length: 0)
        textView.setMarkedText("recording", selectedRange: NSRange(location: 9, length: 0))
        XCTAssertNotNil(textView.markedTextRange)
        coordinator.load("Words before recording")
        XCTAssertNil(textView.markedTextRange, "a text loaded ends the composing")
        XCTAssertEqual(textView.selectedRange.length, 0)
        textView.selectedRange = NSRange(location: 22, length: 0)
        type(" mid")
        coordinator.flush()
        XCTAssertEqual(stored, "Words before recording mid")
    }

    /// The same for the editor's own changes of a whole paragraph while a word is composed elsewhere: the typed span is
    /// not formatted then (marked text), and a recolor keeps the text.
    func testComposingIsNeverFormattedOver() {
        makeEditor("")
        textView.becomeFirstResponder()
        type("a **b*")
        textView.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0))
        coordinator.typedMarkEnd = textView.selectedRange.location
        coordinator.didChange()
        XCTAssertNotNil(textView.markedTextRange, "nothing formatted over the composed text")
        textView.unmarkText()
        XCTAssertEqual(NoteMarkdown.markdown(from: textView.noteStorage!), "a **b**")
    }
}
