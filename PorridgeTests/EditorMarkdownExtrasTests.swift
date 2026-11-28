import UIKit
import XCTest
@testable import Porridge

/// Syntax colors in code blocks (`CodeHighlight`), footnotes, math, escapes hidden and written back, links with
/// square brackets and titles, and list indentation as written. Colors and looks only: the Markdown comes back as it
/// was read.
@MainActor
final class EditorMarkdownExtrasTests: XCTestCase {
    private func roundTrip(_ markdown: String) -> String {
        NoteMarkdown.markdown(from: NoteMarkdown.attributed(from: markdown))
    }

    private func assertRoundTrip(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(roundTrip(markdown), markdown, file: file, line: line)
    }

    private func shown(_ markdown: String) -> String { NoteMarkdown.attributed(from: markdown).string }

    private func attribute(_ key: NSAttributedString.Key, _ markdown: String, at text: String, occurrence: Int = 0) -> Any? {
        let attributed = NoteMarkdown.attributed(from: markdown)
        let ns = attributed.string as NSString
        var range = NSRange(location: 0, length: ns.length)
        var found = NSRange(location: NSNotFound, length: 0)
        for _ in 0...occurrence {
            found = ns.range(of: text, range: range)
            guard found.location != NSNotFound else { return nil }
            range = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
        }
        return attributed.attribute(key, at: found.location, effectiveRange: nil)
    }

    /// The colored pieces of `code` as (text, token).
    private func tokens(_ code: String, _ language: CodeHighlight.Language) -> [String: CodeHighlight.Token] {
        var result: [String: CodeHighlight.Token] = [:]
        for span in CodeHighlight.spans(in: code, language: language) {
            result[(code as NSString).substring(with: span.range)] = span.token
        }
        return result
    }

    private func color(_ token: CodeHighlight.Token) -> UIColor { CodeHighlight.color(token) }

    private func same(_ a: Any?, _ b: UIColor) -> Bool {
        guard let a = a as? UIColor else { return false }
        let traits = UITraitCollection(userInterfaceStyle: .light)
        return a.resolvedColor(with: traits) == b.resolvedColor(with: traits)
    }

    // MARK: - Syntax colors

    func testLanguagesByTheirFence() {
        for (info, language) in [("swift", CodeHighlight.Language.swift), ("js", .javascript), ("TypeScript", .javascript), ("tsx", .javascript),
                                 ("py", .python), ("json", .json), ("sh", .shell), ("bash", .shell), ("zsh", .shell), ("html", .html),
                                 ("xml", .html), ("css", .css), ("sql", .sql), ("yml", .yaml), ("yaml", .yaml), ("{.python}", .python),
                                 ("swift title=\"a\"", .swift)] {
            XCTAssertEqual(CodeHighlight.language(of: info), language, info)
        }
        XCTAssertNil(CodeHighlight.language(of: ""))
        XCTAssertNil(CodeHighlight.language(of: "brainfuck"))
    }

    func testSwift() {
        let t = tokens("@MainActor let s = \"a \\\"q\\\" // b\" // note\n/* block \"x\" */ var n = 0x1F + 42.5e3\nx.default\nfunc f2() {}", .swift)
        XCTAssertEqual(t["@MainActor"], .keyword)
        XCTAssertEqual(t["let"], .keyword)
        XCTAssertEqual(t["\"a \\\"q\\\" // b\""], .string, "an escaped quote and // inside a string")
        XCTAssertEqual(t["// note"], .comment)
        XCTAssertEqual(t["/* block \"x\" */"], .comment, "a string inside a comment is comment")
        XCTAssertEqual(t["0x1F"], .number)
        XCTAssertEqual(t["42.5e3"], .number)
        XCTAssertNil(t["default"], "a member named like a keyword is none")
        XCTAssertNil(t["2"], "a digit inside a name is no number")
        XCTAssertEqual(t["func"], .keyword)
        let multi = tokens("let s = \"\"\"\nline \"one\"\n\"\"\"", .swift)
        XCTAssertEqual(multi["\"\"\"\nline \"one\"\n\"\"\""], .string)
    }

    func testJavaScriptAndTypeScript() {
        let t = tokens("const a = `x ${b}\ny`; // c\nlet r = 'it\\'s' /* d */\ninterface X { y: number }\nobj.new = .5", .javascript)
        XCTAssertEqual(t["const"], .keyword)
        XCTAssertEqual(t["`x ${b}\ny`"], .string, "a template string runs over lines")
        XCTAssertEqual(t["// c"], .comment)
        XCTAssertEqual(t["'it\\'s'"], .string)
        XCTAssertEqual(t["/* d */"], .comment)
        XCTAssertEqual(t["interface"], .keyword)
        XCTAssertNil(t["new"])
        XCTAssertEqual(t[".5"], .number)
    }

    func testPython() {
        let t = tokens("def f(x):\n    \"\"\"Doc \"string\"\n    \"\"\"\n    return f'{x}' # done\n@cache\nNone", .python)
        XCTAssertEqual(t["def"], .keyword)
        XCTAssertEqual(t["\"\"\"Doc \"string\"\n    \"\"\""], .string)
        XCTAssertEqual(t["'{x}'"], .string)
        XCTAssertEqual(t["# done"], .comment)
        XCTAssertEqual(t["@cache"], .keyword)
        XCTAssertEqual(t["None"], .keyword)
    }

    func testJSONKeysAndValues() {
        let t = tokens("{\n  \"na\\\"me\": \"Anna\",\n  \"n\" : -12.5,\n  \"ok\": true, \"x\": null\n}", .json)
        XCTAssertEqual(t["\"na\\\"me\""], .key)
        XCTAssertEqual(t["\"Anna\""], .string)
        XCTAssertEqual(t["\"n\""], .key, "a key with spaces before its colon")
        XCTAssertEqual(t["12.5"], .number)
        XCTAssertEqual(t["true"], .keyword)
        XCTAssertEqual(t["null"], .keyword)
    }

    func testShell() {
        let t = tokens("# setup\nexport PATH=\"$HOME/bin\" # tail\necho ${NAME} $1 'no $x' a#b\nif [ -f x ]; then exit 1; fi", .shell)
        XCTAssertEqual(t["# setup"], .comment)
        XCTAssertEqual(t["# tail"], .comment)
        XCTAssertEqual(t["export"], .keyword)
        XCTAssertEqual(t["\"$HOME/bin\""], .string)
        XCTAssertEqual(t["${NAME}"], .key)
        XCTAssertEqual(t["$1"], .key)
        XCTAssertEqual(t["'no $x'"], .string)
        XCTAssertNil(t["#b"], "a # inside a word is no comment")
        XCTAssertEqual(t["fi"], .keyword)
    }

    func testHTMLAndCSS() {
        let html = tokens("<!-- c --><a href=\"x.html\" data-id='1'>T &amp; U</a>", .html)
        XCTAssertEqual(html["<!-- c -->"], .comment)
        XCTAssertEqual(html["a"], .keyword)
        XCTAssertEqual(html["href"], .key)
        XCTAssertEqual(html["\"x.html\""], .string)
        XCTAssertEqual(html["data-id"], .key)
        XCTAssertEqual(html["&amp;"], .number)
        let css = tokens(".box > a:hover { color: #fff; margin: -10px 2em !important; } /* c */ @media (x) {}", .css)
        XCTAssertEqual(css["color"], .key)
        XCTAssertEqual(css["#fff"], .number)
        XCTAssertEqual(css["10px"], .number)
        XCTAssertEqual(css["!important"], .keyword)
        XCTAssertEqual(css["/* c */"], .comment)
        XCTAssertEqual(css["@media"], .keyword)
        XCTAssertNil(css["hover"], "a pseudo-class is no property")
    }

    func testSQLAndYAML() {
        let sql = tokens("SELECT name FROM t WHERE a = 'x' AND n > 3 -- why\n/* b */", .sql)
        XCTAssertEqual(sql["SELECT"], .keyword)
        XCTAssertEqual(sql["WHERE"], .keyword)
        XCTAssertEqual(sql["'x'"], .string)
        XCTAssertEqual(sql["3"], .number)
        XCTAssertEqual(sql["-- why"], .comment)
        XCTAssertNil(sql["name"])
        let yaml = tokens("name: Porridge # app\nitems:\n  - id: 42\n    ok: true\n    url: \"https://x.y\"\n    note: a: b", .yaml)
        XCTAssertEqual(yaml["name"], .key)
        XCTAssertEqual(yaml["# app"], .comment)
        XCTAssertEqual(yaml["items"], .key)
        XCTAssertEqual(yaml["id"], .key)
        XCTAssertEqual(yaml["42"], .number)
        XCTAssertEqual(yaml["true"], .keyword)
        XCTAssertEqual(yaml["\"https://x.y\""], .string)
        XCTAssertNil(yaml["Porridge"])
    }

    func testCodeBlocksAreColoredAndComeBackUnchanged() {
        let markdown = "Text `let` here\n```swift\nlet x = \"s\" // c\n```\n```\nlet y = 1\n```\n```json\n{\"k\": 1}\n```"
        assertRoundTrip(markdown)
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "let x"), color(.keyword)))
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "\"s\""), color(.string)))
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "// c"), color(.comment)))
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "let y"), NoteMarkdown.textColor(kind: .code)), "no language: as before")
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "\"k\""), color(.key)))
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "```swift"), NoteMarkdown.secondaryColor), "the fence stays dimmed")
        XCTAssertFalse(same(attribute(.foregroundColor, markdown, at: "let", occurrence: 0), color(.keyword)), "inline code is no block")
        // Copy as HTML has the language, no colors.
        let html = RichCopy.html(fromMarkdown: markdown)
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift\">let x = &quot;s&quot; // c</code></pre>") || html.contains("<pre><code class=\"language-swift\">let x = \"s\" // c</code></pre>"), html)
        XCTAssertTrue(html.contains("<pre><code>let y = 1</code></pre>"))
        XCTAssertFalse(html.contains("color"))
    }

    func testBigBlocksStayUncolored() {
        let body = String(repeating: "let a = 1\n", count: CodeHighlight.maxLength / 10 + 10)
        let markdown = "```swift\n" + body + "```"
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "let"), NoteMarkdown.textColor(kind: .code)))
        assertRoundTrip(markdown)
    }

    func testSpeedOfFiveThousandLines() {
        var lines: [String] = []
        for i in 0..<5_000 {
            switch i % 5 {
            case 0: lines.append("func f\(i)(x: Int) -> String { // comment \(i)")
            case 1: lines.append("    let s = \"value \\(x) \\\"q\\\"\" + String(\(i).5e2)")
            case 2: lines.append("    /* block */ guard x > 0x1F else { return \"none\" }")
            case 3: lines.append("    return s.isEmpty ? \"\" : s")
            default: lines.append("}")
            }
        }
        let code = lines.joined(separator: "\n")
        var spans: [CodeHighlight.Span] = []
        let started = Date()
        spans = CodeHighlight.spans(in: code, language: .swift)
        let tokenized = Date().timeIntervalSince(started)
        // Colored in the editor's text (as if it were small enough).
        let text = NSMutableAttributedString(string: code)
        let applying = Date()
        CodeHighlight.apply(spans, to: text, offset: 0)
        let applied = Date().timeIntervalSince(applying)
        // The whole note with the block (over the limit: not colored) loads as fast as before.
        let markdown = "```swift\n" + code + "\n```"
        let loading = Date()
        _ = NoteMarkdown.attributed(from: markdown)
        let loaded = Date().timeIntervalSince(loading)
        // A block just under the limit, as typing in it colors it again.
        let small = String(code.prefix(CodeHighlight.maxLength - 100))
        let again = Date()
        _ = CodeHighlight.spans(in: small, language: .swift)
        let smallTime = Date().timeIntervalSince(again)
        print("CodeHighlight: 5000 lines, \(code.utf16.count) characters, \(spans.count) spans: tokenize \(Int(tokenized * 1000)) ms, apply \(Int(applied * 1000)) ms; load of the note \(Int(loaded * 1000)) ms; a block of \(small.utf16.count) characters \(Int(smallTime * 1000)) ms")
        XCTAssertGreaterThan(spans.count, 10_000)
        XCTAssertLessThan(tokenized, 2, "even in a debug build")
    }

    func testTypingInABlockColorsIt() throws {
        let editor = try Editor("```swift\nlet a = 1\n```\n\n```js\nconst b = 2\n```")
        editor.place(after: "let a = 1")
        editor.type("\nreturn \"x\"")
        XCTAssertTrue(same(editor.attribute(.foregroundColor, at: "return"), color(.keyword)))
        XCTAssertTrue(same(editor.attribute(.foregroundColor, at: "\"x\""), color(.string)))
        XCTAssertTrue(same(editor.attribute(.foregroundColor, at: "const"), color(.keyword)), "the other block keeps its colors")
        XCTAssertEqual(editor.markdown, "```swift\nlet a = 1\nreturn \"x\"\n```\n\n```js\nconst b = 2\n```")
    }

    // MARK: - Footnotes

    func testFootnotes() {
        let markdown = "Tea[^1] and milk[^note].\n\n[^1]: Black tea, **strong**.\n[^note]: Oat."
        assertRoundTrip(markdown)
        XCTAssertEqual(shown(markdown), markdown.replacingOccurrences(of: "**", with: ""), "the references stay as typed")
        XCTAssertEqual(attribute(.noteFootnote, markdown, at: "[^1]") as? String, "ref:1")
        XCTAssertGreaterThan(attribute(.baselineOffset, markdown, at: "[^1]") as? CGFloat ?? 0, 0, "raised")
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "[^note]"), NoteMarkdown.tagColor))
        let body = NoteMarkdown.baseFont(kind: .paragraph).pointSize
        XCTAssertLessThan((attribute(.font, markdown, at: "[^1]") as? UIFont)?.pointSize ?? body, body)
        XCTAssertNil(attribute(.baselineOffset, markdown, at: " and"))
        // The definition: its own smaller line, its mark in the accent color, the rest dimmed.
        XCTAssertEqual(attribute(.noteFootnote, markdown, at: "[^1]:") as? String, "def:1")
        XCTAssertEqual(attribute(.noteFootnote, markdown, at: "[^1]", occurrence: 1) as? String, "def:1")
        XCTAssertNil(attribute(.baselineOffset, markdown, at: "[^1]", occurrence: 1), "a definition's mark is not raised")
        XCTAssertEqual(attribute(.noteFootnoteLine, markdown, at: "Black") as? Bool, true)
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "Black"), NoteMarkdown.secondaryColor))
        XCTAssertLessThan((attribute(.font, markdown, at: "Black") as? UIFont)?.pointSize ?? body, body)
        XCTAssertTrue(NoteMarkdown.isBold(attribute(.font, markdown, at: "strong") as! UIFont), "bold stays bold in a definition")
        // Not in code.
        XCTAssertNil(attribute(.noteFootnote, "`a[^1]`", at: "[^1]"))
        // Previews leave the references out, a definition keeps its mark.
        XCTAssertEqual(NoteInline.plain("Tea[^1] and milk[^note]."), "Tea and milk.")
        XCTAssertEqual(NoteInline.plain("[^1]: Black tea"), "[^1]: Black tea")
        XCTAssertEqual(NoteText.plainLines("Tea[^1] *hot*"), ["Tea hot"])
    }

    func testAFootnoteLeadsToItsDefinitionAndBack() throws {
        let editor = try Editor("See[^a] here.\n\nMore text.\n\n[^a]: The note.")
        let reference = editor.range(of: "[^a]")
        let value = try XCTUnwrap(editor.storage.attribute(.noteFootnote, at: reference.location, effectiveRange: nil) as? String)
        XCTAssertTrue(editor.coordinator.jumpToFootnote(from: value))
        let definition = (editor.shown as NSString).range(of: "[^a]:")
        XCTAssertEqual(editor.textView.selectedRange.location, NSMaxRange(definition))
        let back = try XCTUnwrap(editor.storage.attribute(.noteFootnote, at: definition.location, effectiveRange: nil) as? String)
        XCTAssertTrue(editor.coordinator.jumpToFootnote(from: back))
        XCTAssertEqual(editor.textView.selectedRange.location, NSMaxRange(reference))
        XCTAssertFalse(editor.coordinator.jumpToFootnote(from: "ref:missing"))
        editor.coordinator.flush()
        XCTAssertEqual(editor.writes, 0, "going to a footnote writes nothing")
    }

    // MARK: - Math

    func testInlineMath() {
        func kinds(_ text: String) -> [NoteInline.Kind] { NoteInline.spans(in: text).map(\.kind) }
        XCTAssertEqual(kinds("$x^2$"), [.math])
        XCTAssertEqual(kinds("$$ e = mc^2 $$"), [.math])
        XCTAssertEqual(kinds("$a*b*c$"), [.math], "nothing inside math is a mark")
        for prices in ["$5 and $10", "$5-$10", "from $5,$10 up", "costs $ 5 $", "US$5 or US$6", "$x $", "\\$x\\$", "a $$ b"] {
            XCTAssertEqual(kinds(prices).filter { $0 == .math }, [], prices)
        }
        XCTAssertEqual(NoteInline.spans(in: "paid $5. Then $x$ is").filter { $0.kind == .math }.map(\.content), [NSRange(location: 15, length: 1)])
        let line = "Area $\\pi r^2$ and $a*b*c$, price $5."
        assertRoundTrip(line)
        XCTAssertEqual(shown(line), line, "math stays as typed, dollar signs too")
        XCTAssertEqual(attribute(.noteMath, line, at: "\\pi") as? Bool, true)
        XCTAssertTrue((attribute(.font, line, at: "\\pi") as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        XCTAssertNotNil(attribute(.backgroundColor, line, at: "\\pi"))
        XCTAssertTrue(same(attribute(.foregroundColor, line, at: "$\\pi"), NoteMarkdown.secondaryColor), "the dollar sign is dimmed")
        XCTAssertEqual((attribute(.font, line, at: "a*b") as? UIFont).map(NoteMarkdown.isItalic), false)
        XCTAssertNil(attribute(.noteMath, line, at: "$5"))
        XCTAssertNil(attribute(.noteMath, line, at: "price"))
        XCTAssertNil(attribute(.noteMath, "`$x$`", at: "x"), "not in code")
        XCTAssertNil(attribute(.noteMath, "\\$x\\$", at: "x"), "escaped dollar signs are none")
    }

    func testMathBlocks() {
        let markdown = "Before\n$$\na*b*c = \\sum_i x_i\n- not a list\n$$\nAfter $5"
        assertRoundTrip(markdown)
        XCTAssertEqual(shown(markdown), markdown, "shown as typed")
        XCTAssertEqual(attribute(.noteBlock, markdown, at: "a*b*c") as? String, "code", "monospaced on the tint")
        XCTAssertEqual(attribute(.noteBlock, markdown, at: "- not") as? String, "code")
        XCTAssertTrue(same(attribute(.foregroundColor, markdown, at: "$$"), NoteMarkdown.secondaryColor))
        XCTAssertNil(attribute(.noteBlock, markdown, at: "After"))
        // An unclosed or interrupted `$$` is text.
        for open in ["$$\na*b*", "$$\nx\n\ny\n$$"] {
            assertRoundTrip(open)
            XCTAssertNil(attribute(.noteBlock, open, at: "$$"), open)
        }
        XCTAssertEqual(shown("$$\n*a*\n"), "$$\na\n")
    }

    // MARK: - Escapes

    func testEscapesAreHiddenAndWrittenBack() {
        for (line, text) in [("\\# not a heading", "# not a heading"), ("\\- not a list", "- not a list"), ("1\\. not a list", "1. not a list"),
                             ("\\> no quote", "> no quote"), ("\\*a\\* \\_b\\_ \\`c\\`", "*a* _b_ `c`"), ("back \\\\ slash", "back \\ slash"),
                             ("**a\\*b**", "a*b"), ("\\[x\\](y)", "[x](y)"), ("\\<https://x.y\\>", "<https://x.y>"), ("\\$5", "$5"),
                             ("\\a and a\\", "\\a and a\\")] {
            XCTAssertEqual(shown(line), text, line)
            assertRoundTrip(line)
        }
        XCTAssertEqual(attribute(.noteBlock, "\\# x", at: "#") as? String, nil, "a paragraph, no heading")
        XCTAssertEqual(attribute(.noteEscape, "\\# x", at: "#") as? Bool, true)
        XCTAssertNil(attribute(.noteLinkURL, "\\<https://x.y\\>", at: "https"), "an escaped autolink is no link")
        XCTAssertNil(attribute(.noteEscape, "`\\*`", at: "*"), "in code a backslash is text")
        XCTAssertEqual(shown("`\\*`"), "\\*")
        XCTAssertEqual(NoteInline.plain("\\*a\\* b"), "*a* b")
    }

    func testTypingNextToAnEscapedCharacter() throws {
        let editor = try Editor("\\*a")
        editor.place(after: "*a")
        editor.type("b*")
        XCTAssertEqual(editor.markdown, "\\*ab*", "what is typed is not escaped")
        // Return after a line shown as "---" that was written `\---` makes no divider.
        let divider = try Editor("\\---")
        divider.place(after: "---")
        divider.type("\n")
        XCTAssertEqual(divider.markdown, "\\---\n")
        // "- " shown from `\-` is no list shortcut.
        let list = try Editor("\\-")
        list.place(after: "-")
        list.type(" x")
        XCTAssertEqual(list.markdown, "\\- x")
    }

    // MARK: - Links with brackets

    func testSquareBracketsInTheTextOfALink() throws {
        let line = "[a \\] b \\[c](https://x.y) and [d [e] f](https://z.y)"
        XCTAssertEqual(shown(line), "a ] b [c and d [e] f")
        assertRoundTrip(line)
        XCTAssertEqual(attribute(.noteLinkURL, line, at: "] b") as? String, "https://x.y")
        // Typed into the link: the text stays the link's, a bracket alone is written escaped.
        let editor = try Editor("[a \\] b](https://x.y) end")
        editor.place(after: "a")
        editor.type("x")
        XCTAssertEqual(editor.markdown, "[ax \\] b](https://x.y) end")
        editor.type("[")
        XCTAssertEqual(editor.markdown, "[ax\\[ \\] b](https://x.y) end", "a bracket that does not pair is escaped")
        XCTAssertFalse(editor.shown.contains("\\"))
        editor.place(after: "] ")
        editor.type("]")
        XCTAssertEqual(editor.markdown, "[ax[ \\] ]b](https://x.y) end", "now the typed brackets pair: as typed")
        XCTAssertEqual(NoteMarkdown.attributed(from: editor.markdown).string, "ax[ ] ]b end", "read back the same")
        // A pair typed in stays as typed.
        let pair = try Editor("[ab](https://x.y)")
        pair.place(after: "a")
        pair.type(" [x] ")
        XCTAssertEqual(pair.markdown, "[a [x] b](https://x.y)")
        // A backslash at the end of a link's text does not take its `]`.
        let mark = NoteInline.LinkMark(id: "l", tail: "(u)")
        XCTAssertEqual(NoteInline.markdown([NoteInline.StyledRun(text: "a\\", link: mark)]), "[a\\\\](u)")
        XCTAssertEqual(NoteMarkdown.attributed(from: "[a\\\\](u)").string, "a\\")
    }

    func testEditLinkKeepsTheTitle() throws {
        XCTAssertEqual(NoteInline.tail("(https://a.b \"T\")", replacingDestinationWith: "https://c.d"), "(https://c.d \"T\")")
        XCTAssertEqual(NoteInline.tail("( <https://a.b/x y>  'T' )", replacingDestinationWith: "https://c.d/e f"), "( <https://c.d/e f>  'T' )")
        XCTAssertEqual(NoteInline.tail("(u)", replacingDestinationWith: "v"), "(v)")
        let editor = try Editor("Go [there](https://x.y 'Title') now")
        editor.place(after: "the")
        let request = try XCTUnwrap(editor.coordinator.linkRequest())
        XCTAssertTrue(editor.coordinator.applyLink(request, text: "there", url: "example.org"))
        XCTAssertEqual(editor.markdown, "Go [there](https://example.org 'Title') now")
        editor.place(after: "the")
        let both = try XCTUnwrap(editor.coordinator.linkRequest())
        XCTAssertTrue(editor.coordinator.applyLink(both, text: "here", url: "https://z.y"))
        XCTAssertEqual(editor.markdown, "Go [here](https://z.y 'Title') now", "text and address changed: the title stays")
    }

    // MARK: - Indentation as written

    func testListIndentationComesBackAsWritten() {
        for fixture in [
            "- a\n    - b\n        - c\n    - d\n- e",
            "- a\n\t- b\n\t\t- c\n\t- d",
            "1. a\n   1. b\n      1. c\n2. d",
            "- a\n\t- b\n   - c",
            "- [ ] a\n    - [x] b\n\t- [ ] c",
            "* a\n    + b\n\n    + c",
            "- 1\n  - 2\n    - 3\n      - 4\n        - 5\n          - 6\n            - 7\n              - 8\n                - 9\n                  - 10",
        ] {
            assertRoundTrip(fixture)
        }
        // Four spaces or a tab are one level of a list indented so.
        func level(_ markdown: String, _ text: String) -> Int? { attribute(.noteIndent, markdown, at: text) as? Int }
        XCTAssertEqual(level("- a\n    - b\n        - c", "b"), 1)
        XCTAssertEqual(level("- a\n    - b\n        - c", "c"), 2)
        XCTAssertEqual(level("- a\n\t- b", "b"), 1)
        XCTAssertEqual(level("- a\n  - b\n    - c\n  - d", "d"), 1)
        XCTAssertEqual(level("- a\n   - b", "b"), 1)
        // Eight levels at most, and room for the text on a phone.
        let deep = "- 1\n  - 2\n    - 3\n      - 4\n        - 5\n          - 6\n            - 7\n              - 8\n                - 9\n                  - 10"
        XCTAssertEqual(level(deep, "9"), 8)
        XCTAssertEqual(level(deep, "10"), 8)
        XCTAssertEqual(NoteBlock.maxIndent, 8)
        XCTAssertLessThan(NoteMarkdown.listHead(indent: 8), 160)
        // Remaining: a single space before an item of the first level.
        XCTAssertEqual(roundTrip(" - a\n - b"), "- a\n- b", EditorRoundTripTests.allowedNormalizations["indent"]!)
    }

    func testNewItemsFollowTheirListsIndentation() throws {
        let editor = try Editor("- a\n    - b")
        editor.place(after: "b")
        editor.type("\nc")
        XCTAssertEqual(editor.markdown, "- a\n    - b\n    - c", "Return keeps the list's four spaces")
        editor.controller.perform(.shift(deeper: true))
        XCTAssertEqual(editor.markdown, "- a\n    - b\n        - c", "a level deeper goes on by four")
        editor.controller.perform(.shift(deeper: false))
        editor.controller.perform(.shift(deeper: false))
        XCTAssertEqual(editor.markdown, "- a\n    - b\n- c")
        editor.controller.perform(.shift(deeper: true))
        XCTAssertEqual(editor.markdown, "- a\n    - b\n    - c", "back in: the list's step again")
        // Tabs stay tabs.
        let tabs = try Editor("1. a\n\t1. b")
        tabs.place(after: "b")
        tabs.type("\nc")
        XCTAssertEqual(tabs.markdown, "1. a\n\t1. b\n\t2. c")
        // A new list keeps two spaces.
        let fresh = try Editor("")
        fresh.type("- x\ny")
        fresh.controller.perform(.shift(deeper: true))
        XCTAssertEqual(fresh.markdown, "- x\n  - y")
    }

    func testIndentedChecklistsAreReadTheSameAfterAnEdit() throws {
        let markdown = "Plan\n- [ ] a\n    - [ ] b\n\t- [x] c\n      - [ ] d\n- [ ] e"
        let before = Todos.subtasks(in: markdown)
        let editor = try Editor(markdown)
        editor.place(after: "e")
        editor.type("f")
        editor.coordinator.flush()
        XCTAssertEqual(editor.stored, markdown.replacingOccurrences(of: "- [ ] e", with: "- [ ] ef"))
        let after = Todos.subtasks(in: editor.stored)
        XCTAssertEqual(after.map(\.indent), before.map(\.indent))
        XCTAssertEqual(after.map(\.done), before.map(\.done))
        XCTAssertEqual(after.map(\.line), before.map(\.line))
        XCTAssertEqual(after.map(\.text), ["a", "b", "c", "d", "ef"])
    }

    // MARK: - Opening never writes

    func testOpeningNeverWritesTheNewKinds() throws {
        let markdown = "Tea[^1] $x$ \\*\n```swift\nlet a = 1\n```\n$$\nx\n$$\n- a\n    - b\n\n[^1]: Note"
        let editor = try Editor(markdown)
        editor.coordinator.flush()
        XCTAssertEqual(editor.writes, 0)
        XCTAssertEqual(editor.markdown, markdown)
    }
}

/// A real text view with the editor, for typing.
@MainActor
private final class Editor {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
    let textView = NotePlatformTextView(usingTextLayoutManager: true)
    let controller = NoteEditorController()
    var coordinator: NoteTextCoordinator!
    var stored: String
    var writes = 0

    init(_ markdown: String) throws {
        stored = markdown
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: { [unowned self] in stored }, set: { [unowned self] in stored = $0; writes += 1 }), controller: controller)
        textView.frame = window.bounds
        textView.coordinator = coordinator
        textView.delegate = coordinator
        window.addSubview(textView)
        coordinator.textView = textView
        coordinator.load(markdown)
        controller.bind(coordinator)
        textView.isEditable = true
        window.makeKeyAndVisible()
        textView.becomeFirstResponder()
        controller.isEditing = true
    }

    var storage: NSTextStorage { textView.noteStorage! }
    var shown: String { textView.text }
    var markdown: String { NoteMarkdown.markdown(from: storage) }

    func range(of text: String) -> NSRange { (shown as NSString).range(of: text) }

    func place(after text: String) {
        let found = range(of: text)
        textView.selectedRange = NSRange(location: NSMaxRange(found), length: 0)
        coordinator.selectionChanged()
    }

    func attribute(_ key: NSAttributedString.Key, at text: String) -> Any? {
        let found = range(of: text)
        guard found.location != NSNotFound else { return nil }
        return storage.attribute(key, at: found.location, effectiveRange: nil)
    }

    func type(_ text: String) {
        for character in text {
            let key = String(character)
            if coordinator.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: key) {
                textView.insertText(key)
            }
        }
    }
}
