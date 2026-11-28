import UIKit
import XCTest
@testable import Porridge

/// The last literal parts of the Markdown editor: indented code blocks, Setext headings over paragraphs of several lines
/// (and typed), inline HTML (`<u>`, `<sub>`, `<sup>`, `<kbd>`, `<mark>`, `<b>` … `<a href>`, raw tags, comments) and HTML
/// blocks, every HTML5 entity and number. Each is shown, comes back exactly as written, and opening writes nothing.
@MainActor
final class EditorMarkdownHTMLTests: XCTestCase {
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

    private func font(_ markdown: String, at text: String) -> UIFont? { attribute(.font, markdown, at: text) as? UIFont }

    private func isMonospaced(_ font: UIFont?) -> Bool { font?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true }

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

    private func select(_ text: String) {
        let range = (screen as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not shown")
        textView.selectedRange = range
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

    private func assertOpeningWritesNothing(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try makeEditor(markdown)
        coordinator.flush()
        XCTAssertEqual(writes, 0, "opening wrote \(markdown)", file: file, line: line)
    }

    // MARK: - 1. Indented code blocks

    func testIndentedCodeBlocksAreCode() {
        let text = "Intro\n\n    let a = 1\n\n    b *not* italic\n\nAfter"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), text, "code is shown as typed, its indentation too")
        XCTAssertEqual(kind(text, at: "let a"), .code)
        XCTAssertEqual(kind(text, at: "b *not*"), .code, "an empty line between keeps the block")
        XCTAssertEqual(attribute(.noteCodeKind, text, at: "let a") as? String, "indented")
        XCTAssertTrue(isMonospaced(font(text, at: "let a")))
        XCTAssertEqual(kind(text, at: "After"), .paragraph)
        // A tab, after a heading, at the note's start.
        XCTAssertEqual(kind("\tcode", at: "code"), .code)
        XCTAssertEqual(kind("# H\n    code", at: "code"), .code)
        XCTAssertEqual(kind("    first", at: "first"), .code)
        // Under text it continues the paragraph (CommonMark): no code.
        XCTAssertEqual(kind("Text\n    more", at: "more"), .paragraph)
        assertRoundTrip("Text\n    more")
        // In a list it is the item's (a line of it, a nested item): no code.
        XCTAssertNotNil(attribute(.noteContinuation, "- a\n\n    more", at: "more"))
        XCTAssertEqual(kind("- a\n    - b", at: "b"), .bullet)
        XCTAssertEqual(kind("1. a\n\n    para", at: "para"), .paragraph)
        // A footnote's further paragraph is no code either; a fence indented by four is code, no fence.
        XCTAssertEqual(kind("[^1]: note\n\n    more", at: "more"), .paragraph)
        XCTAssertEqual(kind("x\n\n    ```\n    y", at: "```"), .code)
        assertRoundTrip("x\n\n    ```\n    y")
        // Copied as a block of code without its four columns.
        let html = RichCopy.html(fromMarkdown: "Intro\n\n    let a = 1\n      b\n\nAfter")
        XCTAssertTrue(html.contains("<pre><code>let a = 1\n  b</code></pre>"), html)
    }

    func testIndentedCodeComesBackAfterEdits() throws {
        try makeEditor("Intro\n\n    let a = 1")
        cursor(atEndOf: "let a = 1")
        type("\nb")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\n    let a = 1\n    b", "Return keeps the line's indentation")
        XCTAssertEqual(markdown, stored)
        // Return on an empty line of it ends the block: that line is text again.
        type("\n\n")
        type("text")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\n    let a = 1\n    b\ntext")
        try makeEditor(stored)
        XCTAssertEqual(kind(stored, at: "text"), .paragraph)
        try assertOpeningWritesNothing("Intro\n\n    let a = 1\n\tb\n\n    c\n")
    }

    // MARK: - 2. Setext headings over paragraphs

    func testSetextHeadingOfSeveralLines() {
        let text = "Intro\n\nFirst line\nsecond *line*\n===\nBody"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "Intro\n\nFirst line\nsecond line\nBody")
        XCTAssertEqual(kind(text, at: "First"), .heading(1))
        XCTAssertEqual(kind(text, at: "second"), .heading(1))
        XCTAssertEqual(kind(text, at: "Body"), .paragraph)
        XCTAssertEqual(attribute(.noteSetext, text, at: "First") as? String, "")
        XCTAssertEqual(attribute(.noteSetext, text, at: "second") as? String, "===")
        // Right under text at the note's start, under a heading, under code; twice in a row.
        assertRoundTrip("a\nb\nc\n---")
        XCTAssertEqual(kind("a\nb\nc\n---", at: "a"), .heading(2))
        XCTAssertEqual(kind("# T\na\nb\n===", at: "a"), .heading(1))
        assertRoundTrip("A\n===\nB\nC\n---\nD")
        XCTAssertEqual(kind("A\n===\nB\nC\n---\nD", at: "B"), .heading(2))
        XCTAssertEqual(kind("    code\na\n===", at: "a"), .heading(1))
        // Still as typed: under a list item or a quote (lazy lines of them), a first line indented, a definition in it.
        XCTAssertEqual(shown("- item\nlazy\n---"), "•\titem\nlazy\n---")
        XCTAssertEqual(kind("> q\nlazy\n===", at: "lazy"), .paragraph)
        XCTAssertEqual(kind("  a\nb\n===", at: "b"), .paragraph)
        XCTAssertEqual(kind("[x]: https://x.y\nb\n===", at: "b"), .paragraph)
        for fixture in ["- item\nlazy\n---", "> q\nlazy\n===", "  a\nb\n===", "a\n===\n===", "a\n\nb\n---\n---"] { assertRoundTrip(fixture) }
        // Copied as one heading; previews without the underline.
        let html = RichCopy.html(fromMarkdown: "a\nb\n===\nBody")
        XCTAssertTrue(html.contains("<h1>a\nb</h1><p>Body</p>"), html)
    }

    func testEditingAHeadingOfSeveralLines() throws {
        try makeEditor("a\nb\n===\nBody")
        XCTAssertEqual(screen, "a\nb\nBody")
        cursor(atEndOf: "a")
        type("x")
        coordinator.flush()
        XCTAssertEqual(stored, "ax\nb\n===\nBody")
        cursor(atEndOf: "b")
        type("y")
        coordinator.flush()
        XCTAssertEqual(stored, "ax\nby\n===\nBody")
        try assertOpeningWritesNothing("Intro\n\nOne\ntwo\n---\nBody")
    }

    func testTypingAnUnderlineMakesAHeadingAtOnce() throws {
        try makeEditor("")
        type("Title\n===")
        XCTAssertEqual(screen, "Title\n===")
        type("\n")
        XCTAssertEqual(screen, "Title\n", "the line is a heading at once, the cursor on a new line")
        XCTAssertEqual(kind(markdown, at: "Title"), .heading(1))
        let paragraph = (screen as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        XCTAssertEqual(NoteMarkdown.paragraphKind(in: textView.noteStorage!, at: paragraph.location).0, .heading(1))
        XCTAssertEqual(textView.selectedRange.location, (screen as NSString).length)
        coordinator.flush()
        XCTAssertEqual(stored, "Title\n===\n")
        XCTAssertEqual(undo.undoActionName, "Make Heading")
        // One step of Undo: the underline as typed, the Return not made.
        undoStep()
        XCTAssertEqual(stored, "Title\n===")
        XCTAssertEqual(screen, "Title\n===")
        redoStep()
        XCTAssertEqual(stored, "Title\n===\n")
        XCTAssertEqual(screen, "Title\n")
        type("Body")
        coordinator.flush()
        XCTAssertEqual(stored, "Title\n===\nBody")
        XCTAssertEqual(NoteMarkdown.paragraphKind(in: textView.noteStorage!, at: (screen as NSString).range(of: "Body").location).0, .paragraph)
    }

    func testTypingADashUnderlineUnderTwoLines() throws {
        try makeEditor("Intro\n\nfirst\nsecond **bold**")
        cursor(atEndOf: "second bold")
        type("\n---\n")
        coordinator.flush()
        XCTAssertEqual(stored, "Intro\n\nfirst\nsecond **bold**\n---\n")
        XCTAssertEqual(kind(stored, at: "first"), .heading(2))
        XCTAssertEqual(NoteMarkdown.paragraphKind(in: textView.noteStorage!, at: (screen as NSString).range(of: "first").location).0, .heading(2))
        XCTAssertEqual(screen, "Intro\n\nfirst\nsecond bold\n")
        // After an empty line `---` is a divider as before.
        try makeEditor("Text\n")
        textView.selectedRange = NSRange(location: (screen as NSString).length, length: 0)
        type("\n---\n")
        coordinator.flush()
        XCTAssertEqual(stored, "Text\n\n---\n")
        XCTAssertEqual(undo.undoActionName, "Insert Divider")
    }

    // MARK: - 3. Inline HTML

    static let marks = "<u>under</u> <sub>2</sub> <sup>3</sup> <kbd>⌘</kbd> <mark>hi</mark> <b>bb</b> <strong>ss</strong> <i>ii</i> <em>ee</em> <s>xx</s> <del>dd</del> <code>cc</code> <a href=\"https://example.com/?a=1&amp;b=2\">site</a>"

    func testInlineHTMLMarksAreShownAndComeBack() {
        let text = Self.marks
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "under 2 3 ⌘ hi bb ss ii ee xx dd cc site")
        XCTAssertEqual(attribute(.underlineStyle, text, at: "under") as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertLessThan(attribute(.baselineOffset, text, at: "2") as? CGFloat ?? 0, 0)
        XCTAssertGreaterThan(attribute(.baselineOffset, text, at: "3") as? CGFloat ?? 0, 0)
        XCTAssertLessThan(font(text, at: "3")?.pointSize ?? 99, font(text, at: "under")?.pointSize ?? 0)
        XCTAssertTrue(isMonospaced(font(text, at: "⌘")))
        XCTAssertNotNil(attribute(.backgroundColor, text, at: "⌘"), "a key has its tint")
        XCTAssertEqual(attribute(.noteKeyboard, text, at: "⌘") as? String, "<kbd>")
        XCTAssertNotNil(attribute(.noteHighlight, text, at: "hi"))
        XCTAssertEqual(attribute(.noteHighlightTag, text, at: "hi") as? String, "<mark>")
        for bold in ["bb", "ss"] { XCTAssertTrue(NoteMarkdown.isBold(font(text, at: bold)!), bold) }
        for italic in ["ii", "ee"] { XCTAssertTrue(NoteMarkdown.isItalic(font(text, at: italic)!), italic) }
        for struck in ["xx", "dd"] { XCTAssertEqual(attribute(.strikethroughStyle, text, at: struck) as? Int, NSUnderlineStyle.single.rawValue) }
        XCTAssertEqual(attribute(.noteCode, text, at: "cc") as? String, "<code>")
        XCTAssertTrue(isMonospaced(font(text, at: "cc")))
        XCTAssertEqual(attribute(.noteLinkURL, text, at: "site") as? String, "https://example.com/?a=1&b=2", "entities read in href")
        // Nesting with Markdown and with each other, the case of a tag kept.
        for fixture in ["**<u>a</u>**", "<u>**a**</u>", "<b>a *b* c</b>", "<kbd>Ctrl</kbd>+<kbd>C</kbd>", "<B>x</B>", "<u>a <u>b</u></u>",
                        "H<sub>2</sub>O and E=mc<sup>2</sup>", "<a href='https://x.y' title=\"t\">a **b**</a>", "<code>a*b*</code>",
                        "<u>`code`</u>", "<mark>==x==</mark>", "# <u>Heading</u>", "- <kbd>⌘</kbd> item", "> <sup>1</sup> quote"] {
            assertRoundTrip(fixture)
        }
        XCTAssertTrue(NoteMarkdown.isBold(font("<B>x</B>", at: "x")!))
        XCTAssertEqual(shown("<code>a*b*</code>"), "a*b*", "nothing inside <code> is a mark")
        // Unpaired, closed with another case, empty, `<a>` without href: as typed, the tags dimmed.
        for literal in ["<b>x</B>", "<u>open", "close</u>", "<u></u>", "<a name=\"x\">t</a>"] {
            assertRoundTrip(literal)
            XCTAssertEqual(shown(literal), literal)
        }
        XCTAssertEqual(attribute(.noteHTML, "<b>x</B>", at: "<b>") as? String, "tag")
        // Previews read the text; Copy as HTML writes the marks, links only with an address that opens.
        XCTAssertEqual(NoteInline.plain("<u>a</u> <kbd>b</kbd> <!-- c -->d"), "a b d")
        let html = RichCopy.inlineHTML("<u>a</u> <sub>2</sub> <kbd>k</kbd> <a href=\"javascript:x\">j</a> <span>s</span>")
        XCTAssertTrue(html.contains("<u>a</u> <sub>2</sub> <kbd>k</kbd> j &lt;span&gt;s&lt;/span&gt;"), html)
    }

    func testRawHTMLIsShownAsTypedAndDimmed() {
        let text = "a <br> b<br/>c <!-- note --> <span class=\"x\">y</span> <img src=\"p.png\"> <?php x ?>"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), text)
        XCTAssertEqual(attribute(.noteHTML, text, at: "<br>") as? String, "br")
        XCTAssertEqual(attribute(.noteHTML, text, at: "<br/>") as? String, "br")
        XCTAssertEqual(attribute(.noteHTML, text, at: "<!--") as? String, "comment")
        XCTAssertEqual(attribute(.noteHTML, text, at: "<span") as? String, "tag")
        XCTAssertEqual(attribute(.noteHTML, text, at: "<img") as? String, "tag")
        XCTAssertTrue(isMonospaced(font(text, at: "<span")))
        XCTAssertFalse(isMonospaced(font(text, at: "<!--")))
        XCTAssertEqual(attribute(.foregroundColor, text, at: "<img") as? UIColor, NoteMarkdown.secondaryColor)
        XCTAssertNil(attribute(.noteHTML, text, at: "y</span>"), "the text between tags is text")
        // No marks inside a tag; not in code, not escaped, not from entities.
        assertRoundTrip("<span title=\"*a*\">x</span>")
        XCTAssertEqual(shown("<span title=\"*a*\">x</span>"), "<span title=\"*a*\">x</span>")
        for literal in ["`<b>`", "\\<b>", "&lt;b&gt;"] {
            assertRoundTrip(literal)
            XCTAssertNil(attribute(.noteHTML, literal, at: "<b>"), literal)
        }
        XCTAssertEqual(NoteInline.spans(in: "a < b > c").filter { $0.kind == .html }.count, 0)
    }

    func testHTMLBlocksAreShownAsSource() {
        let text = "Intro\n\n<div>\n<b>bold?</b> *x*\n</div>\n\nAfter **b**"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "Intro\n\n<div>\n<b>bold?</b> *x*\n</div>\n\nAfter b")
        XCTAssertEqual(kind(text, at: "<div>"), .code)
        XCTAssertEqual(attribute(.noteCodeKind, text, at: "<b>bold") as? String, "html")
        XCTAssertEqual(attribute(.foregroundColor, text, at: "<b>bold") as? UIColor, NoteMarkdown.secondaryColor)
        XCTAssertTrue(isMonospaced(font(text, at: "</div>")))
        XCTAssertEqual(kind(text, at: "After"), .paragraph)
        // No code tint.
        let attributed = NoteMarkdown.attributed(from: text)
        let line = attributed.attributedSubstring(from: (attributed.string as NSString).paragraphRange(for: (attributed.string as NSString).range(of: "<div>")))
        XCTAssertNil(NoteLayoutFragment.decoration(for: line))
        // The other kinds: a comment, a script to its end, `<details>`, a tag alone after an empty line; inside them nothing
        // is read.
        for (fixture, inside) in [("<!-- a\n**b**\n-->\nAfter", "**b**"), ("<script>\nlet a = 1\n\nlet b\n</script>", "let b"),
                                  ("<details>\n<summary>S</summary>\n- not a list\n</details>", "- not a list"),
                                  ("x\n\n<img src=\"a.png\">\nmore", "more"), ("<?xml version=\"1.0\"?>", "<?xml")] {
            assertRoundTrip(fixture)
            XCTAssertEqual(attribute(.noteCodeKind, fixture, at: inside) as? String, "html", fixture)
        }
        // A tag alone under text continues the paragraph: inline, as typed.
        XCTAssertEqual(kind("Text\n<img src=\"a.png\">", at: "<img"), .paragraph)
        XCTAssertEqual(attribute(.noteHTML, "Text\n<img src=\"a.png\">", at: "<img") as? String, "tag")
        // In a list: the item's.
        XCTAssertEqual(kind("- a\n  <div>x</div>", at: "<div>"), .paragraph)
        // After a list and an empty line, unindented: the list has ended, a block begins (found on the Mac).
        XCTAssertEqual(attribute(.noteCodeKind, "1. a\n\n    more of a\n\n<details>\n<summary>S</summary>", at: "<details>") as? String, "html")
        XCTAssertNotNil(attribute(.noteContinuation, "1. a\n\n    more of a\n\n<details>", at: "more"))
        // Copied as source, never as HTML.
        let html = RichCopy.html(fromMarkdown: "<div onclick=\"x\">\n<script>alert(1)</script>\n</div>")
        XCTAssertFalse(html.contains("<script>"), html)
        XCTAssertTrue(html.contains("&lt;div onclick=&quot;x&quot;&gt;"), html)
    }

    func testHTMLBlockLinesComeBackAfterEdits() throws {
        try assertOpeningWritesNothing("<div>\n<p>x</p>\n</div>\n\n" + Self.marks + "\n\n    code")
        try makeEditor("<div>\n</div>")
        cursor(atEndOf: "<div>")
        type("\n<p>x</p>")
        coordinator.flush()
        XCTAssertEqual(stored, "<div>\n<p>x</p>\n</div>")
    }

    // MARK: - Typing and the Underline command

    func testTypingTagsFormatsAtTheClosingBracket() throws {
        try makeEditor("")
        type("Press <kbd>K</kbd> now")
        XCTAssertEqual(screen, "Press K now")
        coordinator.flush()
        XCTAssertEqual(stored, "Press <kbd>K</kbd> now")
        XCTAssertFalse(isMonospaced(textView.noteStorage!.attribute(.font, at: (screen as NSString).range(of: "now").location, effectiveRange: nil) as? UIFont),
                       "typed on after the key: plain again")
        try makeEditor("")
        type("<u>x</u>")
        XCTAssertEqual(screen, "x")
        XCTAssertEqual(undo.undoActionName, "Underline")
        // Undo takes back only the format: the tags stand as typed.
        undoStep()
        XCTAssertEqual(screen, "<u>x</u>")
        XCTAssertEqual(stored, "<u>x</u>")
        redoStep()
        XCTAssertEqual(screen, "x")
        XCTAssertEqual(stored, "<u>x</u>")
        // An opening tag alone stays text (dimmed); a closing `>` of other text formats nothing.
        try makeEditor("")
        type("a <span>b -> c")
        coordinator.flush()
        XCTAssertEqual(stored, "a <span>b -> c")
        XCTAssertEqual(screen, "a <span>b -> c")
    }

    func testUnderlineCommand() throws {
        try makeEditor("Plain word here")
        select("word")
        step { controller.perform(.toggleInline("<u>")) }
        coordinator.flush()
        XCTAssertEqual(stored, "Plain <u>word</u> here")
        XCTAssertEqual(undo.undoActionName, "Underline")
        XCTAssertEqual(textView.noteStorage!.attribute(.underlineStyle, at: 6, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
        undoStep()
        XCTAssertEqual(stored, "Plain word here")
        redoStep()
        XCTAssertEqual(stored, "Plain <u>word</u> here")
        // Again on underlined text: off.
        select("word")
        step { controller.perform(.toggleInline("<u>")) }
        coordinator.flush()
        XCTAssertEqual(stored, "Plain word here")
        // Over bold text and with ⌘U (the text view's key command, the system's toggleUnderline).
        try makeEditor("**bold** x")
        select("bold")
        step { textView.toggleUnderline(nil) }
        coordinator.flush()
        XCTAssertEqual(stored, "**<u>bold</u>** x")
        XCTAssertTrue(NoteKeyCommands.items.contains { $0.input == "u" && $0.modifiers == .command && $0.action == .inline("<u>") })
        // Without a selection, what is typed next.
        try makeEditor("a")
        cursor(atEndOf: "a")
        step { controller.perform(.toggleInline("<u>")) }
        type("b")
        coordinator.flush()
        XCTAssertEqual(stored, "a<u>b</u>")
    }

    func testEditingAnHTMLLink() {
        XCTAssertEqual(NoteInline.htmlLinkTag("<a href=\"https://a\" title=\"t\">", replacingHrefWith: "https://b"), "<a href=\"https://b\" title=\"t\">")
        XCTAssertEqual(NoteInline.htmlLinkTag("<A HREF=x>", replacingHrefWith: "https://b?q=\"1\""), "<A HREF=\"https://b?q=%221%22\">")
        XCTAssertEqual(NoteInline.decodingEntities("a&amp;b&quot;&unknown;"), "a&b\"&unknown;")
    }

    // MARK: - 4. Entities

    func testEveryHTML5EntityAndNumber() {
        XCTAssertEqual(HTMLEntities.table.count, 2125)
        let text = "&CounterClockwiseContourIntegral; &NotEqualTilde; &frac78; &hearts; &zwj; &#x10FFFF; &#1114112; &#xD800; &#0; &#65;&#X42;"
        assertRoundTrip(text)
        XCTAssertEqual(shown(text), "\u{2233} \u{2242}\u{338} \u{215E} \u{2665} \u{200D} \u{10FFFF} \u{FFFD} \u{FFFD} \u{FFFD} AB")
        XCTAssertEqual(attribute(.noteEntity, text, at: "⅞") as? String, "&frac78;")
        // A line break, a tab and control characters stay as typed; too many digits, unknown names too.
        for literal in ["&NewLine;", "&Tab;", "&#10;", "&#x9;", "&#127;", "&#12345678;", "&#x1234567;", "&nosuch;", "&#;", "&#x;"] {
            assertRoundTrip(literal)
            XCTAssertEqual(shown(literal), literal, literal)
        }
        XCTAssertEqual(NoteInline.plain("a &frac12; b"), "a ½ b")
    }

    func testOpeningNeverWritesAnyOfThem() throws {
        try assertOpeningWritesNothing("""
        Intro

            let a = 1

        One
        two
        ===
        \(Self.marks)
        <div>
        x
        </div>

        &frac78; &#x1F600; a <br> b
        """)
    }
}
