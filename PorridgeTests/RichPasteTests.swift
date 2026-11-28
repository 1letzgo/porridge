import UIKit
import XCTest
@testable import Porridge

/// Copying from a note gives its Markdown; pasting rich text (HTML, RTF, attributed text) gives Markdown too.
@MainActor
final class RichPasteTests: XCTestCase {
    // MARK: Copy

    private func editor(_ markdown: String) -> (NoteTextCoordinator, NotePlatformTextView, () -> String) {
        var stored = markdown
        let controller = NoteEditorController()
        let coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { stored }, set: { stored = $0 }), controller: controller)
        let textView = NotePlatformTextView(usingTextLayoutManager: true)
        textView.coordinator = coordinator
        textView.delegate = coordinator
        coordinator.textView = textView
        coordinator.load(stored)
        controller.bind(coordinator)
        textView.isEditable = true
        return (coordinator, textView, { coordinator.flush(); return stored })
    }

    /// The range of `text` in what the text view shows ("•\t" and checkboxes in front of list items).
    private func range(of text: String, in textView: NotePlatformTextView) -> NSRange {
        let range = (textView.text as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not shown")
        return range
    }

    private func copied(_ markdown: String, selecting text: String? = nil) -> String? {
        let (coordinator, textView, _) = editor(markdown)
        textView.selectedRange = text.map { range(of: $0, in: textView) } ?? NSRange(location: 0, length: (textView.text as NSString).length)
        return coordinator.selectedMarkdown()
    }

    func testCopyingAChecklistGivesItsMarkdown() {
        XCTAssertEqual(copied("- [ ] One\n- [x] Two"), "- [ ] One\n- [x] Two", "no U+FFFC, no tab")
        XCTAssertEqual(copied("- [ ] One\n- [x] Two", selecting: "Two"), "- [x] Two", "a whole item keeps its box")
    }

    func testCopyingANumberedListGivesItsMarkdown() {
        XCTAssertEqual(copied("1. First\n2. Second\n  - Deep"), "1. First\n2. Second\n  - Deep")
        XCTAssertEqual(copied("- Item"), "- Item", "no •⇥")
        XCTAssertEqual(copied("- Item", selecting: "tem"), "tem", "inside a line: its text only")
    }

    func testCopyingBoldTextKeepsItsMarks() {
        XCTAssertEqual(copied("Some **bold** and *italic* text"), "Some **bold** and *italic* text")
        XCTAssertEqual(copied("Some **bold** text", selecting: "bold"), "**bold**")
        XCTAssertEqual(copied("Some **bold** text", selecting: "me bo"), "me **bo**")
    }

    func testCopyingAMixedSelection() {
        let markdown = "# Title\n- Item **x**\n- [ ] Task\nPlain *it*"
        XCTAssertEqual(copied(markdown), markdown)
        // Begun inside the heading: its letters without the heading (and not bold).
        let (coordinator, textView, _) = editor(markdown)
        let start = range(of: "tle", in: textView).location
        let end = range(of: "Task", in: textView)
        textView.selectedRange = NSRange(location: start, length: end.location + end.length - start)
        XCTAssertEqual(coordinator.selectedMarkdown(), "tle\n- Item **x**\n- [ ] Task")
        XCTAssertNil({ textView.selectedRange = NSRange(location: 2, length: 0); return coordinator.selectedMarkdown() }())
    }

    // MARK: Paste into the editor

    func testOneLineGoesIntoTheLineAtTheCursor() {
        let (coordinator, textView, stored) = editor("- Hello world")
        textView.selectedRange = NSRange(location: range(of: "world", in: textView).location, length: 0)
        XCTAssertTrue(coordinator.pasteMarkdown("**big** ", always: true))
        XCTAssertEqual(stored(), "- Hello **big** world", "into the item, formatted")
    }

    func testSeveralLinesGoOnLinesOfTheirOwn() {
        let (coordinator, textView, stored) = editor("Before after")
        textView.selectedRange = NSRange(location: range(of: " after", in: textView).location, length: 0)
        XCTAssertTrue(coordinator.pasteMarkdown("# Head\n- one", always: true))
        XCTAssertEqual(stored(), "Before\n# Head\n- one\n after")

        // An empty list item gives way to the pasted list.
        let (list, listView, listStored) = editor("- ")
        listView.selectedRange = NSRange(location: (listView.text as NSString).length, length: 0)
        XCTAssertTrue(list.pasteMarkdown("- a\n- b", always: true))
        XCTAssertEqual(listStored(), "- a\n- b")
    }

    func testPlainTextWithoutBlocksIsLeftToTheTextView() {
        let (coordinator, _, _) = editor("Text")
        XCTAssertFalse(coordinator.pasteMarkdown("**plain**"), "without `always` only blocks and links")
    }

    // MARK: Which content wins

    func testOwnMarkdownWinsThenMarkdownTextThenRichText() {
        XCTAssertEqual(RichPaste.markdown(for: .init(own: "- [ ] mine", plain: "x", html: "<p>y</p>")), "- [ ] mine")
        XCTAssertEqual(RichPaste.markdown(for: .init(plain: "**x** and more", html: "<p>y</p>")), "**x** and more")
        // A browser's plain text of a list is no Markdown worth more than the list's HTML.
        XCTAssertEqual(RichPaste.markdown(for: .init(plain: "1. a", html: "<ol><li><b>a</b></li></ol>")), "1. **a**")
        XCTAssertEqual(RichPaste.markdown(for: .init(plain: "1. a")), "1. a")
        XCTAssertNil(RichPaste.markdown(for: .init(plain: "Just a sentence.")))
        XCTAssertEqual(RichPaste.markdown(for: .init(plain: "hello", html: "<p>hello</p>")), "hello")
        XCTAssertNil(RichPaste.markdown(for: .init()))
    }

    func testLooksLikeMarkdown() {
        XCTAssertTrue(RichPaste.looksLikeMarkdown("# Heading\ntext"))
        XCTAssertTrue(RichPaste.looksLikeMarkdown("a [link](https://x.com)"))
        XCTAssertTrue(RichPaste.looksLikeMarkdown("| a | b |\n|---|---|\n| 1 | 2 |"))
        XCTAssertTrue(RichPaste.looksLikeMarkdown("- item"))
        XCTAssertFalse(RichPaste.looksLikeMarkdown("- item", strict: true))
        XCTAssertFalse(RichPaste.looksLikeMarkdown("#tag and a sentence"))
        XCTAssertFalse(RichPaste.looksLikeMarkdown("3 * 4 = 12"))
        XCTAssertFalse(RichPaste.looksLikeMarkdown(""))
    }

    // MARK: HTML

    func testHTMLMarksAndLinks() {
        XCTAssertEqual(RichPaste.markdown(fromHTML: #"<p>Hello <b>bold</b> and <i>it</i> <a href="https://x.com">a link</a></p>"#),
                       "Hello **bold** and *it* [a link](https://x.com)")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p><strong>Bold <em>both</em></strong> <s>gone</s> <code>x</code></p>"),
                       "**Bold *both*** ~~gone~~ `x`")
        // Fonts, colors and sizes go; a link without an address is text.
        XCTAssertEqual(RichPaste.markdown(fromHTML: ##"<font face="Comic Sans" color="red" size="7">Loud</font> <a href="#top">top</a>"##), "Loud top")
    }

    func testHTMLLists() {
        let html = "<ul><li>One</li><li>Two<ul><li>Deep<ol><li>Deeper</li></ol></li></ul></li></ul><ol start=\"3\"><li>Third</li><li><p>Fourth</p></li></ol>"
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), "- One\n- Two\n  - Deep\n    1. Deeper\n3. Third\n4. Fourth")
        let checks = #"<ul><li><input type="checkbox" checked> Done</li><li><input type="checkbox"> Open</li><li>☐ Boxed</li></ul>"#
        XCTAssertEqual(RichPaste.markdown(fromHTML: checks), "- [x] Done\n- [ ] Open\n- [ ] Boxed")
    }

    func testHTMLHeadingsAndBlocks() {
        let html = "<h1>Title</h1><h2><b>Sub</b></h2><h5>Small</h5><p>Body</p><blockquote><p>Quoted</p></blockquote><hr><pre>let a = 1\n  b</pre>"
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), "# Title\n## Sub\n##### Small\nBody\n> Quoted\n---\n```\nlet a = 1\n  b\n```")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>"),
                       "| A | B |\n| --- | --- |\n| 1 | 2 |")
        // A table that lays out a mail: its cells' lines.
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<table><tr><td><p>Hello</p><p>there</p></td></tr></table>"), "Hello\nthere")
    }

    func testHTMLFromGoogleDocsAndWord() {
        let docs = #"<meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1"><p dir="ltr"><span style="font-size:11pt;font-family:Arial;color:#000000;font-weight:700;">Bold</span><span style="font-size:11pt;font-style:italic;"> words</span></p></b>"#
        XCTAssertEqual(RichPaste.markdown(fromHTML: docs), "**Bold** *words*")
        let word = #"<html><head><style>p.MsoNormal{margin:0}</style></head><body><p class=MsoListParagraph><span style='mso-list:Ignore'>·<span>&nbsp;&nbsp;</span></span>Item</p><!-- comment --></body></html>"#
        XCTAssertEqual(RichPaste.markdown(fromHTML: word), "Item")
    }

    func testHTMLTextAndEmptyInput() {
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>Fish &amp; chips&#33;<br>Line&nbsp;two</p><p><br></p><p>After</p>"), "Fish & chips!\nLine two\n\nAfter")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "  lots   of\n spaces  "), "lots of spaces")
        XCTAssertEqual(RichPaste.markdown(fromHTML: ""), "")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<html><head><title>T</title><script>if (a < b) {}</script></head><body> </body></html>"), "")
    }

    // MARK: Attributed text

    private func string(_ text: String, _ font: UIFont = .systemFont(ofSize: 12), _ extra: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.red]
        attributes.merge(extra) { $1 }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private func listStyle(_ lists: [NSTextList]) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.textLists = lists
        return style
    }

    func testAttributedMarksHeadingsAndLinks() {
        let text = NSMutableAttributedString()
        text.append(string("Title\n", .boldSystemFont(ofSize: 24)))
        text.append(string("Some "))
        text.append(string("bold", .boldSystemFont(ofSize: 12)))
        text.append(string(" and "))
        text.append(string("it", .italicSystemFont(ofSize: 12)))
        text.append(string(" "))
        text.append(string("link", .systemFont(ofSize: 12), [.link: URL(string: "https://example.com")!]))
        text.append(string(" "))
        text.append(string("gone", .systemFont(ofSize: 12), [.strikethroughStyle: NSUnderlineStyle.single.rawValue]))
        text.append(string("\nPlain body text that is long enough to be the body.\n"))
        text.append(string("Code line\n", .monospacedSystemFont(ofSize: 12, weight: .regular)))
        XCTAssertEqual(RichPaste.markdown(from: text),
                       "# Title\nSome **bold** and *it* [link](https://example.com) ~~gone~~\nPlain body text that is long enough to be the body.\n```\nCode line\n```")
    }

    func testAttributedLists() {
        let bullets = NSTextList(markerFormat: .disc, options: 0)
        let circles = NSTextList(markerFormat: .circle, options: 0)
        let numbers = NSTextList(markerFormat: .decimal, options: 0)
        let text = NSMutableAttributedString()
        text.append(string("\t•\tOne\n", .systemFont(ofSize: 12), [.paragraphStyle: listStyle([bullets])]))
        text.append(string("\t•\tTwo\n", .systemFont(ofSize: 12), [.paragraphStyle: listStyle([bullets])]))
        text.append(string("\t◦\tDeep\n", .systemFont(ofSize: 12), [.paragraphStyle: listStyle([bullets, circles])]))
        text.append(string("\t1.\tFirst\n", .systemFont(ofSize: 12), [.paragraphStyle: listStyle([numbers])]))
        text.append(string("\t2.\t", .systemFont(ofSize: 12), [.paragraphStyle: listStyle([numbers])]))
        text.append(string("Second", .boldSystemFont(ofSize: 12), [.paragraphStyle: listStyle([numbers])]))
        text.append(string("\n• Typed bullet"))
        XCTAssertEqual(RichPaste.markdown(from: text), "- One\n- Two\n  - Deep\n1. First\n2. **Second**\n- Typed bullet")
        XCTAssertEqual(RichPaste.markdown(from: NSAttributedString()), "")
    }

    func testRTFGoesThroughTheAttributedReader() throws {
        let text = NSMutableAttributedString(attributedString: string("Hello ", UIFont(name: "Helvetica", size: 12)!))
        text.append(string("world", UIFont(name: "Helvetica-Bold", size: 12)!))
        let rtf = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        XCTAssertEqual(RichPaste.markdown(for: .init(plain: "Hello world", rtf: rtf)), "Hello **world**")
    }

    // MARK: Copy as HTML

    func testCopiedHTMLAndItsWayBack() {
        let markdown = "# Title\n- a\n  - b\n- [x] done\n1. one\n2. two\nSome **bold**, *it* and [l](https://x.y)\n> quoted\n```\ncode <x>\n```"
        let html = RichCopy.html(fromMarkdown: markdown)
        XCTAssertTrue(html.contains("<h1>Title</h1>"))
        XCTAssertTrue(html.contains("<ul><li>a<ul><li>b</li></ul></li>"), html)
        XCTAssertTrue(html.contains("<strong>bold</strong>"))
        XCTAssertTrue(html.contains("<a href=\"https://x.y\">l</a>"))
        XCTAssertTrue(html.contains("code &lt;x&gt;"))
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), markdown)
        let items = RichCopy.items(for: markdown)
        XCTAssertEqual(items["public.utf8-plain-text"] as? String, markdown)
        XCTAssertEqual((items[RichPaste.markdownType] as? Data).flatMap { String(data: $0, encoding: .utf8) }, markdown)
        XCTAssertNotNil(items["public.html"] as? Data)
    }

    // MARK: Underline, raised, lowered, keys

    func testUnderlineRaisedLoweredAndKeysBecomeTheEditorsTags() {
        // HTML tags (Word, Mail, a web page) and Google Docs' styles; a link's own underline is no underline.
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>An <u>under</u> x<sup>2</sup> H<sub>2</sub>O, press <kbd>⌘</kbd><kbd>K</kbd></p>"),
                       "An <u>under</u> x<sup>2</sup> H<sub>2</sub>O, press <kbd>⌘K</kbd>")
        XCTAssertEqual(RichPaste.markdown(fromHTML: #"<p><span style="text-decoration:underline">u</span> <span style="vertical-align:super">s</span> <a href="https://x.y" style="text-decoration:underline">link</a></p>"#),
                       "<u>u</u> <sup>s</sup> [link](https://x.y)")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p><b><u>both</u></b> <code>c</code></p>"), "<u>**both**</u> `c`")
        // Rich text: underline, the superscript level and a moved baseline.
        let font = UIFont.systemFont(ofSize: 12)
        let text = NSMutableAttributedString(string: "plain ", attributes: [.font: font])
        text.append(NSAttributedString(string: "under", attributes: [.font: font, .underlineStyle: NSUnderlineStyle.single.rawValue]))
        text.append(NSAttributedString(string: " E=mc", attributes: [.font: font]))
        text.append(NSAttributedString(string: "2", attributes: [.font: font, NSAttributedString.Key("NSSuperScript"): 1]))
        text.append(NSAttributedString(string: " CO", attributes: [.font: font]))
        text.append(NSAttributedString(string: "2", attributes: [.font: font, .baselineOffset: -3.0]))
        text.append(NSAttributedString(string: " site", attributes: [.font: font, .link: URL(string: "https://x.y")!, .underlineStyle: 1]))
        XCTAssertEqual(RichPaste.markdown(from: text), "plain <u>under</u> E=mc<sup>2</sup> CO<sub>2</sub> [site](https://x.y)")
    }

    func testTheTagsComeBackFromCopyAsHTML() {
        // Copy as HTML writes them, Paste reads them back unchanged, and the editor shows them as it shows typed tags.
        let markdown = "Press <kbd>⌘</kbd>, x<sup>2</sup>, H<sub>2</sub>O and <u>this</u>"
        let html = RichCopy.html(fromMarkdown: markdown)
        XCTAssertTrue(html.contains("<kbd>⌘</kbd>") && html.contains("<sup>2</sup>") && html.contains("<sub>2</sub>") && html.contains("<u>this</u>"), html)
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), markdown)
        let shown = NoteMarkdown.attributed(from: markdown)
        XCTAssertEqual(shown.string, "Press ⌘, x2, H2O and this")
        XCTAssertEqual(NoteMarkdown.markdown(from: shown), markdown)
    }
}
