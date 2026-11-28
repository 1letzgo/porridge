import UIKit
import XCTest
@testable import Porridge

/// The last gaps of the Markdown editor: checklists in numbered lists, lines and paragraphs of list items, hard line
/// breaks, Setext headings, callouts, reference links, images with a web address and entities. Each is shown formatted
/// and comes back exactly as it was written; opening a note never writes it.
@MainActor
final class EditorMarkdownCompletionTests: XCTestCase {
    private func roundTrip(_ markdown: String) -> String {
        NoteMarkdown.markdown(from: NoteMarkdown.attributed(from: markdown))
    }

    private func assertRoundTrip(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(roundTrip(markdown), markdown, file: file, line: line)
    }

    private func shown(_ markdown: String) -> String { NoteMarkdown.attributed(from: markdown).string }

    private func attribute(_ key: NSAttributedString.Key, _ markdown: String, at text: String) -> Any? {
        let attributed = NoteMarkdown.attributed(from: markdown)
        let range = (attributed.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return attributed.attribute(key, at: range.location, effectiveRange: nil)
    }

    private func kind(_ markdown: String, at text: String) -> NoteBlock.Kind? {
        let attributed = NoteMarkdown.attributed(from: markdown)
        let range = (attributed.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        let paragraph = (attributed.string as NSString).paragraphRange(for: range)
        return NoteMarkdown.paragraphKind(in: attributed, at: paragraph.location).0
    }

    // MARK: - A real text view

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

    private func cursor(atEndOf text: String) {
        let range = (screen as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not shown")
        textView.selectedRange = NSRange(location: range.location + range.length, length: 0)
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

    /// Every fixture shown in an editor writes nothing.
    private func assertOpeningWritesNothing(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try makeEditor(markdown)
        coordinator.flush()
        XCTAssertEqual(writes, 0, "opening wrote \(markdown)", file: file, line: line)
    }

    // MARK: - 1. Checklists in numbered lists

    func testNumberedChecklistIsShownNumberedAndComesBack() {
        let text = "1. [ ] first\n2. [x] second\n3) [ ] third\n   1. [ ] nested"
        assertRoundTrip(text)
        XCTAssertEqual(shown("1. [ ] a\n2. [x] b"), "1.\t\u{FFFC}a\n2.\t\u{FFFC}b")
        XCTAssertEqual(kind("1. [ ] a", at: "a"), .checklist(checked: false))
        XCTAssertEqual(kind("2. [x] b", at: "b"), .checklist(checked: true))
        // Numbers go on as in a numbered list, with plain items in it; its start is kept.
        assertRoundTrip("5. [ ] a\n6. b\n7. [x] c")
        XCTAssertEqual(shown("5. [ ] a\n6. b"), "5.\t\u{FFFC}a\n6.\tb")
        XCTAssertEqual(roundTrip("1. [X] a\n1. [ ]"), "1. [x] a\n2. [ ] ", "checklist form and numbers")
        // `Todos.subtasks` reads `- [ ]` as always; a numbered checklist is no subtask there.
        XCTAssertEqual(Todos.subtasks(in: "- [ ] a\n- [x] b\n1. [ ] c").map(\.text), ["a", "b"])
        // Copied as an ordered list with its boxes.
        let html = RichCopy.html(fromMarkdown: "1. [ ] a\n2. [x] b")
        XCTAssertTrue(html.contains("<ol><li>☐ a</li><li>☑ b</li></ol>"), html)
        XCTAssertEqual(NoteText.plainLines("1. [ ] a\n2) [x] b"), ["a", "b"])
        XCTAssertEqual(NoteTextStats.readableLines("1. [ ] Buy milk"), ["Buy milk"])
    }

    func testTickingANumberedChecklistItem() throws {
        try makeEditor("Intro\n1. [ ] a\n2. [ ] b")
        let box = (screen as NSString).range(of: "a").location - 1
        let point = coordinator.frame(ofCharacterAt: box).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
        var ticked = false
        step { ticked = coordinator.toggleCheckbox(near: box, at: point) }
        XCTAssertTrue(ticked)
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n1. [x] a\n2. [ ] b")
        XCTAssertEqual(screen, "Intro\n1.\t\u{FFFC}a\n2.\t\u{FFFC}b")
        undoStep()
        XCTAssertEqual(stored, "Intro\n1. [ ] a\n2. [ ] b")
        redoStep()
        XCTAssertEqual(stored, "Intro\n1. [x] a\n2. [ ] b")
        // Return goes on with the next number, unticked.
        cursor(atEndOf: "b")
        type("\nc")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n1. [x] a\n2. [ ] b\n3. [ ] c")
    }

    // MARK: - 2. Lines and paragraphs of list items

    func testLinesOfListItemsHangUnderTheirItem() {
        for text in ["- item\n  more of it\n- next", "1. a\n   more\n2. b", "- a\n\n  second paragraph\n- b", "- [ ] task\n  note\n  more",
                     "- a\n\tin a tab", "  - deep\n    line of deep"] {
            assertRoundTrip(text)
        }
        // The whitespace is not shown; the line has the item's hanging indent and no mark.
        XCTAssertEqual(shown("- item\n  more"), "•\titem\nmore")
        let style = attribute(.paragraphStyle, "- item\n  more", at: "more") as? NSParagraphStyle
        XCTAssertEqual(style?.firstLineHeadIndent, NoteMarkdown.markerWidth)
        XCTAssertEqual(style?.headIndent, NoteMarkdown.markerWidth)
        XCTAssertEqual(kind("- item\n  more", at: "more"), .paragraph)
        // A line of an item does not end its numbering.
        XCTAssertEqual(shown("1. a\n   more\n2. b"), "1.\ta\nmore\n2.\tb")
        // Not under an item, after an empty line with one space, or without whitespace: as before.
        XCTAssertEqual(shown("text\n  indented"), "text\n  indented")
        XCTAssertEqual(shown("- a\n\n x"), "•\ta\n\n x")
        XCTAssertEqual(shown("- a\nb"), "•\ta\nb")
        // Copied as a line break in its item.
        XCTAssertTrue(RichCopy.html(fromMarkdown: "- a\n  b").contains("<li>a<br>b</li>"))
    }

    func testReturnAndShiftReturnInAListItem() throws {
        try makeEditor("- one\n- two")
        cursor(atEndOf: "one")
        var made = false
        step { made = coordinator.insertLineInItem() }
        XCTAssertTrue(made)
        type("more")
        coordinator.flush()
        XCTAssertEqual(stored, "- one\n  more\n- two")
        XCTAssertEqual(screen, "•\tone\nmore\n•\ttwo")
        XCTAssertEqual(undo.undoActionName, "Typing")
        // Return in that line: the next item.
        type("\nthree")
        coordinator.flush()
        XCTAssertEqual(stored, "- one\n  more\n- three\n- two")
        undoStep()
        undoStep()
        undoStep()
        undoStep()
        undoStep()
        undoStep()
        coordinator.flush()
        XCTAssertEqual(stored, "- one\n  more\n- two")
        // Numbered: the line's whitespace is the item's text column; the numbers count on.
        try makeEditor("1. a\n2. b")
        cursor(atEndOf: "a")
        step { _ = coordinator.insertLineInItem() }
        type("x")
        coordinator.flush()
        XCTAssertEqual(stored, "1. a\n   x\n2. b")
        // A checklist item; the key command (Shift-Return) and outside a list a plain Return.
        try makeEditor("- [ ] task\nText")
        cursor(atEndOf: "task")
        step { coordinator.performKeyCommand(.lineInItem) }
        type("note")
        cursor(atEndOf: "Text")
        step { coordinator.performKeyCommand(.lineInItem) }
        type("after")
        coordinator.flush()
        XCTAssertEqual(stored, "- [ ] task\n  note\nText\nafter")
        XCTAssertEqual(Todos.subtasks(in: stored).map(\.text), ["task"], "the subtask is the same")
        XCTAssertTrue(NoteKeyCommands.items.contains { $0.input == "\r" && $0.modifiers == .shift && $0.action == .lineInItem })
    }

    func testTypingInALineOfAnItemKeepsItsWhitespace() throws {
        try makeEditor("- a\n    four spaces\n- b")
        cursor(atEndOf: "four")
        type(" **bold**")
        coordinator.flush()
        XCTAssertEqual(stored, "- a\n    four **bold** spaces\n- b")
        textView.selectedRange = NSRange(location: (screen as NSString).range(of: "four").location, length: 0)
        type("x")
        coordinator.flush()
        XCTAssertEqual(stored, "- a\n    xfour **bold** spaces\n- b")
        XCTAssertEqual(coordinator.cursorOffset(), ("- a\n    x" as NSString).length)
    }

    // MARK: - 3. Hard line breaks

    func testHardLineBreaksStay() {
        for text in ["line one  \nline two", "line one\\\nline two", "- item\\\n  more", "> quote  \n> on", "escaped \\\\\nnext"] {
            assertRoundTrip(text)
        }
        XCTAssertEqual(shown("a\\\nb"), "a\\\nb", "the backslash stays, dimmed")
        XCTAssertTrue((attribute(.foregroundColor, "a\\\nb", at: "\\") as? UIColor) == NoteMarkdown.secondaryColor)
        XCTAssertFalse((attribute(.foregroundColor, "a \\\\\nb", at: "\\") as? UIColor) == NoteMarkdown.secondaryColor, "an escaped backslash is text")
        XCTAssertEqual(NoteTextStats.readableLines("one\\\ntwo"), ["one", "two"])
        XCTAssertFalse(RichCopy.html(fromMarkdown: "one\\").contains("\\"))
    }

    // MARK: - 4. Setext headings

    func testSetextHeadingsAreHeadingsAndComeBackAsWritten() {
        for text in ["Title\n=====\nBody", "Heading\n---\nBody", "Intro\n\nHeading\n-------\ntext", "# A\nB\n===", "Title\n===",
                     "Title  \n   ===   ", "a\nb\n---", "Text\n---\n---"] {
            assertRoundTrip(text)
        }
        XCTAssertEqual(shown("Title\n=====\nBody"), "Title\nBody")
        XCTAssertEqual(kind("Title\n===", at: "Title"), .heading(1))
        XCTAssertEqual(kind("Sub\n---", at: "Sub"), .heading(2))
        XCTAssertEqual(kind("x\n\nSub\n---", at: "Sub"), .heading(2))
        // Under a paragraph of two lines: a heading of both lines (CommonMark), each line a line of it.
        XCTAssertEqual(shown("a\nb\n---"), "a\nb")
        XCTAssertEqual(kind("a\nb\n===", at: "b"), .heading(1))
        XCTAssertEqual(kind("a\nb\n===", at: "a"), .heading(1))
        XCTAssertEqual(shown("- item\n==="), "•\titem\n===")
        XCTAssertEqual(NoteText.plainLines("Title\n===\nBody"), ["Title", "Body"])
        XCTAssertTrue(RichCopy.html(fromMarkdown: "Title\n===\nSub\n---").contains("<h1>Title</h1>"))
    }

    func testEditingASetextHeading() throws {
        try makeEditor("Title\n=====\nBody")
        cursor(atEndOf: "Title")
        type("s")
        coordinator.flush()
        XCTAssertEqual(stored, "Titles\n=====\nBody")
        type("\nnext")
        coordinator.flush()
        XCTAssertEqual(stored, "Titles\n=====\nnext\nBody")
        cursor(atEndOf: "Body")
        XCTAssertEqual(coordinator.cursorOffset(), stored.count)
    }

    // MARK: - 5. Callouts

    func testCalloutsAreQuotesWithTheirIconAndTitle() {
        for text in ["> [!note]\n> Text", "> [!NOTE] Custom title\n> body", "> [!tip]- folded\n> x", "> [!warning]\n>\n> two", "> [!unknown] x",
                     ">[!caution]\n>body", "> [!important]   spaced"] {
            assertRoundTrip(text)
        }
        let attributed = NoteMarkdown.attributed(from: "> [!warning] Careful\n> body")
        XCTAssertEqual(attributed.string, "\u{FFFC}Careful\nbody")
        XCTAssertEqual(attributed.attribute(.noteCalloutKind, at: 0, effectiveRange: nil) as? String, "warning")
        XCTAssertEqual(attributed.attribute(.noteCalloutKind, at: attributed.length - 1, effectiveRange: nil) as? String, "warning", "every line of it")
        XCTAssertEqual(NoteLayoutFragment.decoration(for: attributed.attributedSubstring(from: NSRange(location: 9, length: 4))), .callout("warning"))
        let font = attributed.attribute(.font, at: 1, effectiveRange: nil) as? UIFont
        XCTAssertTrue(font.map(NoteMarkdown.isBold) ?? false, "the title is bold")
        // A plain quote stays one; `[!x]` further down is text.
        XCTAssertEqual(shown("> plain\n> [!note] not a header"), "plain\n[!note] not a header")
        XCTAssertEqual(NoteText.plainLines("> [!note] Title\n> body"), ["Title", "body"])
        XCTAssertEqual(NoteTextStats.readableLines("> [!tip] Hint\n> text"), ["Hint", "text"])
        let html = RichCopy.html(fromMarkdown: "> [!tip]\n> text")
        XCTAssertTrue(html.contains("<blockquote><p><strong>Tip</strong></p><p>text</p></blockquote>"), html)
        XCTAssertEqual(NoteInsertItem.calloutKinds.map(\.kind), ["note", "tip", "important", "warning", "caution"])
    }

    func testInsertingACalloutIsOneStep() throws {
        try makeEditor("Before")
        cursor(atEndOf: "Before")
        step { controller.perform(.insertCallout("tip")) }
        type("Hint")
        coordinator.flush()
        XCTAssertEqual(stored, "Before\n> [!tip]\n> Hint")
        type("\nmore")
        coordinator.flush()
        XCTAssertEqual(stored, "Before\n> [!tip]\n> Hint\n> more")
        let last = (screen as NSString).range(of: "more").location
        XCTAssertEqual(textView.noteStorage?.attribute(.noteCalloutKind, at: last, effectiveRange: nil) as? String, "tip")
        for _ in 0..<9 { undoStep() }
        XCTAssertEqual(stored, "Before\n> [!tip]\n")
        XCTAssertEqual(undo.undoActionName, "Insert Callout")
        undoStep()
        XCTAssertEqual(stored, "Before")
        redoStep()
        XCTAssertEqual(stored, "Before\n> [!tip]\n")
        // Typing a title after the icon; Backspace on the icon takes the callout's mark away.
        try makeEditor("> [!note]\n> body")
        textView.selectedRange = NSRange(location: 1, length: 0)
        type("Title")
        coordinator.flush()
        XCTAssertEqual(stored, "> [!note]Title\n> body")
        textView.selectedRange = NSRange(location: 1, length: 0)
        step { if coordinator.textView(textView, shouldChangeTextIn: NSRange(location: 0, length: 1), replacementText: "") { textView.deleteBackward() } }
        coordinator.flush()
        XCTAssertEqual(stored, "> Title\n> body")
    }

    // MARK: - 6. Reference links

    func testReferenceLinksOpenTheirDefinition() {
        let text = "See [the docs][docs], [Docs][] and [docs].\n\n[docs]: https://example.com/docs \"Docs\""
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "See the docs, Docs and docs.\n\n[docs]: https://example.com/docs \"Docs\"")
        XCTAssertEqual(attribute(.noteLinkURL, text, at: "the docs") as? String, "https://example.com/docs")
        XCTAssertEqual(attribute(.noteLinkURL, text, at: "Docs and") as? String, "https://example.com/docs")
        XCTAssertNotNil(attribute(.noteFootnoteLine, text, at: "[docs]:"), "the definition looks like a footnote's")
        // Without a definition, in code, or on the definition's own line: as typed.
        for literal in ["see [text][ref] here", "`[a][b]`\n\n[b]: https://x.y", "[x]\n\n[y]: https://x.y", "[ref]: https://x.y"] {
            assertRoundTrip(literal)
        }
        XCTAssertEqual(shown("see [text][ref] here"), "see [text][ref] here")
        XCTAssertEqual(shown("[x]\n\n[y]: https://x.y"), "[x]\n\n[y]: https://x.y")
        // Formatting inside, labels in any case and spacing.
        assertRoundTrip("[**bold** text][My  Label]\n\n[my label]: <https://x.y/a b>")
        XCTAssertEqual(attribute(.noteLinkURL, "[a][B]\n\n[b]: <https://x.y/a b>", at: "a") as? String, "https://x.y/a b")
        let html = RichCopy.html(fromMarkdown: "[a][b]\n\n[b]: https://x.y")
        XCTAssertTrue(html.contains("<a href=\"https://x.y\">a</a>"), html)
        XCTAssertFalse(html.contains("[b]:"))
        XCTAssertEqual(NoteTextStats.readableLines("Read [a][b].\n[b]: https://x.y"), ["Read [a][b]."])
    }

    func testEditingTheTextOfAReferenceLinkKeepsItsLabel() throws {
        try makeEditor("[docs] and [x][docs]\n\n[docs]: https://x.y")
        textView.selectedRange = NSRange(location: 1, length: 0)
        guard let request = coordinator.linkRequest() else { return XCTFail("no link") }
        XCTAssertTrue(request.isEdit)
        step { coordinator.applyLink(request, text: "Documentation", url: request.url) }
        coordinator.flush()
        XCTAssertEqual(stored, "[Documentation][docs] and [x][docs]\n\n[docs]: https://x.y")
    }

    // MARK: - 7. Images with a web address

    func testWebImagesAreLinksWithASymbol() {
        let text = "Look ![a cat](https://example.com/cat.png \"Cat\") here"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "Look \u{FFFC}a cat here")
        XCTAssertEqual(attribute(.noteLinkURL, text, at: "a cat") as? String, "https://example.com/cat.png")
        XCTAssertEqual(attribute(.noteImageSymbol, text, at: "\u{FFFC}") as? Bool, true)
        // Attachments of the note, other addresses and an empty alt stay as they were.
        for literal in ["![alt](pic.png)", "![](https://x.y/a.png)", "![x](data:image/png;base64,AA)"] {
            XCTAssertEqual(shown(literal), literal)
            assertRoundTrip(literal)
        }
        assertRoundTrip("![one](https://a.b/1.png)![two](https://a.b/2.png) and **![bold](https://a.b/3.png)**")
        XCTAssertTrue(RichCopy.html(fromMarkdown: text).contains("<a href=\"https://example.com/cat.png\">a cat</a>"))
        XCTAssertFalse(RichCopy.html(fromMarkdown: text).contains("<img"))
    }

    func testTappingTheImageSymbolTicksNothingAndEditingNextToItKeepsTheImage() throws {
        try makeEditor("A ![pic](https://x.y/p.png) b")
        let symbol = (screen as NSString).range(of: "\u{FFFC}").location
        XCTAssertFalse(coordinator.toggleCheckbox(near: symbol, at: .zero), "the symbol is no checkbox")
        cursor(atEndOf: "b")
        type("c")
        coordinator.flush()
        XCTAssertEqual(stored, "A ![pic](https://x.y/p.png) bc")
    }

    // MARK: - 8. Entities

    func testEntitiesAreShownAsTheirCharacterAndWrittenBack() {
        let text = "Fish &amp; chips&nbsp;&copy; 2026 &#39;x&#39; &#x1F600; &unknown; &amp"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "Fish & chips\u{00A0}© 2026 'x' 😀 &unknown; &amp")
        XCTAssertEqual(attribute(.noteEntity, text, at: "©") as? String, "&copy;")
        // Not in code, addresses or escaped.
        for literal in ["`&amp;`", "https://x.y/?a=1&amp;b=2", "\\&amp;"] { assertRoundTrip(literal) }
        XCTAssertEqual(shown("`&amp;`"), "&amp;")
        XCTAssertEqual(NoteInline.plain("Tom &amp; Jerry"), "Tom & Jerry")
        XCTAssertEqual(NoteInline.entityCharacter("&#0;"), "\u{FFFD}", "CommonMark: NUL is the replacement character")
        XCTAssertEqual(NoteInline.entityCharacter("#x41"), "A")
        XCTAssertTrue(RichCopy.inlineHTML("a &amp; b").contains("a &amp; b"))
    }

    func testTypingNextToAnEntityAndReplacingIt() throws {
        try makeEditor("A &amp; B")
        cursor(atEndOf: "&")
        type("&")
        coordinator.flush()
        XCTAssertEqual(stored, "A &amp;& B", "a typed & is no entity")
        // A letter put over the shown "&" is no entity either.
        let range = (screen as NSString).range(of: "&")
        textView.selectedRange = range
        type("x")
        coordinator.flush()
        XCTAssertEqual(stored, "A x& B")
    }

    // MARK: - Opening never writes; previews; find

    func testOpeningNeverWrites() throws {
        for text in ["1. [ ] a\n2. [x] b", "- a\n  b", "a  \nb\\\nc", "Title\n===", "> [!note]\n> x", "[a][b]\n\n[b]: https://x.y",
                     "![p](https://x.y/p.png)", "&amp; &copy;", EditorRoundTripTests.obsidian] {
            try assertOpeningWritesNothing(text)
        }
    }

    func testFindDoesNotTouchHiddenMarks() throws {
        try makeEditor("- item\n  more text\n\n[docs] here\n\n[docs]: https://x.y\n&amp; and")
        var count = 0
        step { count = coordinator.replaceFound([(screen as NSString).range(of: "more")], with: "less", actionName: "Replace") }
        XCTAssertEqual(count, 1)
        coordinator.flush()
        XCTAssertTrue(stored.hasPrefix("- item\n  less text\n"), stored)
        let docs = (screen as NSString).range(of: "docs")
        step { count = coordinator.replaceFound([docs], with: "Docs", actionName: "Replace") }
        XCTAssertEqual(count, 1)
        coordinator.flush()
        XCTAssertTrue(stored.contains("[Docs] here"), stored)
    }

    // MARK: - The corpus with all of them

    static let everything = """
    # Everything
    Intro line with a hard break\\
    and two spaces\u{20}\u{20}
    on three lines.

    Setext Title
    ============

    Setext Heading
    --------------
    1. [ ] numbered task
    2. [x] done task
       with a line of its own

       and a second paragraph
    3. plain item
    - bullet
      continued
    > [!warning] Watch out
    > text of the callout
    See [the guide][guide] and [guide], ![logo](https://example.com/logo.png).
    Tom &amp; Jerry &copy; 2026 &mdash; &#8364;5.

    [guide]: https://example.com/guide "Guide"
    """

    func testEverythingComesBack() {
        assertRoundTrip(Self.everything)
        XCTAssertEqual(NoteTextStats(markdown: Self.everything).words > 20, true)
    }
}
