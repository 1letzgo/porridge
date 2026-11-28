import UIKit
import XCTest
@testable import Porridge

/// Links in a real text view: `[text](url)` made a link as its `)` is typed (one step of Undo), typing inside and after
/// a link, bare addresses colored once a space follows, Add/Edit/Remove Link, an address pasted over a selection, the
/// cursor in the Markdown over hidden link marks, and what a tap or Open Link opens.
@MainActor
final class EditorLinkTests: XCTestCase {
    private var window: UIWindow!
    private var stored = ""
    private var writes = 0
    private var textView: NotePlatformTextView!
    private var coordinator: NoteTextCoordinator!
    private var controller: NoteEditorController!
    private var undo: UndoManager!
    private var opened: [URL] = []
    private var copied: [String] = []
    private var savedOpen: ((URL) -> Void)!
    private var savedCopy: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        savedOpen = NoteLinks.open
        savedCopy = NoteLinks.copy
        NoteLinks.open = { [unowned self] in opened.append($0) }
        NoteLinks.copy = { [unowned self] in copied.append($0) }
    }

    private func makeEditor(_ markdown: String) throws {
        stored = markdown
        writes = 0
        opened = []
        controller = NoteEditorController()
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored }, set: { [unowned self] in stored = $0; writes += 1 }), controller: controller)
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
        controller.isEditing = true
        undo = try XCTUnwrap(textView.undoManager, "the text view has no undo manager here")
        undo.removeAllActions()
        undo.groupsByEvent = false
    }

    override func tearDown() {
        NoteLinks.open = savedOpen
        NoteLinks.copy = savedCopy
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

    private func range(of text: String) -> NSRange { (shown as NSString).range(of: text) }

    private func attribute(_ key: NSAttributedString.Key, at text: String) -> Any? {
        let found = range(of: text)
        guard found.location != NSNotFound else { return nil }
        return textView.noteStorage!.attribute(key, at: found.location, effectiveRange: nil)
    }

    private func select(_ text: String) { textView.selectedRange = range(of: text) }

    private func endOfText() { textView.selectedRange = NSRange(location: (shown as NSString).length, length: 0) }

    private func undoStep() {
        coordinator.flush()
        undo.undo()
        coordinator.flush()
    }

    // MARK: Typed

    func testTypingTheClosingParenthesisMakesTheLink() throws {
        try makeEditor("")
        type("See [the docs](https://x.y/a_(b)")
        XCTAssertEqual(shown, "See [the docs](https://x.y/a_(b)", "the parenthesis of the address is no end yet")
        type(")")
        XCTAssertEqual(shown, "See the docs")
        XCTAssertEqual(attribute(.noteLinkURL, at: "the docs") as? String, "https://x.y/a_(b)")
        XCTAssertEqual(caret, (shown as NSString).length, "the cursor after the link")
        XCTAssertEqual(undo.undoActionName, "Add Link")
        type(" now")
        XCTAssertEqual(markdown, "See [the docs](https://x.y/a_(b)) now")
        XCTAssertNil(attribute(.noteLinkURL, at: " now"), "typed on after the link: no link")
        XCTAssertNil(attribute(.underlineStyle, at: " now"))
        coordinator.flush()
        XCTAssertEqual(stored, "See [the docs](https://x.y/a_(b)) now")
        // Typed inside its text: the link's.
        textView.selectedRange = NSRange(location: range(of: "docs").location + 2, length: 0)
        type("X")
        XCTAssertEqual(markdown, "See [the doXcs](https://x.y/a_(b)) now")
        // At its start: not.
        textView.selectedRange = NSRange(location: range(of: "the").location, length: 0)
        type("Y")
        XCTAssertEqual(markdown, "See Y[the doXcs](https://x.y/a_(b)) now")
    }

    func testUndoBringsBackTheLinkAsTyped() throws {
        try makeEditor("")
        type("a [b](https://x.y \"T\")")
        XCTAssertEqual(shown, "a b")
        undoStep()
        XCTAssertEqual(shown, "a [b](https://x.y \"T\")")
        XCTAssertNil(attribute(.noteLink, at: "b]"))
        type(" c")
        coordinator.flush()
        XCTAssertEqual(stored, "a [b](https://x.y \"T\") c", "typing on does not make it a link again")
        undo.redo()
    }

    func testBareAddressesAreColoredOnceASpaceFollows() throws {
        try makeEditor("")
        type("see www.x.de/a_b")
        XCTAssertNil(attribute(.noteLinkURL, at: "www"), "not while it is being typed")
        type(" ok")
        XCTAssertEqual(attribute(.noteLinkURL, at: "www") as? String, "www.x.de/a_b")
        XCTAssertNil(attribute(.noteLinkURL, at: " ok"))
        XCTAssertNil(textView.typingAttributes[.noteLinkURL], "typing after it is plain")
        XCTAssertEqual(markdown, "see www.x.de/a_b ok", "its text stays as typed")
    }

    /// Return after a bare address at a line's end makes it a link at once, as opening the note shows it (before, only
    /// opening the note again colored it): `https://`, `www.`, in a list item (whose Return the editor makes itself) and
    /// a line split before the cursor's text. `<https://…>` is one at its `>`. The Markdown stays
    /// as typed.
    func testBareAddressesAreLinksOnceReturnFollows() throws {
        try makeEditor("")
        type("see https://example.com")
        XCTAssertNil(attribute(.noteLinkURL, at: "https"), "not while it is being typed")
        type("\n")
        XCTAssertEqual(attribute(.noteLinkURL, at: "https") as? String, "https://example.com")
        XCTAssertNotNil(attribute(.underlineStyle, at: "https"))
        XCTAssertNil(textView.typingAttributes[.noteLinkURL], "the new line types plain")
        type("www.x.de/a\n")
        XCTAssertEqual(attribute(.noteLinkURL, at: "www") as? String, "www.x.de/a")
        type("- item http://a.b/c\n")
        XCTAssertEqual(attribute(.noteLinkURL, at: "http://a") as? String, "http://a.b/c", "Return in a list item")
        type("<https://auto.link>")
        XCTAssertEqual(attribute(.noteLinkURL, at: "https://auto") as? String, "https://auto.link", "an autolink at its >")
        coordinator.flush()
        XCTAssertEqual(stored, "see https://example.com\nwww.x.de/a\n- item http://a.b/c\n- <https://auto.link>")
        // Return in the middle of a line: the address before it is the end of its line now.
        try makeEditor("go https://split.de more")
        textView.selectedRange = NSRange(location: ("go https://split.de" as NSString).length, length: 0)
        XCTAssertEqual(attribute(.noteLinkURL, at: "https://split") as? String, "https://split.de", "opened: a link")
        type("\n")
        XCTAssertEqual(attribute(.noteLinkURL, at: "https://split") as? String, "https://split.de")
        XCTAssertNil(attribute(.noteLinkURL, at: " more"))
        // In code an address stays text.
        try makeEditor("```\nx\n```")
        textView.selectedRange = NSRange(location: range(of: "x").location + 1, length: 0)
        type(" https://code.de\n")
        XCTAssertNil(attribute(.noteLinkURL, at: "https://code"), "never in code")
    }

    /// Opened, a bare address at the end of a line that is not the note's last ends before the line's end: its address
    /// had the newline in it ("https://example.com\n", which opens nothing) and the newline was underlined as its.
    func testAnOpenedAddressEndsAtItsLine() throws {
        let opened = NoteMarkdown.attributed(from: "see https://example.com\nnext www.x.de\n")
        let string = opened.string as NSString
        let start = string.range(of: "https").location
        var found = NSRange()
        XCTAssertEqual(opened.attribute(.noteLinkURL, at: start, effectiveRange: &found) as? String, "https://example.com")
        XCTAssertEqual(NSMaxRange(found), string.range(of: "\n").location, "not the newline")
        XCTAssertEqual(opened.attribute(.noteLinkURL, at: string.range(of: "www").location, effectiveRange: nil) as? String, "www.x.de")
    }

    /// An editor that goes away (another note opened) empties the shared manager, which keeps neither it nor its text
    /// view: ⌘Z in the next note replayed "Add Link" of a gone editor and stopped the Mac app. The toast's step (a note
    /// deleted) stays.
    func testAGoneEditorLeavesNoStepsBehind() throws {
        try makeEditor("")
        let toast = UndoToast.shared
        let savedProvider = toast.undoManagerProvider
        defer { toast.undoManagerProvider = savedProvider; toast.dismiss() }
        type("a [b](https://x.y)")
        XCTAssertEqual(undo.undoActionName, "Add Link")
        var undoneDelete = false
        toast.undoManagerProvider = { [unowned self] in undo }
        step { toast.offer("Delete Note") { undoneDelete = true } }
        coordinator.stopObserving()
        XCTAssertEqual(undo.undoActionName, "Delete Note", "only the toast's step is left")
        undo.undo()
        XCTAssertTrue(undoneDelete)
        XCTAssertFalse(undo.canUndo, "nothing of the gone editor")
    }

    // MARK: Add, edit, remove

    func testAddLinkOnTheSelectionKeepsItsFormat() throws {
        try makeEditor("Read **the docs** today")
        select("the docs")
        let request = try XCTUnwrap(coordinator.linkRequest())
        XCTAssertFalse(request.isEdit)
        XCTAssertEqual(request.text, "the docs")
        XCTAssertEqual(request.url, "")
        step { controller.finishLink(request, text: "the docs", url: "example.com/docs") }
        XCTAssertEqual(markdown, "Read [**the docs**](https://example.com/docs) today")
        XCTAssertEqual(undo.undoActionName, "Add Link")
        XCTAssertEqual(caret, NSMaxRange(range(of: "the docs")))
        undoStep()
        XCTAssertEqual(markdown, "Read **the docs** today")
        XCTAssertEqual(stored, "Read **the docs** today")
    }

    func testAddLinkWithoutSelectionPutsTextAndLink() throws {
        try makeEditor("Hello ")
        endOfText()
        let request = try XCTUnwrap(coordinator.linkRequest())
        step { _ = coordinator.applyLink(request, text: "Site", url: "https://x.y") }
        XCTAssertEqual(markdown, "Hello [Site](https://x.y)")
        type(" end")
        XCTAssertEqual(markdown, "Hello [Site](https://x.y) end")
        // Without text: the address is the text.
        try makeEditor("")
        let request2 = try XCTUnwrap(coordinator.linkRequest())
        step { _ = coordinator.applyLink(request2, text: "", url: "a@b.de") }
        XCTAssertEqual(markdown, "[a@b.de](mailto:a@b.de)")
        // Brackets in the text are shown as typed; pairs stay as written, one alone is escaped so it does not end the text.
        try makeEditor("")
        let request3 = try XCTUnwrap(coordinator.linkRequest())
        step { _ = coordinator.applyLink(request3, text: "a [b]", url: "https://x.y") }
        XCTAssertEqual(markdown, "[a [b]](https://x.y)")
        XCTAssertEqual(textView.text, "a [b]")
        try makeEditor("")
        let request4 = try XCTUnwrap(coordinator.linkRequest())
        step { _ = coordinator.applyLink(request4, text: "x ] y", url: "https://x.y") }
        XCTAssertEqual(markdown, "[x \\] y](https://x.y)")
        XCTAssertEqual(textView.text, "x ] y", "no backslash in the editor")
        // No link in code.
        try makeEditor("```\nx\n```")
        textView.selectedRange = NSRange(location: 4, length: 1)
        XCTAssertNil(coordinator.linkRequest())
    }

    func testEditAndRemoveLink() throws {
        try makeEditor("Go [there](https://x.y \"Title\") now")
        textView.selectedRange = NSRange(location: range(of: "there").location + 2, length: 0)
        coordinator.selectionChanged()
        XCTAssertEqual(controller.cursorLink?.url, "https://x.y", "the bar knows the link at the cursor")
        XCTAssertEqual(controller.cursorLink?.isOwn, true)
        let request = try XCTUnwrap(coordinator.linkRequest())
        XCTAssertTrue(request.isEdit)
        XCTAssertEqual(request.text, "there")
        XCTAssertEqual(request.url, "https://x.y")
        // Only the text changes: the address and its title stay as written.
        step { _ = coordinator.applyLink(request, text: "here", url: "https://x.y") }
        XCTAssertEqual(markdown, "Go [here](https://x.y \"Title\") now")
        XCTAssertEqual(undo.undoActionName, "Edit Link")
        textView.selectedRange = NSRange(location: range(of: "here").location + 1, length: 0)
        let request2 = try XCTUnwrap(coordinator.linkRequest())
        // Only the address changes: its title stays.
        step { _ = coordinator.applyLink(request2, text: "here", url: "z.y") }
        XCTAssertEqual(markdown, "Go [here](https://z.y \"Title\") now")
        // Remove Link: the text stays.
        textView.selectedRange = NSRange(location: range(of: "here").location + 1, length: 0)
        step { controller.removeLink() }
        XCTAssertEqual(markdown, "Go here now")
        XCTAssertNil(attribute(.underlineStyle, at: "here"))
        XCTAssertEqual(undo.undoActionName, "Remove Link")
        undoStep()
        XCTAssertEqual(markdown, "Go [here](https://z.y \"Title\") now")
        // An empty address removes an edited link.
        try makeEditor("**[b](u)**")
        textView.selectedRange = NSRange(location: 0, length: 1)
        let request3 = try XCTUnwrap(coordinator.linkRequest())
        step { _ = coordinator.applyLink(request3, text: "b", url: " ") }
        XCTAssertEqual(markdown, "**b**")
    }

    func testPastingAnAddressOverASelectionLinksIt() throws {
        try makeEditor("Some word here")
        select("word")
        var linked = false
        step { linked = coordinator.pasteLinkOverSelection("https://x.y/p?q=1") }
        XCTAssertTrue(linked)
        XCTAssertEqual(markdown, "Some [word](https://x.y/p?q=1) here")
        undoStep()
        XCTAssertEqual(markdown, "Some word here")
        // Other text, no selection, a selected address, several lines: the usual paste.
        select("word")
        XCTAssertFalse(coordinator.pasteLinkOverSelection("not an address"))
        textView.selectedRange = NSRange(location: 2, length: 0)
        XCTAssertFalse(coordinator.pasteLinkOverSelection("https://x.y"))
        try makeEditor("https://old.y and\nnext")
        select("https://old.y")
        XCTAssertFalse(coordinator.pasteLinkOverSelection("https://new.y"), "an address selected is replaced")
        textView.selectedRange = NSRange(location: 14, length: 6)
        XCTAssertFalse(coordinator.pasteLinkOverSelection("https://new.y"), "not over several lines")
    }

    // MARK: Cursor, opening

    func testTheCursorCountsTheHiddenLinkMarks() throws {
        let text = "Hi [go **far**](https://x.y \"T\") end"
        try makeEditor(text)
        XCTAssertEqual(shown, "Hi go far end")
        func offset(after visible: String) -> Int {
            let found = range(of: visible)
            textView.selectedRange = NSRange(location: NSMaxRange(found), length: 0)
            return coordinator.cursorOffset()
        }
        XCTAssertEqual(String(text.prefix(offset(after: "Hi g"))), "Hi [g")
        XCTAssertEqual(String(text.prefix(offset(after: "go f"))), "Hi [go **f")
        XCTAssertEqual(String(text.prefix(offset(after: "far e"))), "Hi [go **far**](https://x.y \"T\") e")
    }

    func testOpeningNeverWritesAndOnlySomeSchemesOpen() throws {
        try makeEditor("[web](https://x.y) [bad](javascript:alert(1)) [file](file:///etc/hosts) www.x.de ok <a@b.de>")
        coordinator.flush()
        XCTAssertEqual(writes, 0, "showing links writes nothing")
        for (word, expected) in [("web", "https://x.y"), ("www", "https://www.x.de"), ("a@b", "mailto:a@b.de")] {
            textView.selectedRange = NSRange(location: range(of: word).location + 1, length: 0)
            opened = []
            controller.openLink()
            XCTAssertEqual(opened.map(\.absoluteString), [expected], word)
        }
        for word in ["bad", "file"] {
            textView.selectedRange = NSRange(location: range(of: word).location + 1, length: 0)
            opened = []
            controller.openLink()
            XCTAssertEqual(opened, [], "\(word) is not opened")
        }
        textView.selectedRange = NSRange(location: range(of: "web").location + 1, length: 0)
        controller.copyLink()
        XCTAssertEqual(copied.last, "https://x.y")
        // A tap on a link's text opens it.
        textView.layoutIfNeeded()
        if let layout = textView.textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
        let index = range(of: "web").location + 1
        let frame = try XCTUnwrap(coordinator.frame(ofCharacterAt: index))
        opened = []
        XCTAssertTrue(coordinator.tapLink(near: index, at: CGPoint(x: frame.midX, y: frame.midY)))
        XCTAssertEqual(opened.map(\.absoluteString), ["https://x.y"])
        let bad = range(of: "bad").location + 1
        let badFrame = try XCTUnwrap(coordinator.frame(ofCharacterAt: bad))
        XCTAssertFalse(coordinator.tapLink(near: bad, at: CGPoint(x: badFrame.midX, y: badFrame.midY)), "another scheme: the tap only places the cursor")
        coordinator.flush()
        XCTAssertEqual(writes, 0, "opening writes nothing")
    }
}
