import UIKit
import XCTest
@testable import Porridge

/// What is typed shows at once as opening the note shows it (owner check of 2026-11-28): an indented code line, an
/// entity, an image with a web address, an escape, a reference link, a callout; each a step of Undo of its own, the
/// Markdown exactly as typed. A ticked box reaches the note at once and asks to be stored.
@MainActor
final class EditorTypedFormatTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var writes = 0
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!

    private func makeEditor(_ markdown: String) throws {
        coordinator?.stopObserving()
        undo?.removeAllActions()
        undo?.groupsByEvent = true
        stored = markdown
        writes = 0
        controller = NoteEditorController()
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored },
                                                                set: { [unowned self] in stored = $0; writes += 1 }), controller: controller)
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
        undo = try XCTUnwrap(textView.undoManager)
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

    private func type(_ text: String) {
        for character in text { step { key(String(character)) } }
    }

    private func key(_ text: String) {
        if coordinator.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: text) {
            textView.insertText(text)
        }
    }

    private var screen: String { textView.text }

    private var markdown: String { NoteMarkdown.markdown(from: textView.noteStorage!) }

    private func undoStep() {
        coordinator.flush()
        undo.undo()
        coordinator.flush()
    }

    private func redoStep() {
        undo.redo()
        coordinator.flush()
    }

    private func typeAtEnd(_ text: String) {
        textView.selectedRange = NSRange(location: textView.noteStorage!.length, length: 0)
        coordinator.selectionChanged()
        type(text)
    }

    private func attribute(_ key: NSAttributedString.Key, at text: String) -> Any? {
        let range = (screen as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return textView.noteStorage!.attribute(key, at: range.location, effectiveRange: nil)
    }

    private func isMonospaced(at text: String) -> Bool {
        (attribute(.font, at: text) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true
    }

    /// The text as typed against the same Markdown opened: the same characters, the same kind of each paragraph and the
    /// same marks.
    private func assertShownAsOpened(file: StaticString = #filePath, line: UInt = #line) {
        coordinator.flush()
        let opened = NoteMarkdown.attributed(from: stored)
        let live = textView.noteStorage!
        XCTAssertEqual(live.string, opened.string, "typed: \(stored)", file: file, line: line)
        guard live.length == opened.length else { return }
        let keys: [NSAttributedString.Key] = [.noteBlock, .noteCodeKind, .noteEntity, .noteEscape, .noteImageSymbol, .noteLink, .noteLinkURL,
                                              .noteCallout, .noteCalloutKind, .noteFootnote, .noteMath]
        for i in 0..<live.length {
            for key in keys where (live.attribute(key, at: i, effectiveRange: nil) == nil) != (opened.attribute(key, at: i, effectiveRange: nil) == nil) {
                XCTFail("\(key.rawValue) differs at \(i) of \(live.string.debugDescription): typed \(String(describing: live.attribute(key, at: i, effectiveRange: nil))), opened \(String(describing: opened.attribute(key, at: i, effectiveRange: nil)))", file: file, line: line)
                return
            }
        }
    }

    // MARK: - Indented code

    func testIndentedCodeIsCodeAsItIsTyped() throws {
        try makeEditor("Intro\n\n")
        typeAtEnd("    l")
        XCTAssertEqual(attribute(.noteCodeKind, at: "l") as? String, "indented", "the first letter makes the line code")
        XCTAssertTrue(isMonospaced(at: "l"))
        XCTAssertEqual(undo.undoActionName, "Insert Code Block")
        // Undo takes back the code, not the letter; Redo brings it back.
        undoStep()
        XCTAssertNil(attribute(.noteCodeKind, at: "l"))
        XCTAssertEqual(stored, "Intro\n\n    l")
        redoStep()
        XCTAssertEqual(attribute(.noteCodeKind, at: "l") as? String, "indented")
        XCTAssertEqual(stored, "Intro\n\n    l")
        // Typed on: code; Return keeps the line's whitespace, an empty line of it ends the block.
        typeAtEnd("et a = 1\nb")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\n    let a = 1\n    b")
        XCTAssertTrue(isMonospaced(at: "b"))
        assertShownAsOpened()
        type("\n\ntext")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\n    let a = 1\n    b\ntext")
        // A tab, the note's start, after a heading.
        for (before, typed) in [("", "    x"), ("# Head\n", "    x"), ("```\na\n```\n", "    x")] {
            try makeEditor(before)
            typeAtEnd(typed)
            XCTAssertEqual(attribute(.noteCodeKind, at: "x") as? String, "indented", "\(before.debugDescription) + \(typed.debugDescription)")
            assertShownAsOpened()
        }
    }

    func testIndentedTextThatIsNoCodeStaysText() throws {
        // Under a line of text (it goes on with the paragraph), in a list item, under a footnote, typed on after Undo.
        for (before, typed) in [("Text\n", "    x"), ("- item\n\n", "    x"), ("[^1]: note\n\n", "    x"), ("Intro\n\n", "   x")] {
            try makeEditor(before)
            typeAtEnd(typed)
            XCTAssertNil(attribute(.noteCodeKind, at: "x"), "\(before.debugDescription) + \(typed.debugDescription)")
            XCTAssertNotEqual(undo.undoActionName, "Insert Code Block")
        }
        try makeEditor("Intro\n\n")
        typeAtEnd("    a")
        undoStep()
        type("b c")
        XCTAssertNil(attribute(.noteCodeKind, at: "ab"), "typing on after Undo leaves the line text")
    }

    // MARK: - Entities, escapes, web images

    func testAnEntityShowsItsCharacterAsItIsTyped() throws {
        try makeEditor("")
        type("Fish &amp;")
        XCTAssertEqual(screen, "Fish &")
        XCTAssertEqual(undo.undoActionName, "Character")
        undoStep()
        XCTAssertEqual(screen, "Fish &amp;")
        XCTAssertEqual(stored, "Fish &amp;")
        redoStep()
        XCTAssertEqual(screen, "Fish &")
        type(" chips &copy; &unknown; x")
        coordinator.flush()
        XCTAssertEqual(stored, "Fish &amp; chips &copy; &unknown; x", "typed on after it: plain text, the Markdown as typed")
        XCTAssertEqual(screen, "Fish & chips © &unknown; x")
        XCTAssertNil(attribute(.noteEntity, at: " chips"))
        assertShownAsOpened()
        // Not in code.
        try makeEditor("")
        type("`&amp;` x")
        XCTAssertEqual(screen, "&amp; x")
    }

    func testAnEscapeHidesItsBackslashAsItIsTyped() throws {
        try makeEditor("")
        type("a \\*b\\* c")
        coordinator.flush()
        XCTAssertEqual(stored, "a \\*b\\* c")
        XCTAssertEqual(screen, "a *b* c", "no italic, no backslash")
        assertShownAsOpened()
        try makeEditor("")
        type("\\#")
        XCTAssertEqual(undo.undoActionName, "Escape")
        undoStep()
        XCTAssertEqual(screen, "\\#")
        redoStep()
        XCTAssertEqual(screen, "#")
        XCTAssertEqual(stored, "\\#")
    }

    func testAWebImageShowsItsSymbolAsItIsTyped() throws {
        try makeEditor("")
        type("Look ![cat](https://x.y/c.png)")
        XCTAssertEqual(screen, "Look \u{FFFC}cat")
        XCTAssertEqual(attribute(.noteLinkURL, at: "cat") as? String, "https://x.y/c.png")
        XCTAssertEqual(undo.undoActionName, "Insert Image")
        XCTAssertEqual(textView.selectedRange.location, (screen as NSString).length, "the cursor after the image")
        undoStep()
        XCTAssertEqual(screen, "Look ![cat](https://x.y/c.png)")
        redoStep()
        XCTAssertEqual(screen, "Look \u{FFFC}cat")
        type(" here **b**")
        coordinator.flush()
        XCTAssertEqual(stored, "Look ![cat](https://x.y/c.png) here **b**")
        XCTAssertNil(attribute(.noteLinkURL, at: " here"), "typed on after it: no link")
        assertShownAsOpened()
        // An image of a file name stays as typed (no step).
        try makeEditor("")
        type("![alt](pic.png)")
        XCTAssertEqual(screen, "![alt](pic.png)")
        XCTAssertNotEqual(undo.undoActionName, "Insert Image")
    }

    // MARK: - Reference links, callouts

    func testAReferenceLinkIsALinkAsItIsTyped() throws {
        try makeEditor("[d]: https://x.y\n\n")
        typeAtEnd("See [a][d] x and [d] **b**")
        coordinator.flush()
        XCTAssertEqual(stored, "[d]: https://x.y\n\nSee [a][d] x and [d] **b**")
        XCTAssertEqual(attribute(.noteLinkURL, at: "a x") as? String, "https://x.y")
        XCTAssertNil(attribute(.noteLinkURL, at: " x"))
        assertShownAsOpened()
        // Without its definition: as typed.
        try makeEditor("")
        type("See [a][d] x")
        XCTAssertEqual(screen, "See [a][d] x")
    }

    func testACalloutIsACalloutAsItIsTyped() throws {
        try makeEditor("Before\n")
        typeAtEnd("> [!tip]")
        XCTAssertEqual(attribute(.noteCalloutKind, at: "\u{FFFC}") as? String, "tip")
        XCTAssertEqual(undo.undoActionName, "Insert Callout")
        type(" Title\nbody")
        coordinator.flush()
        XCTAssertEqual(stored, "Before\n> [!tip] Title\n> body")
        XCTAssertEqual(attribute(.noteCalloutKind, at: "body") as? String, "tip")
        assertShownAsOpened()
        // Undo back to the mark as typed.
        for _ in 0..<12 where screen.contains("\u{FFFC}") { undoStep() }
        XCTAssertEqual(stored, "Before\n> [!tip]")
        XCTAssertEqual(screen, "Before\n[!tip]")
        // A quote's later line stays a quote; an existing quote below becomes the callout's.
        try makeEditor("> first\n")
        typeAtEnd("[!note]")
        XCTAssertNil(attribute(.noteCallout, at: "[!note]"))
        try makeEditor("> \n> body")
        textView.selectedRange = NSRange(location: 0, length: 0)
        type("[!warning]")
        coordinator.flush()
        XCTAssertEqual(stored, "> [!warning]\n> body")
        XCTAssertEqual(attribute(.noteCalloutKind, at: "body") as? String, "warning")
    }

    // MARK: - A ticked box is stored at once

    func testATickReachesTheNoteAtOnce() throws {
        try makeEditor("- [ ] milk\n- [ ] eggs")
        let box = (screen as NSString).range(of: "\u{FFFC}").location
        let frame = try XCTUnwrap(coordinator.frame(ofCharacterAt: box))
        var ticked = false
        step { ticked = coordinator.toggleCheckbox(near: box, at: CGPoint(x: frame.midX, y: frame.midY)) }
        XCTAssertTrue(ticked)
        XCTAssertEqual(stored, "- [x] milk\n- [ ] eggs", "written without waiting for a pause")
        XCTAssertFalse(coordinator.hasPendingCommit)
        XCTAssertTrue(controller.takeSaveRequest(), "the screen is asked to store it")
        XCTAssertFalse(controller.takeSaveRequest(), "once")
        // Typing still waits for its pause and asks for no storing.
        textView.selectedRange = NSRange(location: (screen as NSString).range(of: "eggs").location + 4, length: 0)
        type("!")
        XCTAssertTrue(coordinator.hasPendingCommit)
        XCTAssertFalse(controller.takeSaveRequest())
    }

    // MARK: - Typed text is stored soon

    func testTypedTextIsStoredSoonAndOnResigningActive() throws {
        try makeEditor("Start")
        var saves = 0
        controller.store = { saves += 1 }
        controller.storeDelay = .milliseconds(300)
        typeAtEnd(" one")
        XCTAssertEqual(saves, 0, "no save per key")
        coordinator.flush()
        XCTAssertEqual(stored, "Start one")
        XCTAssertTrue(controller.hasPlannedStore)
        // More typing within the delay: still one save.
        type(" two")
        coordinator.flush()
        // Until the planned save ran (a busy simulator can be later than the delay; at most 5 s).
        let deadline = Date().addingTimeInterval(5)
        while saves == 0 || controller.hasPlannedStore, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(saves, 1, "one save for both, within the delay")
        XCTAssertFalse(controller.hasPlannedStore)
        // The app resigns active: what is pending reaches the note and is stored at once.
        type(" three")
        XCTAssertTrue(coordinator.hasPendingCommit)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertEqual(stored, "Start one two three")
        XCTAssertEqual(saves, 2)
        XCTAssertFalse(controller.hasPlannedStore)
        // Nothing typed: nothing planned.
        coordinator.flush()
        XCTAssertFalse(controller.hasPlannedStore)
    }

    // MARK: - A box typed after a list's mark

    func testABoxTypedInAListItemMakesAChecklistItem() throws {
        // Key by key, as a keyboard types it: "- " becomes a bullet first, then "[ ] " its box.
        for (typed, markdown, checked) in [("- [ ] box", "- [ ] box", false), ("* [ ] box", "- [ ] box", false),
                                          ("- [x] box", "- [x] box", true), ("1. [ ] box", "1. [ ] box", false),
                                          ("3) [X] box", "3) [x] box", true)] {
            try makeEditor("Intro\n")
            typeAtEnd(typed)
            coordinator.flush()
            XCTAssertEqual(stored, "Intro\n" + markdown, typed)
            XCTAssertEqual(attribute(.noteChecked, at: "\u{FFFC}") as? Bool, checked, typed)
            XCTAssertTrue(screen.hasSuffix("\u{FFFC}box"), "\(typed): \(screen.debugDescription)")
            assertShownAsOpened()
        }
        // One step of Undo: the item with its "[ ] " as typed; Redo the box again.
        try makeEditor("")
        type("- [ ] ")
        XCTAssertEqual(undo.undoActionName, "Format")
        undoStep()
        XCTAssertEqual(stored, "- [ ] ")
        XCTAssertNil(attribute(.noteChecked, at: "["), "a bullet with its text as typed")
        redoStep()
        XCTAssertEqual(stored, "- [ ] ")
        XCTAssertNotNil(attribute(.noteChecked, at: "\u{FFFC}"))
        type("milk")
        coordinator.flush()
        XCTAssertEqual(stored, "- [ ] milk")
        // Not later in an item's text, nor an escaped bracket.
        try makeEditor("")
        type("- a [ ] b")
        XCTAssertNil(attribute(.noteChecked, at: "a"))
    }

    // MARK: - Math blocks, definitions below, callout titles

    func testAMathBlockIsShownAsItsClosingIsTyped() throws {
        try makeEditor("Intro\n\n")
        typeAtEnd("$$\nx^2 + *y*\n$")
        XCTAssertNil(attribute(.noteCodeKind, at: "x^2"), "not before the block is closed")
        type("$")
        XCTAssertEqual(attribute(.noteCodeKind, at: "x^2") as? String, "math")
        XCTAssertEqual(screen, "Intro\n\n$$\nx^2 + *y*\n$$", "as typed, its stars no marks")
        XCTAssertEqual(undo.undoActionName, "Insert Math Block")
        undoStep()
        XCTAssertNil(attribute(.noteCodeKind, at: "x^2"))
        XCTAssertEqual(stored, "Intro\n\n$$\nx^2 + *y*\n$$")
        redoStep()
        XCTAssertEqual(attribute(.noteCodeKind, at: "x^2") as? String, "math")
        // Return on the closing line leaves the block.
        type("\nafter")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\n$$\nx^2 + *y*\n$$\nafter")
        XCTAssertNil(attribute(.noteCodeKind, at: "after"))
        assertShownAsOpened()
        // An empty line between: no block.
        try makeEditor("")
        type("$$\n\nx\n$$")
        XCTAssertNil(attribute(.noteCodeKind, at: "x"))
    }

    func testADefinitionTypedBelowItsReferencesMakesThemLinks() throws {
        try makeEditor("See [the site][d] and [d].\n\n")
        XCTAssertEqual(screen, "See [the site][d] and [d].\n\n")
        typeAtEnd("[d]: https://x.y")
        XCTAssertEqual(screen, "See the site and d.\n\n[d]: https://x.y")
        XCTAssertEqual(attribute(.noteLinkURL, at: "the site") as? String, "https://x.y", "the whole address, typed on after the first letter")
        type(" ")
        coordinator.flush()
        XCTAssertEqual(stored, "See [the site][d] and [d].\n\n[d]: https://x.y ")
        assertShownAsOpened()
        // One step of Undo brings back the references as typed (typing on does not set them again); Redo the links.
        for _ in 0..<30 where undo.undoActionName != "Add Link" { undoStep() }
        XCTAssertEqual(undo.undoActionName, "Add Link")
        undoStep()
        XCTAssertTrue(screen.hasPrefix("See [the site][d]"), screen)
        redoStep()
        XCTAssertTrue(screen.hasPrefix("See the site and d."), screen)
        // The definition taken away: text again, one step.
        try makeEditor("See [a][d].\n[d]: https://x.y")
        XCTAssertEqual(screen.components(separatedBy: "\n").first, "See a.")
        textView.selectedRange = NSRange(location: (screen as NSString).length, length: 0)
        for _ in 0..<11 { backspace() }
        coordinator.flush()
        XCTAssertEqual(stored, "See [a][d].\n[d]: ")
        XCTAssertEqual(screen, "See [a][d].\n[d]: ")
        XCTAssertEqual(undo.undoActionName, "Remove Link")
        assertShownAsOpened()
    }

    /// A reference whose text is one letter (`[a][d]` shows "a"): the definition typed right under it makes it a link to
    /// the whole address (before, a shown line under three characters was passed over, so the link kept the address of
    /// the first letter typed, "h", and stayed a link when the definition was taken away; found on the Mac).
    func testAShortReferenceFollowsItsDefinition() throws {
        try makeEditor("")
        type("[a][d]\n[d]: https://example.com")
        XCTAssertEqual(screen, "a\n[d]: https://example.com")
        XCTAssertEqual(attribute(.noteLinkURL, at: "a") as? String, "https://example.com")
        // Return: the definition's address no longer under the cursor, as opened.
        type("\n")
        coordinator.flush()
        XCTAssertEqual(stored, "[a][d]\n[d]: https://example.com\n")
        assertShownAsOpened()
        // The definition taken away: "[a][d]" as typed again, one step "Remove Link".
        for _ in 0...("https://example.com" as NSString).length { backspace() }
        XCTAssertEqual(screen, "[a][d]\n[d]: ")
        XCTAssertNil(attribute(.noteLinkURL, at: "[a]"))
        XCTAssertEqual(undo.undoActionName, "Remove Link")
        coordinator.flush()
        XCTAssertEqual(stored, "[a][d]\n[d]: ")
    }

    private func backspace() {
        step {
            let range = NSRange(location: textView.selectedRange.location - 1, length: 1)
            if coordinator.textView(textView, shouldChangeTextIn: range, replacementText: "") { textView.deleteBackward() }
        }
    }

    private func calloutHasLabel() -> Bool? {
        attribute(.noteCalloutLabel, at: "\u{FFFC}") as? Bool
    }

    func testACalloutsTitleTakesTheNameAway() throws {
        try makeEditor("")
        type("> [!tip]")
        XCTAssertEqual(calloutHasLabel(), true, "no title yet: the kind's name")
        type(" Plan")
        XCTAssertEqual(calloutHasLabel(), false, "a title of its own")
        XCTAssertEqual(NoteMarkdown.attributed(from: "> [!tip] Plan").attribute(.noteCalloutLabel, at: 0, effectiveRange: nil) as? Bool, false)
        // Deleted again: the name is back; Undo of the typing too.
        for _ in 0..<4 { backspace() }
        XCTAssertEqual(calloutHasLabel(), true)
        undoStep()
        XCTAssertEqual(calloutHasLabel(), false)
        coordinator.flush()
        XCTAssertTrue(stored.hasPrefix("> [!tip] P"), stored)
        // Insert › Callout, then a title typed on its first line.
        try makeEditor("Text")
        textView.selectedRange = NSRange(location: 4, length: 0)
        step { controller.perform(.insertCallout("warning")) }
        XCTAssertEqual(calloutHasLabel(), true)
        let icon = (screen as NSString).range(of: "\u{FFFC}").location
        textView.selectedRange = NSRange(location: icon + 1, length: 0)
        coordinator.selectionChanged()
        type("Careful")
        XCTAssertEqual(calloutHasLabel(), false)
        coordinator.flush()
        XCTAssertTrue(stored.contains("> [!warning]Careful") || stored.contains("> [!warning] Careful"), stored)
    }
}
