import XCTest
import UIKit
@testable import Porridge

/// The editor's way from Markdown to rich text and back (`NoteMarkdown`, `NoteInline`) over texts as they come in:
/// AI summaries, imported reminders, templates, Obsidian/Bear notes, entry links, tables, code, lists, quotes,
/// underscores in words, stars in sums, emoji and umlauts. What comes back must be the text itself, or the text
/// with one of the normalizations listed in `allowedNormalizations` (all older than the inline reader).
@MainActor
final class EditorRoundTripTests: XCTestCase {
    /// The changes the editor makes to a text it writes back (only after an edit: opening never writes, see
    /// `testOpeningNeverWritesBack`). Each fixture below that is changed names its normalization.
    static let allowedNormalizations = [
        "number": "numbered items count on by one from their list's first number (`1. a`, `3. b` is `1. a`, `2. b`)",
        "indent": "one space in front of an item of a list's first level is dropped (` - a` is `- a`); deeper levels keep their whitespace as written",
        "check": "a checklist item is written `- [ ] ` / `- [x] ` (`* [ ]`, `+ [X]` too: the form `Todos.subtasks` reads); an empty `- [ ]` gets its space",
        "heading": "the space after `#` is one space",
        "entryLink": "a link to an entry carries its entry's current title, escaped as `EntryLinks.escape` does",
    ]

    private func roundTrip(_ markdown: String) -> String {
        NoteMarkdown.markdown(from: NoteMarkdown.attributed(from: markdown))
    }

    private func assertRoundTrip(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(roundTrip(markdown), markdown, file: file, line: line)
    }

    /// The visible text of a Markdown line (marks hidden).
    private func shown(_ markdown: String) -> String {
        NoteMarkdown.attributed(from: markdown).string
    }

    private func traits(_ markdown: String, at text: String) -> (bold: Bool, italic: Bool)? {
        let attributed = NoteMarkdown.attributed(from: markdown)
        let range = (attributed.string as NSString).range(of: text)
        guard range.location != NSNotFound, let font = attributed.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont else { return nil }
        return (NoteMarkdown.isBold(font), NoteMarkdown.isItalic(font))
    }

    // MARK: - Corpus

    static let aiSummary = """
    ## Summary
    The team agreed to ship **version 2.3** by *Friday*, pending the **QA sign-off**.

    ### Key Points
    - **Budget:** €12,500 approved for the *pilot* phase
    - **Timeline:** kickoff on 3 Dec, review on 17 Dec
      - Sub-point with *nested emphasis* and a `config_value`
    - Risks: ***critical*** dependency on the vendor API

    ### Decisions
    1. Use `snake_case` for the new fields
    2. Keep the old endpoint until **Q2**

    ### Action Items
    - [ ] **Anna:** send the contract draft
    - [ ] **Tom:** check the numbers (2 * 3 * 4 = 24)
    - [x] Book the room
    """

    static let reminders = """
    Groceries
    - [ ] Milk
    - [ ] Eggs (12)
    - [x] Bread
    - [ ] Call mum re: Sunday — "bring cake?"
    Notes from Reminders: due 28.11.2026, priority !!
    """

    static let template = """
    # Meeting: {{title}}
    **Date:** {{date}}
    **Attendees:**

    ## Agenda
    1.
    2.

    ## Notes

    ## Next Steps
    - [ ]\u{20}
    """

    static let obsidian = """
    # Project __Phoenix__
    Tags: #project #2026 #work_in_progress
    Link: [[Some Wiki Page]] and [[Other|alias]]
    _Started_ on 2026-11-01, see https://example.com/docs/my_file_name.pdf?x=1&y=2.
    > [!note] A callout
    > with *two* lines
    Footnote here[^1] and another[^long-note].
    [^1]: The first footnote.
    ==highlighted== and ~~struck~~ text, H~2~O stays.
    Escaped \\*stars\\* and \\_underscores\\_ and a backslash \\\\ at the end
    Bear style: *italic* /not italic/ and ::highlight::
    <https://autolink.example.org/path_with_underscores> and <mail@example.com>
    """

    static let codeAndTables = """
    Inline `**not bold**` and ``code with ` tick`` here.
    ```swift
    let total = a * b * c
    func do_it(_ x: Int) -> Int { x ** 2 }
    ```
    | Name | Value |
    | --- | --- |
    | **a** | 1 |
    | b_c | 2 |

    After the table.
    ---
    The end.
    """

    static let nestedLists = """
    - one
      - two
        - three
          - four
      - back to two
    1. first
    2. second
    3. third
    - [ ] open
      - [x] nested done
    > quote with **bold**
    > and a second line
    """

    static let wordsAndSums = """
    snake_case_name and __init__ and my_file_v2_final.txt
    2 * 3 * 4 = 24 and 2*3*4 and 5 * x
    a*b*c and a_b_c and *a*b and **a**b
    URL: http://example.com/a_b_c_d and www.example.com/x_y_z.
    Price: $5 * 2, rating ****, separator ** alone
    Ünïcödé **fett ä** und *kursiv ß* 🎉 **🎉 party 🎉** _émoji_ 👨‍👩‍👧
    """

    static let marksAndNesting = """
    **bold** *italic* __bold__ _italic_ ***both*** ___both___
    **a *b* c** and *a **b** c* and _a **b** c_ and __a *b* c__
    **_x_** and _**x**_ and *__x__* and __*x*__
    ***a** b* and ***a* b** and *a **b***
    *a*_b_ and **a**__b__
    unclosed **bold and *italic
    """

    func testCorpusComesBackUnchanged() {
        for fixture in [Self.aiSummary, Self.reminders, Self.template, Self.obsidian, Self.codeAndTables,
                        Self.wordsAndSums, Self.marksAndNesting] {
            let back = roundTrip(fixture).components(separatedBy: "\n")
            let lines = fixture.components(separatedBy: "\n")
            XCTAssertEqual(back.count, lines.count)
            for (a, b) in zip(back, lines) where a != b { XCTFail("\(a) ≠ \(b)") }
            XCTAssertEqual(roundTrip(fixture), fixture)
        }
    }

    func testListsComeBackWithTheirNormalizations() {
        assertRoundTrip(Self.nestedLists)
        XCTAssertEqual(roundTrip("1) a\n3. b"), "1) a\n2. b", Self.allowedNormalizations["number"]!)
        XCTAssertEqual(roundTrip("5. a\n9. b"), "5. a\n6. b", Self.allowedNormalizations["number"]!)
        XCTAssertEqual(roundTrip(" - a\n\t- b\n   - c"), "- a\n\t- b\n   - c", Self.allowedNormalizations["indent"]!)
        XCTAssertEqual(roundTrip("- [X] done\n- [ ]"), "- [x] done\n- [ ] ", Self.allowedNormalizations["check"]!)
        XCTAssertEqual(roundTrip("* [ ] a\n+ [X] b\n  * [x] c"), "- [ ] a\n- [x] b\n  - [x] c", Self.allowedNormalizations["check"]!)
        XCTAssertEqual(roundTrip("#   Title"), "# Title", Self.allowedNormalizations["heading"]!)
    }

    /// The marks of lists and quotes are written as they were read: an imported note is not rewritten by its first edit.
    func testListAndQuoteMarksComeBackAsWritten() {
        for fixture in [
            "* a\n* b\n  + c\n  + d\n* e",
            "- a\n* b\n+ c",
            "1) a\n2) b\n  1) c",
            "5. a\n6. b\n7. c",
            "0. zero\n1. one",
            "Intro\n3) x\n4) y\n\n10. ten\n11. eleven",
            "1. a\n   more\n2. b",
            "*   wide\n1.  wide\n-\ttab",
            ">> nested\n>x\n>\n> > spaced\n>\ttab",
        ] {
            assertRoundTrip(fixture)
        }
        // Shown as before: a bullet is "•", a number counts from the list's start.
        XCTAssertEqual(shown("* a\n+ b"), "•\ta\n•\tb")
        XCTAssertEqual(shown("5. a\n6. b"), "5.\ta\n6.\tb")
        XCTAssertEqual(shown(">> c"), "> c")
        // Every item of a list carries its start: the numbers count on from it when an item goes.
        let attributed = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: "5. a\n6. b\n7. c"))
        attributed.deleteCharacters(in: (attributed.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
        XCTAssertEqual(NoteMarkdown.markdown(from: attributed), "5. b\n6. c")
        // Mixed lists keep each item's mark.
        assertRoundTrip("- [ ] task\n* bullet\n1) one\n2. two\n> quote")
    }

    func testHeadingsFourToSix() {
        assertRoundTrip("#### Four\n##### Five\n###### Six **bold**\n####### seven is text")
        let attributed = NoteMarkdown.attributed(from: "### Three\n#### Four\n##### Five\n###### Six\nBody")
        XCTAssertEqual(attributed.string, "Three\nFour\nFive\nSix\nBody")
        func at(_ text: String) -> (NoteBlock.Kind, UIFont) {
            let location = (attributed.string as NSString).range(of: text).location
            return (NoteMarkdown.paragraphKind(in: attributed, at: location).0, attributed.attribute(.font, at: location, effectiveRange: nil) as! UIFont)
        }
        XCTAssertEqual(at("Four").0, .heading(4))
        XCTAssertEqual(at("Five").0, .heading(5))
        XCTAssertEqual(at("Six").0, .heading(6))
        // Sizes step down under a Subheading; every heading is bold, apart from body text.
        XCTAssertGreaterThan(at("Three").1.pointSize, at("Four").1.pointSize)
        XCTAssertGreaterThanOrEqual(at("Four").1.pointSize, at("Five").1.pointSize)
        XCTAssertGreaterThan(at("Five").1.pointSize, at("Six").1.pointSize)
        for heading in ["Four", "Five", "Six"] { XCTAssertTrue(NoteMarkdown.isBold(at(heading).1), heading) }
        XCTAssertFalse(NoteMarkdown.isBold(at("Body").1))
        XCTAssertEqual(NoteMarkdown.textColor(kind: .heading(6)), NoteMarkdown.secondaryColor)
        XCTAssertEqual(NoteTextCoordinator.shortcut(for: "#### "), .heading(4))
        XCTAssertEqual(NoteTextCoordinator.shortcut(for: "###### "), .heading(6))
        XCTAssertNil(NoteTextCoordinator.shortcut(for: "####### "))
        // Copied as HTML with their level; pasted HTML keeps it.
        XCTAssertTrue(RichCopy.html(fromMarkdown: "##### Five").contains("<h5>Five</h5>"))
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<h4>Four</h4><h6>Six</h6>"), "#### Four\n###### Six")
    }

    /// "---" right under a line of text is a Setext heading's underline (CommonMark): it is no divider, and it is kept as
    /// typed. Elsewhere it stays a divider.
    func testSetextUnderlineIsNoDivider() {
        func dividers(_ markdown: String) -> Int {
            NoteRichText.scan(markdown).filter { if case .block(.divider, _) = $0 { true } else { false } }.count
        }
        XCTAssertEqual(dividers("Text\n---"), 0)
        XCTAssertEqual(dividers("Text\n  ---  "), 0)
        assertRoundTrip("Text\n---\nmore")
        XCTAssertEqual(shown("Text\n---"), "Text", "a Setext heading: its underline kept on it, not shown")
        XCTAssertEqual(shown("a\nText\n---"), "a\nText", "a paragraph of two lines over it: a heading of both")
        XCTAssertEqual(dividers("Text\n\n---"), 1)
        XCTAssertEqual(dividers("# Title\n---"), 1)
        XCTAssertEqual(dividers("- item\n---"), 1)
        XCTAssertEqual(dividers("> quote\n---"), 1)
        XCTAssertEqual(dividers("Text\n***"), 1, "only dashes underline")
        XCTAssertEqual(dividers("Text\n- - -"), 1)
        XCTAssertEqual(dividers("Text\n---\n---"), 1, "after an underline a divider again")
        XCTAssertEqual(dividers("```\ncode\n```\n---"), 1)
    }

    func testEntryLinksComeBack() {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        EntryLinks.lookup = { $0 == id ? EntryLinks.Target(title: "Plan", symbol: "doc") : nil }
        defer { EntryLinks.lookup = { _ in nil } }
        let text = "See [Plan](porridge://entry/\(id.uuidString)) and **[Plan](porridge://entry/\(id.uuidString)) bold** _[Plan](porridge://entry/\(id.uuidString))_"
        assertRoundTrip(text)
        // "entryLink": the label is the entry's title now.
        XCTAssertEqual(roundTrip("[Old](porridge://entry/\(id.uuidString))"), "[Plan](porridge://entry/\(id.uuidString))", Self.allowedNormalizations["entryLink"]!)
        let link = NoteMarkdown.attributed(from: text)
        XCTAssertEqual(link.string.filter { $0 == "\u{FFFC}" }.count, 3, "every entry link is one attachment")
    }

    // MARK: - What is bold and italic

    func testBoldAndItalicByTheCommonMarkRules() {
        XCTAssertEqual(shown("__bold__ and _it_"), "bold and it")
        XCTAssertEqual(traits("__bold__ and _it_", at: "bold")?.bold, true)
        XCTAssertEqual(traits("__bold__ and _it_", at: "it")?.italic, true)
        // Underscores inside words are text.
        XCTAssertEqual(shown("snake_case_name my_file_v2.txt"), "snake_case_name my_file_v2.txt")
        // Stars between spaces are text; an odd one does not stop the pairs around it.
        XCTAssertEqual(shown("2 * 3 * 4"), "2 * 3 * 4")
        XCTAssertEqual(shown("a * b and *c*"), "a * b and c")
        XCTAssertEqual(traits("a * b and *c*", at: "c")?.italic, true)
        XCTAssertEqual(shown("**a** and * b"), "a and * b")
        // Inside code nothing is a mark (the backticks are hidden too).
        XCTAssertEqual(shown("`**x**` and **y**"), "**x** and y")
        XCTAssertEqual(traits("`**x**` and **y**", at: "x")?.bold, false)
        // Escapes are no marks; their backslash is hidden and written back.
        XCTAssertEqual(shown("\\*not\\* *yes*"), "*not* yes")
        assertRoundTrip("\\*not\\* *yes*")
        // Addresses keep their underscores and stars.
        XCTAssertEqual(shown("https://x.com/a_b_c_ and *x*"), "https://x.com/a_b_c_ and x")
        XCTAssertEqual(shown("[a_b](https://x.com/_y_)"), "a_b", "a link shows its text; its address has no marks")
        // Python's dunder names are bold by the rules (as in every CommonMark editor).
        XCTAssertEqual(shown("__init__"), "init")
        // Unclosed marks are text.
        XCTAssertEqual(shown("**open and *open"), "**open and *open")
    }

    func testTheDelimiterAsWrittenIsKept() {
        let attributed = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: "__a__ _b_ **c** *d*"))
        XCTAssertEqual(NoteMarkdown.markdown(from: attributed), "__a__ _b_ **c** *d*")
        // Typing inside a span keeps its delimiter.
        let at = (attributed.string as NSString).range(of: "a").location + 1
        attributed.insert(NSAttributedString(string: "x", attributes: attributed.attributes(at: at - 1, effectiveRange: nil)), at: at)
        XCTAssertEqual(NoteMarkdown.markdown(from: attributed), "__ax__ _b_ **c** *d*")
        // Typed right before an underscore span, a letter makes the underscore no mark: stars instead.
        attributed.insert(NSAttributedString(string: "z", attributes: NoteMarkdown.inlineAttributes(kind: .paragraph, bold: false, italic: false)), at: 0)
        XCTAssertEqual(NoteMarkdown.markdown(from: attributed), "z**ax** _b_ **c** *d*")
    }

    func testLinesTheEditorCannotWriteBackAreShownAsTyped() {
        // Bold inside bold has no font of its own.
        let line = "**a **b** c**"
        XCTAssertEqual(roundTrip(line), line)
        XCTAssertEqual(shown(line), line)
    }

    func testHeadingsKeepTheirMarks() {
        assertRoundTrip("# **Bold** title")
        assertRoundTrip("## A __b__ and _c_")
        XCTAssertEqual(shown("# **Bold** title"), "Bold title")
    }

    // MARK: - Struck through, highlighted, code

    private func attribute(_ key: NSAttributedString.Key, _ markdown: String, at text: String) -> Any? {
        let attributed = NoteMarkdown.attributed(from: markdown)
        let range = (attributed.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return attributed.attribute(key, at: range.location, effectiveRange: nil)
    }

    func testStrikeHighlightAndCodeAreShownWithoutMarks() {
        let line = "a ~~gone~~ b ==this== c `let x` d"
        XCTAssertEqual(shown(line), "a gone b this c let x d")
        XCTAssertEqual(attribute(.noteStrike, line, at: "gone") as? Bool, true)
        XCTAssertEqual(attribute(.strikethroughStyle, line, at: "gone") as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(attribute(.noteHighlight, line, at: "this") as? Bool, true)
        XCTAssertNotNil(attribute(.backgroundColor, line, at: "this"))
        XCTAssertEqual(attribute(.noteCode, line, at: "let x") as? String, "`")
        XCTAssertNotNil(attribute(.backgroundColor, line, at: "let x"))
        let code = attribute(.font, line, at: "let x") as? UIFont
        XCTAssertTrue(code?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true, "code is monospaced")
        XCTAssertNil(attribute(.backgroundColor, line, at: "d"))
        XCTAssertNil(attribute(.noteStrike, line, at: "b"))
        assertRoundTrip(line)
        // Inside code: no other mark, no tag color.
        let tag = "`#tag **x**` #real"
        XCTAssertEqual(shown(tag), "#tag **x** #real")
        XCTAssertNotEqual(attribute(.foregroundColor, tag, at: "#tag") as? UIColor, NoteMarkdown.tagColor)
        XCTAssertEqual(attribute(.foregroundColor, tag, at: "#real") as? UIColor, NoteMarkdown.tagColor)
        XCTAssertEqual(traits(tag, at: "x")?.bold, false)
        assertRoundTrip(tag)
        // Code in a heading, a list and a quote.
        assertRoundTrip("# The `run()` call\n- ~~done~~ item\n> ==note== this")
        XCTAssertEqual(shown("# The `run()` call"), "The run() call")
    }

    func testMarksNestLosslessly() {
        for line in ["**~~x~~**", "~~**x**~~", "==*a*== and *==a==*", "**`code`** and `code` **b**", "~~a ==b== c~~",
                     "_~~x~~_ and ~~_x_~~", "**a ~~b~~ c** ==d `e` f==", "***~~x~~***", "~~**a** b~~", "``a ` b`` and `c`"] {
            assertRoundTrip(line)
            XCTAssertFalse(shown(line).contains("~~") || shown(line).contains("=="), "\(line) has its marks hidden: \(shown(line))")
        }
        XCTAssertEqual(traits("**~~x~~**", at: "x")?.bold, true)
        XCTAssertEqual(attribute(.noteStrike, "**~~x~~**", at: "x") as? Bool, true)
        XCTAssertEqual(traits("**`code`**", at: "code")?.bold, true)
        XCTAssertEqual(shown("``a ` b``"), "a ` b")
    }

    func testWhatIsNoStrikeHighlightOrCode() {
        for line in ["~one~ tilde", "a == b and c==d", "a ~~ b", "H~2~O", "snake_case and ~~~x~~~", "`open code", "== x==",
                     "url https://x.com/~~a~~ and www.x.de/==b==", "\\~~not\\~~", "````"] {
            XCTAssertEqual(roundTrip(line), line)
        }
        XCTAssertEqual(shown("a == b and c==d"), "a == b and c==d")
        XCTAssertEqual(shown("~one~ tilde"), "~one~ tilde")
        XCTAssertEqual(shown("== x=="), "== x==")
        XCTAssertEqual(shown("`open code"), "`open code")
        XCTAssertEqual(shown("url https://x.com/~~a~~"), "url https://x.com/~~a~~")
    }

    func testWritingMarksFromRuns() {
        typealias Run = NoteInline.StyledRun
        // Code is innermost: bold on part of a code span closes and opens it again.
        XCTAssertEqual(NoteInline.markdown([Run(text: "a", bold: true, code: "`"), Run(text: "b", code: "`")]), "**`a`**`b`")
        XCTAssertEqual(NoteInline.markdown([Run(text: "a", code: "`"), Run(text: "b", bold: true, code: "`")]), "`a`**`b`**")
        // A code span holding a backtick gets more of them.
        XCTAssertEqual(NoteInline.markdown([Run(text: "a`b", code: "`")]), "``a`b``")
        XCTAssertEqual(NoteInline.markdown([Run(text: "x ", strike: true), Run(text: "y", strike: true, highlight: true)]), "~~x ==y==~~")
        // The order read decides where two begin together.
        XCTAssertEqual(NoteInline.markdown([Run(text: "x", bold: true, strike: true, order: [.strike, .strong])]), "~~**x**~~")
        XCTAssertEqual(NoteInline.markdown([Run(text: "x", bold: true, strike: true)]), "**~~x~~**")
        // Cut off at the cursor: open marks stay open.
        XCTAssertEqual(NoteInline.markdown([Run(text: "a "), Run(text: "co", code: "`")], closes: false), "a `co")
        XCTAssertEqual(NoteInline.markdown([Run(text: "a "), Run(text: "hi", highlight: true)], closes: false), "a ==hi")
    }

    func testPreviewLinesHaveNoMarks() {
        XCTAssertEqual(NoteText.plainLines("# **Big** ~~old~~ ==new== `code` _it_ __b__\n2 * 3 * 4 and snake_case"),
                       ["Big old new code it b", "2 * 3 * 4 and snake_case"])
        XCTAssertEqual(NoteInline.plain("a == b"), "a == b")
    }

    // MARK: - Links

    func testLinksShowTheirTextAndComeBackAsWritten() {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        EntryLinks.lookup = { $0 == id ? EntryLinks.Target(title: "Plan", symbol: "doc") : nil }
        defer { EntryLinks.lookup = { _ in nil } }
        for (line, text, probe, url) in [
            ("See [the site](https://example.com) now", "See the site now", "site", "https://example.com"),
            ("[t](https://x.y \"A title\")", "t", "t", "https://x.y"),
            ("[t](https://x.y 'single')", "t", "t", "https://x.y"),
            ("[t](<https://x.y/a b>)", "t", "t", "https://x.y/a b"),
            ("[wiki](https://en.wikipedia.org/wiki/Foo_(bar))", "wiki", "wiki", "https://en.wikipedia.org/wiki/Foo_(bar)"),
            ("[t](https://x.y/a\\)b)", "t", "t", "https://x.y/a)b"),
            ("[a \\[b\\] c](https://x.y)", "a [b] c", "c", "https://x.y"),
            ("[a [b] c](https://x.y)", "a [b] c", "c", "https://x.y"),
            ("[ spaced ](https://x.y)", " spaced ", "spaced", "https://x.y"),
            ("[mail](mailto:a@b.de) and [call](tel:+4930123)", "mail and call", "call", "tel:+4930123"),
        ] {
            XCTAssertEqual(shown(line), text, line)
            XCTAssertEqual(attribute(.noteLinkURL, line, at: probe) as? String, url, line)
            assertRoundTrip(line)
        }
        // Underlined in the link color; the text after it is not.
        let line = "See [the site](https://example.com) now"
        XCTAssertEqual(attribute(.underlineStyle, line, at: "the site") as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(attribute(.foregroundColor, line, at: "the site") as? UIColor, NoteMarkdown.linkColor)
        XCTAssertNil(attribute(.underlineStyle, line, at: "now"))
        XCTAssertNil(attribute(.noteLinkURL, line, at: "now"))
        // A link to an entry is before a link: still one attachment.
        let entry = "[Plan](porridge://entry/\(id.uuidString)) and [web](https://x.y)"
        assertRoundTrip(entry)
        XCTAssertEqual(shown(entry), "\u{FFFC} and web")
    }

    func testFormattingInsideAndAroundLinks() {
        for line in ["[**bold** and *it*](https://x.y)", "**[a](https://x.y)**", "*[a](https://x.y)* b", "[`code`](https://x.y)",
                     "~~[a](https://x.y)~~", "[a ~~b~~ ==c==](https://x.y)", "**see [a](https://x.y) now**", "[**a**](https://x.y)",
                     "[a](https://x.y)[b](https://x.y)", "[a](https://x.y) [b](https://z.y)", "_[a](u)_ and __[b](v)__",
                     "# A [heading](https://x.y) link", "- [ ] [task](https://x.y) item", "> [quoted](https://x.y)"] {
            assertRoundTrip(line)
            XCTAssertFalse(shown(line).contains("](") || shown(line).contains("**"), "\(line) shows \(shown(line))")
        }
        XCTAssertEqual(traits("**[a](https://x.y)**", at: "a")?.bold, true)
        XCTAssertEqual(traits("[**bold** b](https://x.y)", at: "bold")?.bold, true)
        XCTAssertEqual(traits("[**bold** b](https://x.y)", at: " b")?.bold, false)
        XCTAssertEqual(attribute(.noteLinkURL, "[`code`](https://x.y)", at: "code") as? String, "https://x.y")
        // Two links side by side stay two.
        XCTAssertEqual(shown("[a](https://x.y)[b](https://x.y)"), "ab")
    }

    func testAutolinksAndBareAddressesAreColoredAsTyped() {
        let line = "Mail <a@b.de> or <https://x.y/a_b> or see https://example.com/a_b_c. and www.x.de, mailto:c@d.de!"
        XCTAssertEqual(shown(line), line, "their text stays as typed")
        assertRoundTrip(line)
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "<a@b.de>") as? String, "mailto:a@b.de")
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "<https") as? String, "https://x.y/a_b")
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "https://example") as? String, "https://example.com/a_b_c")
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "www.x.de") as? String, "www.x.de")
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "mailto:c") as? String, "mailto:c@d.de")
        XCTAssertNil(attribute(.noteLinkURL, line, at: ". and"), "the full stop after an address is no part of it")
        XCTAssertNil(attribute(.noteLinkURL, line, at: ", mailto"))
        XCTAssertNil(attribute(.noteLinkURL, line, at: "!"))
        XCTAssertEqual(attribute(.underlineStyle, line, at: "www.x.de") as? Int, NSUnderlineStyle.single.rawValue)
        // Not in code, not as part of another word.
        XCTAssertNil(attribute(.noteLinkURL, "`https://x.y` and ```\nhttps://x.y\n```", at: "https"))
        XCTAssertNil(attribute(.noteLinkURL, "awww.x.de", at: "www"))
    }

    func testImagesReferencesAndEmptyLinksStayAsTyped() {
        for line in ["![alt](pic.png)", "see [text][ref] here", "[ref]: https://x.y", "[](https://x.y)", "[open](no close", "[a] (https://x.y)"] {
            XCTAssertEqual(shown(line), line, line)
            assertRoundTrip(line)
        }
    }

    func testWritingLinksFromRuns() {
        typealias Run = NoteInline.StyledRun
        let a = NoteInline.LinkMark(id: "a", tail: "(https://x.y \"T\")"), b = NoteInline.LinkMark(id: "b", tail: "(u)")
        XCTAssertEqual(NoteInline.markdown([Run(text: "go ", link: a), Run(text: "now", bold: true, link: a), Run(text: " x")]),
                       "[go **now**](https://x.y \"T\") x")
        XCTAssertEqual(NoteInline.markdown([Run(text: "a", link: a), Run(text: "b", link: b)]), "[a](https://x.y \"T\")[b](u)")
        XCTAssertEqual(NoteInline.markdown([Run(text: "x", bold: true, link: b)]), "[**x**](u)")
        XCTAssertEqual(NoteInline.markdown([Run(text: "x", bold: true, order: [.strong, .link], link: b)]), "**[x](u)**")
        XCTAssertEqual(NoteInline.markdown([Run(text: "a", code: "`", link: b)]), "[`a`](u)")
        // Cut off at the cursor: the link stays open.
        XCTAssertEqual(NoteInline.markdown([Run(text: "a "), Run(text: "go", link: b)], closes: false), "a [go")
        // Addresses as written.
        XCTAssertEqual(NoteInline.linkDestination("https://x.y/a_(b)"), "https://x.y/a_(b)")
        XCTAssertEqual(NoteInline.linkDestination("https://x.y/a b"), "<https://x.y/a b>")
        XCTAssertEqual(NoteInline.linkDestination("https://x.y/a)"), "<https://x.y/a)>")
        XCTAssertEqual(NoteInline.unescapeDestination("https://x.y/a\\)b\\q"), "https://x.y/a)b\\q")
        XCTAssertEqual(NoteInline.linkMarkdown(text: "a [b]", url: "https://x.y"), "[a \\[b\\]](https://x.y)")
    }

    func testPreviewLinesShowTheTextOfLinks() {
        XCTAssertEqual(NoteText.plainLines("Read [the **docs**](https://x.y) first\nand <https://a.b> www.c.de"),
                       ["Read the docs first", "and <https://a.b> www.c.de"])
        XCTAssertEqual(NoteInline.plain("![pic](a.png) [x][ref]"), "![pic](a.png) [x][ref]")
    }

    func testOnlySomeSchemesOpen() {
        XCTAssertEqual(NoteLinks.openableURL("https://x.y/a")?.absoluteString, "https://x.y/a")
        XCTAssertEqual(NoteLinks.openableURL("HTTP://x.y")?.scheme?.lowercased(), "http")
        XCTAssertEqual(NoteLinks.openableURL("www.x.de/a")?.absoluteString, "https://www.x.de/a")
        XCTAssertEqual(NoteLinks.openableURL("mailto:a@b.de")?.absoluteString, "mailto:a@b.de")
        XCTAssertEqual(NoteLinks.openableURL("a@b.de")?.absoluteString, "mailto:a@b.de")
        XCTAssertEqual(NoteLinks.openableURL("tel:+4930123")?.absoluteString, "tel:+4930123")
        XCTAssertEqual(NoteLinks.openableURL("porridge://entry/x")?.scheme, "porridge")
        XCTAssertNotNil(NoteLinks.openableURL("https://x.y/a b"), "a space is encoded")
        for blocked in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,x", "ftp://x.y", "shortcuts://run", "x.y", "", "/relative", "#anchor"] {
            XCTAssertNil(NoteLinks.openableURL(blocked), blocked)
        }
        XCTAssertEqual(NoteLinks.normalized(" example.com/a "), "https://example.com/a")
        XCTAssertEqual(NoteLinks.normalized("localhost:8080"), "https://localhost:8080")
        XCTAssertEqual(NoteLinks.normalized("a@b.de"), "mailto:a@b.de")
        XCTAssertEqual(NoteLinks.normalized("http://x.y"), "http://x.y")
        XCTAssertEqual(NoteLinks.normalized("tel:123"), "tel:123")
        XCTAssertEqual(NoteLinks.normalized("  "), "")
        XCTAssertEqual(NoteLinks.pastedAddress(" https://x.y/a?b=1\n"), "https://x.y/a?b=1")
        XCTAssertEqual(NoteLinks.pastedAddress("www.x.de"), "https://www.x.de")
        XCTAssertNil(NoteLinks.pastedAddress("see https://x.y"))
        XCTAssertNil(NoteLinks.pastedAddress("https://"))
        XCTAssertNil(NoteLinks.pastedAddress("javascript:x"))
    }

    // MARK: - Tokenizer

    func testTokenizerKinds() {
        func kinds(_ text: String) -> [NoteInline.Kind] { NoteInline.spans(in: text).map(\.kind) }
        XCTAssertEqual(kinds("~~gone~~"), [.strikethrough])
        XCTAssertEqual(kinds("~gone~ ~~~x~~~"), [])
        XCTAssertEqual(kinds("==mark=="), [.highlight])
        XCTAssertEqual(kinds("a == b"), [])
        XCTAssertEqual(kinds("``a ` b``"), [.code])
        XCTAssertEqual(kinds("`open"), [])
        XCTAssertEqual(kinds("[a *b*](https://x.y)"), [.link, .emphasis])
        XCTAssertEqual(kinds("![alt](pic.png)"), [.image])
        XCTAssertEqual(kinds("<https://x.y/z>"), [.autolink])
        XCTAssertEqual(kinds("<a@b.de>"), [.autolink])
        XCTAssertEqual(kinds("<not a link>"), [.html], "CommonMark: a tag `not` with two attributes, raw HTML")
        XCTAssertEqual(kinds("see https://x.y/(a)."), [.bareURL])
        XCTAssertEqual(kinds("www.x.de"), [.bareURL])
        XCTAssertEqual(kinds("awww.x.de"), [])
        XCTAssertEqual(kinds("note[^1]"), [.footnote])
        XCTAssertEqual(kinds("\\*"), [.escape])
        XCTAssertEqual(kinds("\\a"), [])
        XCTAssertEqual(kinds("**a**"), [.strong])
        XCTAssertEqual(kinds("***a***"), [.emphasis, .strong])
        XCTAssertEqual(kinds("*a **b** c*"), [.emphasis, .strong])
        XCTAssertEqual(kinds("snake_case_x"), [])
        XCTAssertEqual(kinds("*foo**bar**baz*"), [.emphasis, .strong])
        XCTAssertEqual(kinds("**foo*"), [.emphasis])
        let id = UUID()
        let entry = "[T *x*](porridge://entry/\(id.uuidString))"
        XCTAssertEqual(kinds(entry), [.entryLink], "an entry link is before a link, and has no marks inside")
        XCTAssertEqual(NoteInline.spans(in: entry).first?.entryID, id)
        // `**` inside code is no mark.
        XCTAssertEqual(kinds("**a `**` b**"), [.strong, .code])
    }

    func testTokenizerRanges() {
        let spans = NoteInline.spans(in: "x **ab** [l](u) `c` \\*")
        let strong = spans.first { $0.kind == .strong }!
        XCTAssertEqual(strong.content, NSRange(location: 4, length: 2))
        XCTAssertEqual(strong.markers, [NSRange(location: 2, length: 2), NSRange(location: 6, length: 2)])
        XCTAssertEqual(strong.delimiter, "**")
        let link = spans.first { $0.kind == .link }!
        XCTAssertEqual(link.content, NSRange(location: 10, length: 1))
        XCTAssertEqual(link.destination, "u")
        XCTAssertEqual(link.range, NSRange(location: 9, length: 6))
        let code = spans.first { $0.kind == .code }!
        XCTAssertEqual(code.content, NSRange(location: 17, length: 1))
        let escape = spans.first { $0.kind == .escape }!
        XCTAssertEqual(escape.markers, [NSRange(location: 20, length: 1)])
        // Emoji count as two units and are punctuation (symbols) next to a mark.
        let emoji = NoteInline.spans(in: "🎉**a**🎉")
        XCTAssertEqual(emoji.first?.content, NSRange(location: 4, length: 1))
        let underscore = NoteInline.spans(in: "_x_")
        XCTAssertEqual(underscore.first?.delimiter, "_")
    }

    // MARK: - Copying uses the same rule

    func testCopiedHTMLReadsMarksLikeTheEditor() {
        XCTAssertEqual(RichCopy.inlineHTML("__a__ _b_ 2 * 3 * 4"), "<strong>a</strong> <em>b</em> 2 * 3 * 4")
        XCTAssertEqual(RichCopy.inlineHTML("`**x**` ~~y~~ ==z=="), "<code>**x**</code> <s>y</s> <mark>z</mark>")
        XCTAssertEqual(RichCopy.inlineHTML("\\*no\\* [a *b*](https://x.y)"), "*no* <a href=\"https://x.y\">a <em>b</em></a>")
        XCTAssertEqual(RichCopy.inlineHTML("[t](<https://x.y/a b> \"T\") <https://z.y>"), "<a href=\"https://x.y/a b\">t</a> <a href=\"https://z.y\">https://z.y</a>")
        XCTAssertEqual(RichCopy.inlineHTML("snake_case <b>"), "snake_case &lt;b&gt;")
    }

    // MARK: - Opening never writes; the cursor in the Markdown

    private func makeEditor(_ markdown: String) -> (NotePlatformTextView, NoteTextCoordinator, NoteEditorController, () -> Int, UIWindow) {
        var stored = markdown
        var writes = 0
        let controller = NoteEditorController()
        let coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { stored }, set: { stored = $0; writes += 1 }), controller: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 800))
        let textView = NotePlatformTextView(usingTextLayoutManager: true)
        textView.frame = window.bounds
        textView.coordinator = coordinator
        textView.delegate = coordinator
        window.addSubview(textView)
        coordinator.textView = textView
        coordinator.load(markdown)
        controller.bind(coordinator)
        return (textView, coordinator, controller, { writes }, window)
    }

    func testOpeningNeverWritesBack() {
        let normalized = "* a\n1) b\n>> c\n- [X] d\n**a **b** c** __x__ _y_"
        XCTAssertNotEqual(roundTrip(normalized), normalized, "the fixture has normalizations")
        let (_, coordinator, _, writes, window) = makeEditor(normalized)
        coordinator.flush()
        XCTAssertEqual(writes(), 0, "showing a note writes nothing")
        _ = window
    }

    func testTheCursorCountsTheHiddenMarks() {
        let markdown = "Hi __bold__ and _it_ 🎉 **x**"
        let (textView, coordinator, controller, _, window) = makeEditor(markdown)
        controller.isEditing = true
        let shownText = textView.text! as NSString
        func offset(after visible: String) -> Int {
            let range = shownText.range(of: visible)
            textView.selectedRange = NSRange(location: range.location + range.length, length: 0)
            return coordinator.cursorOffset()
        }
        XCTAssertEqual(String(markdown.prefix(offset(after: "bo"))), "Hi __bo")
        XCTAssertEqual(String(markdown.prefix(offset(after: "bold"))), "Hi __bold")
        XCTAssertEqual(String(markdown.prefix(offset(after: "and i"))), "Hi __bold__ and _i")
        XCTAssertEqual(String(markdown.prefix(offset(after: "🎉 "))), "Hi __bold__ and _it_ 🎉 ")
        let cut = NoteMarkdown.attributed(from: markdown)
        let before = cut.attributedSubstring(from: NSRange(location: 0, length: (cut.string as NSString).range(of: "bo").location + 2))
        XCTAssertEqual(NoteMarkdown.markdown(from: before, openEnded: true), "Hi __bo")
        XCTAssertEqual(NoteMarkdown.markdown(from: before), "Hi __bo__")
        _ = window
    }

    // MARK: - Speed

    static func longText() -> String {
        let all = [aiSummary, reminders, template, obsidian, codeAndTables, nestedLists, wordsAndSums, marksAndNesting].joined(separator: "\n\n")
        var text = ""
        while text.utf16.count < 50_000 { text += all + "\n\n" }
        return text
    }

    func testLongTextRoundTrip() {
        let text = Self.longText()
        XCTAssertGreaterThan(text.utf16.count, 50_000)
        let started = Date()
        let attributed = NoteMarkdown.attributed(from: text)
        let loaded = Date()
        let back = NoteMarkdown.markdown(from: attributed)
        let written = Date()
        print("EditorRoundTrip: \(text.utf16.count) characters, load \(Int(loaded.timeIntervalSince(started) * 1000)) ms, write \(Int(written.timeIntervalSince(loaded) * 1000)) ms")
        XCTAssertEqual(back, text)
    }

    func testMeasureLoading() {
        let text = Self.longText()
        measure { _ = NoteMarkdown.attributed(from: text) }
    }

    func testMeasureWritingBack() {
        let attributed = NoteMarkdown.attributed(from: Self.longText())
        measure { _ = NoteMarkdown.markdown(from: attributed) }
    }

    func testMeasureTokenizer() {
        let lines = Self.longText().components(separatedBy: "\n")
        measure { for line in lines { _ = NoteInline.spans(in: line) } }
    }
}
