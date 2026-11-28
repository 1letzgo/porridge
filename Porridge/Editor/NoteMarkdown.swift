import Foundation
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#endif

extension NSAttributedString.Key {
    /// Kind of the paragraph: "h1" … "h6", "quote", "bullet", "numbered", "checklist" or "code". Plain paragraphs have none.
    static let noteBlock = NSAttributedString.Key("PorridgeNoteBlock")
    /// A list item's or quote's mark as it was written where it is not the editor's own (`* `, `) `, `>`;
    /// `NoteBlock.marker`), so the line is written back the same.
    static let noteMarker = NSAttributedString.Key("PorridgeNoteMarker")
    /// A numbered item: the number its list starts with (Int, not 1; `NoteBlock.start`).
    static let noteListStart = NSAttributedString.Key("PorridgeNoteListStart")
    /// Nesting level of a list paragraph (Int).
    static let noteIndent = NSAttributedString.Key("PorridgeNoteIndent")
    /// On the checkbox attachment: whether it is ticked.
    static let noteChecked = NSAttributedString.Key("PorridgeNoteChecked")
    /// On bold text read from marks: the delimiter it was written with (`**` or `__`).
    static let noteStrongMark = NSAttributedString.Key("PorridgeNoteStrongMark")
    /// On italic text read from marks: the delimiter it was written with (`*` or `_`).
    static let noteEmphasisMark = NSAttributedString.Key("PorridgeNoteEmphasisMark")
    /// On text both bold and italic: the italic mark stood outside the bold one (`_**x**_`).
    static let noteEmphasisOutside = NSAttributedString.Key("PorridgeNoteEmphasisOutside")
    /// On struck-through text (`~~x~~`): true.
    static let noteStrike = NSAttributedString.Key("PorridgeNoteStrike")
    /// On highlighted text (`==x==`): true.
    static let noteHighlight = NSAttributedString.Key("PorridgeNoteHighlight")
    /// On inline code (`` `x` ``): the backticks it was written with.
    static let noteCode = NSAttributedString.Key("PorridgeNoteCode")
    /// On text with several marks read: their order outer to inner (`NoteInline.Trait` letters, "bs" for `**~~x~~**`).
    static let noteMarkOrder = NSAttributedString.Key("PorridgeNoteMarkOrder")
    /// On the text of a `[text](url)` link: which link and its address as written (`NoteMarkdown.linkValue`), so it is
    /// written back as it was read.
    static let noteLink = NSAttributedString.Key("PorridgeNoteLink")
    /// On every link the editor shows (`[text](url)`, `<url>`, a bare address): the address a tap or click opens.
    static let noteLinkURL = NSAttributedString.Key("PorridgeNoteLinkURL")
    /// A list item: its list's whitespace per level as written (`NoteBlock.indentWidths`, joined by "|"); none: two
    /// spaces per level.
    static let noteIndentWidths = NSAttributedString.Key("PorridgeNoteIndentWidths")
    /// On a character read with a backslash in front (`\*`, `\[`): true. The backslash is hidden and written back.
    static let noteEscape = NSAttributedString.Key("PorridgeNoteEscape")
    /// Looks only (`colorTags`): on a footnote reference "ref:<label>" (raised, in the accent color), on the mark of a
    /// footnote's definition "def:<label>"; a tap or click goes from one to the other (`jumpToFootnote`).
    static let noteFootnote = NSAttributedString.Key("PorridgeNoteFootnote")
    /// Looks only: on the line of a footnote's definition (`[^1]: …`), smaller and in the secondary color.
    static let noteFootnoteLine = NSAttributedString.Key("PorridgeNoteFootnoteLine")
    /// Looks only: on inline math (`$x$`, `$$x$$`), its dollar signs included: monospaced on a tint.
    static let noteMath = NSAttributedString.Key("PorridgeNoteMath")
    /// A line of a list item without a mark of its own (indented under the item, `NoteMarkdown.continuation`):
    /// "<item's level>|<its whitespace as written>". Shown with the item's hanging indent, the whitespace hidden and
    /// written back in front of the text.
    static let noteContinuation = NSAttributedString.Key("PorridgeNoteContinuation")
    /// A Setext heading (`Title` over `===` or `---`): its underline as written, written back on the line after it.
    static let noteSetext = NSAttributedString.Key("PorridgeNoteSetext")
    /// The first line of a callout (`> [!note] Title`): its `[!note]` and the spaces after it as written; the line
    /// shows an icon (an attachment, its marker) and the title.
    static let noteCallout = NSAttributedString.Key("PorridgeNoteCallout")
    /// Looks only: on every line of a callout, its kind ("note", "tip", "warning", …): the color of its bar.
    static let noteCalloutKind = NSAttributedString.Key("PorridgeNoteCalloutKind")
    /// On a character read from an entity (`&amp;` shown as "&"): the entity as written, written back so.
    static let noteEntity = NSAttributedString.Key("PorridgeNoteEntity")
    /// Looks only: on the picture symbol in front of the text of an image with a web address (never written).
    static let noteImageSymbol = NSAttributedString.Key("PorridgeNoteImageSymbol")
    /// On struck-through or highlighted text written with a tag (`<s>`, `<del>`, `<mark>`): the tag as written.
    static let noteStrikeTag = NSAttributedString.Key("PorridgeNoteStrikeTag")
    static let noteHighlightTag = NSAttributedString.Key("PorridgeNoteHighlightTag")
    /// On text inside `<u>`, `<sub>`, `<sup>` or `<kbd>`: the opening tag as written (underlined, lowered, raised, a key).
    static let noteUnderline = NSAttributedString.Key("PorridgeNoteUnderline")
    static let noteSubscript = NSAttributedString.Key("PorridgeNoteSubscript")
    static let noteSuperscript = NSAttributedString.Key("PorridgeNoteSuperscript")
    static let noteKeyboard = NSAttributedString.Key("PorridgeNoteKeyboard")
    /// Looks only: on raw inline HTML shown as typed: "tag" (dimmed, monospaced), "br" or "comment" (dimmed).
    static let noteHTML = NSAttributedString.Key("PorridgeNoteHTML")
    /// A code paragraph that is no fenced block's line: "indented" (an indented code block) or "html" (an HTML block,
    /// shown as typed, dimmed and monospaced, without the code tint). Written back as typed, like code.
    static let noteCodeKind = NSAttributedString.Key("PorridgeNoteCodeKind")
    /// On a callout's icon: whether it shows the kind's name after it (the line has no title of its own).
    static let noteCalloutLabel = NSAttributedString.Key("PorridgeNoteCalloutLabel")
}

/// The note as rich text for the text view, and back to Markdown for storage. Markdown stays the format of
/// the note (sync, search, tags, summaries); the text view only ever sees attributed text.
///
/// Every paragraph carries its kind as an attribute. Lists have their marker as text at the start of the
/// paragraph ("•" or "1." and a tab, then a hanging indent); a checklist line starts with a checkbox
/// attachment. The text view cannot keep a list in its typing attributes (it strips `NSTextList`), which is
/// why the markers are characters. Inline: bold and italic are font traits; `#tags` are colored for display.
enum NoteMarkdown {
    static let indentStep: CGFloat = 22
    /// Width of the marker column of a list (marker text, then the tab to the text).
    static let markerWidth: CGFloat = 24
    static let checkboxGap: CGFloat = 8
    /// The circle of a checklist line: 18 pt at the standard text size; on iOS it grows with the body text (up to
    /// 40 pt) like the text beside it.
    static var checkboxSize: CGFloat {
        #if os(macOS)
        18
        #else
        min(UIFontMetrics(forTextStyle: .body).scaledValue(for: 18), 40)
        #endif
    }

    // MARK: - Markdown → attributed

    /// Tables, images and dividers become one attachment character each (`NoteBlockAttachment`) that keeps its
    /// Markdown; lines in fenced code blocks are `code` paragraphs.
    static func attributed(from markdown: String) -> NSAttributedString {
        let segments = NoteRichText.scan(markdown)
        // Lines of a `$$` block are shown like code: as typed, monospaced on the tint.
        let math = mathBlockLines(segments)
        // `[text][label]` links read the note's definitions (outside code).
        var definitions: [String: String] = [:]
        if markdown.contains("]:") {
            var lines: [String] = []
            for (index, segment) in segments.enumerated() where !math.contains(index) {
                if case .line(let line, false) = segment { lines.append(line) }
            }
            definitions = NoteInline.referenceDefinitions(in: lines)
        }
        return NoteInline.$referenceDefinitions.withValue(definitions) { attributed(segments: segments, math: math, markdown: markdown) }
    }

    private static func attributed(segments: [NoteSegment], math: Set<Int>, markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var blocks: [NoteBlock?] = segments.enumerated().map { index, segment in
            guard case .line(let line, let code) = segment else { return nil }
            return code || math.contains(index) ? NoteBlock(kind: .code, text: line) : NoteBlock.parse(line: line)
        }
        // Indented code blocks and HTML blocks: lines shown as typed, like code (`.noteCodeKind`).
        let raw = rawBlockLines(segments, blocks: blocks, math: math)
        for (index, _) in raw {
            if case .line(let line, _) = segments[index] { blocks[index] = NoteBlock(kind: .code, text: line) }
        }
        // Setext headings: the lines of text are a heading, the underline is kept on its last line (`.noteSetext`, the
        // lines before have an empty one) and not shown.
        var underlines: [Int: String] = [:]
        var setextParts = Set<Int>()
        if markdown.contains("\n=") || markdown.contains("-") {
            for heading in setextHeadings(segments, blocks: blocks, math: math) {
                let level = heading.underline.contains("=") ? 1 : 2
                for index in heading.lines {
                    blocks[index] = NoteBlock(kind: .heading(level), text: blocks[index]?.text ?? "")
                    if index != heading.lines.upperBound { setextParts.insert(index) }
                }
                underlines[heading.lines.upperBound] = heading.underline
                blocks[heading.lines.upperBound + 1] = nil
            }
        }
        nestLists(&blocks)
        let continuations = continuationLines(segments, blocks: blocks)
        let callouts = calloutLines(blocks)
        var counters: [Int: Int] = [:]
        // The number each level's list starts with: every item of a list carries it (`.noteListStart`), so the numbers
        // count on from it when an item is added, moved or taken away.
        var starts: [Int: Int] = [:]
        for (i, segment) in segments.enumerated() {
            // The underline of a Setext heading is part of its heading.
            if i > 0, underlines[i - 1] != nil { continue }
            let isLast = i == segments.count - 1 || (underlines[i] != nil && i + 1 == segments.count - 1)
            var block: NoteBlock
            switch segment {
            case .block(let rich, let source):
                _ = next(counters: &counters, kind: .paragraph, indent: 0)
                let paragraph = NSMutableAttributedString(attributedString: blockString(rich, source: source))
                if !isLast {
                    paragraph.append(NSAttributedString(string: "\n", attributes: paragraph.attributes(at: 0, effectiveRange: nil).filter { $0.key != .attachment && $0.key != .noteRawBlock }))
                }
                result.append(paragraph)
                continue
            case .line:
                block = blocks[i] ?? NoteBlock()
            }
            let continuation = continuations[i]
            if let continuation { block.text = String(block.text.dropFirst(continuation.space.count)) }
            let callout = callouts[i]
            if let header = callout?.header { block.text = header.title }
            if block.countingKind == .numbered {
                if counters.filter({ $0.key <= block.indent })[block.indent] == nil { starts[block.indent] = block.start ?? 1 }
                let start = starts[block.indent] ?? 1
                block.start = start == 1 ? nil : start
            }
            // A line of a list item counts on its list.
            let number = continuation != nil ? 0 : next(counters: &counters, kind: block.countingKind, indent: block.indent, start: block.start)
            let paragraph = NSMutableAttributedString(attributedString: inline(block.text, kind: block.kind))
            if !isLast { paragraph.append(NSAttributedString(string: "\n")) }
            if let header = callout?.header {
                paragraph.insert(calloutIcon(kind: callout?.kind ?? "note", label: header.title.isEmpty), at: 0)
                markCalloutTitle(paragraph, from: 1)
            } else {
                paragraph.insert(marker(kind: block.kind, number: number, marker: block.marker), at: 0)
            }
            let whole = NSRange(location: 0, length: paragraph.length)
            paragraph.addAttributes(paragraphAttributes(kind: block.kind, indent: block.indent, marker: block.marker, start: block.start,
                                                        widths: block.indentWidths), range: whole)
            if let continuation {
                paragraph.addAttributes([.noteContinuation: "\(continuation.level)|" + continuation.space,
                                         .paragraphStyle: continuationStyle(level: continuation.level)], range: whole)
            }
            if let underline = underlines[i] {
                paragraph.addAttribute(.noteSetext, value: underline, range: whole)
            } else if setextParts.contains(i) {
                paragraph.addAttribute(.noteSetext, value: "", range: whole)
            }
            if let rawKind = raw[i] { paragraph.addAttribute(.noteCodeKind, value: rawKind, range: whole) }
            // A `$$` block's lines: Return on its closing `$$` ends it, as on a code fence.
            else if math.contains(i) { paragraph.addAttribute(.noteCodeKind, value: "math", range: whole) }
            if let callout {
                paragraph.addAttribute(.noteCalloutKind, value: callout.kind, range: whole)
                if let header = callout.header { paragraph.addAttribute(.noteCallout, value: header.raw, range: whole) }
            }
            colorTags(in: paragraph, range: whole, kind: block.kind)
            result.append(paragraph)
        }
        if markdown.contains("```") { highlightCode(in: result) }
        return result
    }

    // MARK: - Setext headings, lines of list items, callouts

    private static let setextEquals = try! NSRegularExpression(pattern: #"^ {0,3}=+[ \t]*$"#)

    /// A Setext heading's underline: `===` or `---` (up to three spaces in front, spaces after).
    static func isSetextUnderline(_ line: String) -> Bool {
        let whole = NSRange(location: 0, length: (line as NSString).length)
        return (line.contains("=") && setextEquals.firstMatch(in: line, range: whole) != nil) || NoteRichText.isSetextUnderline(line)
    }

    /// The Setext headings (CommonMark): a paragraph (lines of text: no list, heading, quote, block, code or definition;
    /// its first line not indented) right over `===` (a Title) or `---` (a Heading) is a heading of all its lines. Only
    /// where the paragraph begins after an empty line, a heading (a Setext one too), a block, code or the note's start; a
    /// paragraph under a list item or a quote would be part of it (lazy lines): left as typed. Each: the lines of its text
    /// and its underline.
    static func setextHeadings(_ segments: [NoteSegment], blocks: [NoteBlock?], math: Set<Int>) -> [(lines: ClosedRange<Int>, underline: String)] {
        var result: [(lines: ClosedRange<Int>, underline: String)] = []
        // The underline of the heading before.
        var taken = -1
        func isText(_ index: Int) -> Bool {
            guard index > taken, case .line(let text, false) = segments[index], !math.contains(index),
                  let block = blocks[index], block.kind == .paragraph, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            return NoteInline.referenceDefinition(in: text) == nil && footnoteDefinition(in: text) == nil
        }
        var u = 1
        while u < segments.count {
            defer { u += 1 }
            guard case .line(let underline, false) = segments[u], !math.contains(u), blocks[u]?.kind == .paragraph,
                  isSetextUnderline(underline) else { continue }
            var first = u
            while first > 0, isText(first - 1) { first -= 1 }
            guard first < u, case .line(let head, false) = segments[first], let c = head.first, c != " ", c != "\t" else { continue }
            if first > 0, first - 1 != taken {
                switch segments[first - 1] {
                case .block: break
                case .line(let above, let code):
                    let isHeading = (blocks[first - 1]?.kind.headingLevel ?? 0) > 0
                    let isCode = code || math.contains(first - 1) || blocks[first - 1]?.kind == .code
                    guard isCode || isHeading || above.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                }
            }
            result.append((first...(u - 1), underline))
            taken = u
        }
        return result
    }

    // MARK: - Indented code and HTML blocks

    /// The block tags of CommonMark's HTML blocks of the sixth kind (they may interrupt a paragraph).
    private static let htmlBlockTags: Set<String> = [
        "address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center", "col", "colgroup", "dd",
        "details", "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset",
        "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu",
        "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param", "search", "section", "summary", "table",
        "tbody", "td", "tfoot", "th", "thead", "title", "tr", "track", "ul",
    ]

    /// The kind (1–7) of the HTML block a line begins (CommonMark 4.6; up to three spaces in front), 0: none.
    static func htmlBlockKind(_ line: String) -> Int {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, trimmed.hasPrefix("<") else { return 0 }
        let lower = trimmed.lowercased()
        func ends(after prefix: String) -> Bool {
            let rest = lower.dropFirst(prefix.count)
            return rest.isEmpty || rest.first == " " || rest.first == "\t" || rest.first == ">" || rest.hasPrefix("/>")
        }
        for name in ["script", "pre", "style", "textarea"] where lower.hasPrefix("<" + name) {
            let rest = lower.dropFirst(name.count + 1)
            if rest.isEmpty || rest.first == " " || rest.first == "\t" || rest.first == ">" { return 1 }
        }
        if lower.hasPrefix("<!--") { return 2 }
        if lower.hasPrefix("<?") { return 3 }
        if lower.hasPrefix("<![cdata[") { return 5 }
        if lower.hasPrefix("<!"), let letter = lower.dropFirst(2).first, letter.isASCII, letter.isLetter { return 4 }
        let open = lower.hasPrefix("</") ? "</" : "<"
        let name = String(lower.dropFirst(open.count).prefix { $0.isASCII && ($0.isLetter || $0.isNumber) })
        if htmlBlockTags.contains(name), ends(after: open + name) { return 6 }
        // A whole tag alone on its line (not of the first kind).
        if let tag = NoteInline.htmlTag(in: String(trimmed)), tag.end == (String(trimmed) as NSString).length
            || String(trimmed).utf16.dropFirst(tag.end).allSatisfy({ $0 == 0x20 || $0 == 0x09 }),
           !["script", "pre", "style", "textarea"].contains(tag.name.lowercased()) {
            return 7
        }
        return 0
    }

    /// Whether a line ends an HTML block of the first five kinds (its closing tag, `-->`, `?>`, `>`, `]]>`).
    static func endsHTMLBlock(_ line: String, kind: Int) -> Bool {
        switch kind {
        case 1:
            let lower = line.lowercased()
            return ["</script>", "</pre>", "</style>", "</textarea>"].contains { lower.contains($0) }
        case 2: return line.contains("-->")
        case 3: return line.contains("?>")
        case 4: return line.contains(">")
        case 5: return line.contains("]]>")
        default: return false
        }
    }

    /// The columns of a line's leading whitespace (a tab to the next multiple of four).
    static func leadingColumns(_ line: String) -> Int {
        var column = 0
        for character in line {
            if character == " " { column += 1 } else if character == "\t" { column = (column / 4 + 1) * 4 } else { break }
        }
        return column
    }

    /// The lines of indented code blocks ("indented") and HTML blocks ("html"), by CommonMark: an indented code block is
    /// lines indented by four columns or more (empty lines between them included) that do not continue a paragraph, a
    /// list item or a footnote (after an empty line, a heading, a block, code or the note's start, outside lists); an HTML
    /// block starts with one of CommonMark's seven kinds of start (`htmlBlockKind`; the seventh not under text) outside
    /// lists and runs to its end (`endsHTMLBlock`) or to the next empty line. Fenced code, math blocks, tables, images
    /// and dividers stay what they are.
    static func rawBlockLines(_ segments: [NoteSegment], blocks: [NoteBlock?], math: Set<Int>) -> [Int: String] {
        var result: [Int: String] = [:]
        var inList = false, inFootnote = false
        // A paragraph ended on the line before (an indented line or a tag of the seventh kind may begin a block).
        var interruptible = true
        var previousBlank = true
        func blank(_ line: String) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }
        func textLine(_ index: Int) -> String? {
            guard index < segments.count, case .line(let line, false) = segments[index], !math.contains(index) else { return nil }
            return line
        }
        var i = 0
        while i < segments.count {
            guard let line = textLine(i), let block = blocks[i] else {
                // A block, fenced code or math: what follows a table could be one of its rows.
                if case .block(.table, _) = segments[i] { interruptible = false } else { interruptible = true }
                inList = false
                inFootnote = false
                previousBlank = false
                i += 1
                continue
            }
            if blank(line) {
                interruptible = true
                previousBlank = true
                i += 1
                continue
            }
            let columns = leadingColumns(line)
            if columns == 0, previousBlank {
                // Unindented text after an empty line ends a list or a footnote (right under them it is a lazy line); an
                // HTML block or a new item may begin here.
                inList = false
                inFootnote = false
            }
            if columns <= 3, !inList, line.contains("<") {
                let kind = htmlBlockKind(line)
                if kind > 0, kind < 7 || interruptible {
                    var end = i
                    if kind <= 5 {
                        while !endsHTMLBlock(textLine(end) ?? "", kind: kind), textLine(end + 1) != nil { end += 1 }
                    } else {
                        while let next = textLine(end + 1), !blank(next) { end += 1 }
                    }
                    for index in i...end { result[index] = "html" }
                    i = end + 1
                    inList = false
                    inFootnote = false
                    interruptible = true
                    previousBlank = false
                    continue
                }
            }
            if columns >= 4, !inList, !inFootnote, interruptible {
                var end = i
                var k = i + 1
                while let next = textLine(k) {
                    if blank(next) { k += 1; continue }
                    guard leadingColumns(next) >= 4 else { break }
                    end = k
                    k += 1
                }
                for index in i...end { result[index] = "indented" }
                i = end + 1
                interruptible = true
                previousBlank = false
                continue
            }
            if block.isList {
                inList = true
                inFootnote = false
            } else if block.kind.headingLevel > 0 || block.kind == .quote {
                inList = false
                inFootnote = false
            } else if columns <= 3, footnoteDefinition(in: line) != nil {
                inList = false
                inFootnote = true
            }
            interruptible = block.kind.headingLevel > 0
            previousBlank = false
            i += 1
        }
        return result
    }

    /// Whether opening a note of `markdown` reads its last line as a line of an indented code block (`rawBlockLines`):
    /// the editor asks for a line being typed, with the note's Markdown up to it (what follows cannot change it).
    static func lastLineIsIndentedCode(_ markdown: String) -> Bool {
        let segments = NoteRichText.scan(markdown)
        guard let last = segments.indices.last, case .line(_, false) = segments[last] else { return false }
        let math = mathBlockLines(segments)
        guard !math.contains(last) else { return false }
        let blocks: [NoteBlock?] = segments.enumerated().map { index, segment in
            guard case .line(let line, let code) = segment else { return nil }
            return code || math.contains(index) ? NoteBlock(kind: .code, text: line) : NoteBlock.parse(line: line)
        }
        return rawBlockLines(segments, blocks: blocks, math: math)[last] == "indented"
    }

    /// A line of a list item without a mark: its item's level and its whitespace as written (hidden in the editor).
    typealias Continuation = (level: Int, space: String)

    /// The lines of list items without a mark of their own: text indented under an item (right under it, or under
    /// another such line), or after empty lines indented by two columns or more (a further paragraph of the item).
    static func continuationLines(_ segments: [NoteSegment], blocks: [NoteBlock?]) -> [Int: Continuation] {
        var result: [Int: Continuation] = [:]
        var owner: Int?
        var afterEmpty = false
        for (index, block) in blocks.enumerated() {
            guard let block, case .line = segments[index] else { owner = nil; continue }
            if block.isList {
                owner = block.indent
                afterEmpty = false
                continue
            }
            guard block.kind == .paragraph else { owner = nil; continue }
            let text = block.text
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                afterEmpty = true
                continue
            }
            let space = NoteBlock.leadingSpace(text)
            guard let level = owner, !space.isEmpty else { owner = nil; continue }
            let columns = space.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if afterEmpty, columns < 2 { owner = nil; continue }
            result[index] = (level, space)
        }
        return result
    }

    /// The paragraph style of a line of a list item: the item's hanging indent.
    static func continuationStyle(level: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 4
        style.lineSpacing = 2
        let head = listHead(indent: level) + markerWidth
        style.firstLineHeadIndent = head
        style.headIndent = head
        return style
    }

    /// A paragraph's line of a list item (`.noteContinuation`): its item's level and its whitespace as written.
    static func continuation(of attributes: [NSAttributedString.Key: Any]) -> Continuation? {
        guard let value = attributes[.noteContinuation] as? String, let bar = value.firstIndex(of: "|") else { return nil }
        return (Int(value[..<bar]) ?? 0, String(value[value.index(after: bar)...]))
    }

    private static let calloutPattern = try! NSRegularExpression(pattern: #"^\[!([A-Za-z][A-Za-z0-9_-]{0,23})\]([+-]?)([ \t]*)(.*)$"#)

    /// The callout mark at the start of a quote's first line (`[!note] Title`, GitHub and Obsidian): its kind (lower
    /// case), the mark with the spaces after it as written, and the title.
    static func calloutHeader(_ text: String) -> (kind: String, raw: String, title: String)? {
        guard text.hasPrefix("[!") else { return nil }
        let ns = text as NSString
        guard let m = calloutPattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let title = ns.substring(with: m.range(at: 4))
        let raw = ns.substring(with: NSRange(location: 0, length: m.range(at: 4).location))
        return (ns.substring(with: m.range(at: 1)).lowercased(), raw, title)
    }

    /// The lines of callouts: a quote whose first line starts with `[!kind]`, each line with the callout's kind, its
    /// first line also with its mark and title.
    static func calloutLines(_ blocks: [NoteBlock?]) -> [Int: (kind: String, header: (raw: String, title: String)?)] {
        var result: [Int: (kind: String, header: (raw: String, title: String)?)] = [:]
        var current: String?
        var previousQuote = false
        for (index, block) in blocks.enumerated() {
            guard let block, block.kind == .quote else { current = nil; previousQuote = false; continue }
            if !previousQuote, let header = calloutHeader(block.text) {
                current = header.kind
                result[index] = (header.kind, (header.raw, header.title))
            } else if let current {
                result[index] = (current, nil)
            }
            previousQuote = true
        }
        return result
    }

    /// The five kinds of GitHub's alerts; other kinds (Obsidian has more) look like a note.
    static let calloutKinds = ["note", "tip", "important", "warning", "caution"]

    static func calloutStyle(_ kind: String) -> (symbol: String, title: String, color: PlatformColor) {
        #if os(macOS)
        let colors: [PlatformColor] = [.systemBlue, .systemGreen, .systemPurple, .systemOrange, .systemRed]
        #else
        let colors: [PlatformColor] = [.systemBlue, .systemGreen, .systemPurple, .systemOrange, .systemRed]
        #endif
        switch kind {
        case "tip", "hint", "success", "check", "done": return ("lightbulb", String(localized: "Tip"), colors[1])
        case "important": return ("exclamationmark.bubble", String(localized: "Important"), colors[2])
        case "warning", "attention", "question", "help", "faq": return ("exclamationmark.triangle", String(localized: "Warning"), colors[3])
        case "caution", "danger", "error", "failure", "fail", "missing", "bug": return ("exclamationmark.octagon", String(localized: "Caution"), colors[4])
        case "note": return ("info.circle", String(localized: "Note"), colors[0])
        default: return ("info.circle", kind.prefix(1).uppercased() + kind.dropFirst(), colors[0])
        }
    }

    /// The title of a callout's first line: bold in its color (its letters are bold by the line, not by a mark).
    static func markCalloutTitle(_ paragraph: NSMutableAttributedString, from start: Int) {
        let range = NSRange(location: start, length: paragraph.length - start)
        guard range.length > 0 else { return }
        paragraph.enumerateAttribute(.font, in: range, options: []) { value, run, _ in
            guard let font = value as? PlatformFont, paragraph.attribute(.attachment, at: run.location, effectiveRange: nil) == nil else { return }
            paragraph.addAttribute(.font, value: withTraits(font, bold: true, italic: isItalic(font)), range: run)
        }
    }

    /// The icon of a callout's first line (its marker, one attachment character), with the kind's name after it when the
    /// line has no title of its own.
    static func calloutIcon(kind: String, label: Bool) -> NSAttributedString {
        let style = calloutStyle(kind)
        let font = withTraits(baseFont(kind: .paragraph), bold: true, italic: false)
        let text = label ? NSAttributedString(string: style.title, attributes: [.font: font, .foregroundColor: style.color]) : nil
        let iconSize = (font.pointSize * 1.05).rounded()
        let gap: CGFloat = 6
        let width = iconSize + gap + (text.map { ceil($0.size().width) + gap } ?? 0)
        let height = ceil(max(iconSize, font.ascender - font.descender))
        let attachment = NSTextAttachment()
        #if os(macOS)
        let configuration = NSImage.SymbolConfiguration(pointSize: iconSize * 0.85, weight: .semibold).applying(.init(paletteColors: [style.color]))
        let symbol = NSImage(systemSymbolName: style.symbol, accessibilityDescription: style.title)?.withSymbolConfiguration(configuration)
        attachment.image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if let symbol {
                let size = symbol.size
                symbol.draw(in: NSRect(x: (iconSize - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height))
            }
            text?.draw(at: NSPoint(x: iconSize + gap, y: (height - (font.ascender - font.descender)) / 2 - font.descender * 0))
            return true
        }
        #else
        let configuration = UIImage.SymbolConfiguration(pointSize: iconSize * 0.85, weight: .semibold)
        let symbol = UIImage(systemName: style.symbol, withConfiguration: configuration)
        let asset = UIImageAsset()
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: appearance)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: UIGraphicsImageRendererFormat(for: traits))
            let image = renderer.image { _ in
                traits.performAsCurrent {
                    if let symbol = symbol?.withTintColor(style.color.resolvedColor(with: traits), renderingMode: .alwaysOriginal) {
                        let size = symbol.size
                        symbol.draw(in: CGRect(x: (iconSize - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height))
                    }
                    text?.draw(at: CGPoint(x: iconSize + gap, y: (height - (font.ascender - font.descender)) / 2))
                }
            }
            asset.register(image, with: traits)
        }
        attachment.image = asset.image(with: .current)
        #endif
        attachment.bounds = CGRect(x: 0, y: font.descender, width: width, height: height)
        #if !os(macOS)
        attachment.accessibilityLabel = style.title
        #endif
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes([.font: baseFont(kind: .quote), .noteCalloutKind: kind, .noteCalloutLabel: label], range: NSRange(location: 0, length: result.length))
        return result
    }

    static func calloutColor(_ kind: String) -> PlatformColor { calloutStyle(kind).color }

    /// The lines of `$$` blocks: a line `$$`, lines of text, a line `$$` (no empty line, block or code between; an
    /// unclosed `$$` is text).
    static func mathBlockLines(_ segments: [NoteSegment]) -> Set<Int> {
        var result = Set<Int>()
        var i = 0
        while i < segments.count {
            if case .line(let line, false) = segments[i], NoteRichText.isMathFence(line) {
                var j = i + 1
                var closing: Int?
                while j < segments.count, case .line(let inner, false) = segments[j], !inner.trimmingCharacters(in: .whitespaces).isEmpty {
                    if NoteRichText.isMathFence(inner) { closing = j; break }
                    j += 1
                }
                if let closing {
                    result.formUnion(i...closing)
                    i = closing + 1
                    continue
                }
            }
            i += 1
        }
        return result
    }

    /// List items nested as CommonMark reads their whitespace: an item two columns or more right of the one above is
    /// one level deeper (four spaces or a tab are one level of a list indented so, not two), at most
    /// `NoteBlock.maxIndent`; each item keeps its list's whitespace per level as written (`NoteBlock.indentWidths`), its
    /// own at its level. A line of text that does not start with whitespace, a block or code ends a list; empty and
    /// indented lines do not.
    static func nestLists(_ blocks: inout [NoteBlock?]) {
        var stack = [0]
        var run: [(index: Int, space: String)] = []
        func columns(_ space: String) -> Int {
            var column = 0
            for character in space { column = character == "\t" ? (column / 4 + 1) * 4 : column + 1 }
            return column
        }
        func finish() {
            defer { run = []; stack = [0] }
            guard !run.isEmpty else { return }
            var table: [Int: String] = [:]
            for item in run {
                let level = blocks[item.index]?.indent ?? 0
                if level > 0, table[level] == nil { table[level] = item.space }
            }
            let deepest = table.keys.max() ?? 0
            let standard = (0..<deepest).map { String(repeating: "  ", count: $0 + 1) }
            for item in run {
                guard var block = blocks[item.index] else { continue }
                var widths = (0..<deepest).map { table[$0 + 1] ?? standard[$0] }
                if block.indent > 0 { widths[block.indent - 1] = item.space }
                block.indentWidths = widths == standard ? [] : widths
                blocks[item.index] = block
            }
        }
        for index in blocks.indices {
            guard var block = blocks[index] else { finish(); continue }
            if block.isList {
                let space = block.indent > 0 ? block.indentWidths.last ?? "" : ""
                let column = columns(space)
                while stack.count > 1, column < stack[stack.count - 1] { stack.removeLast() }
                if column >= stack[stack.count - 1] + 2, stack.count - 1 < NoteBlock.maxIndent { stack.append(column) }
                block.indent = stack.count - 1
                blocks[index] = block
                run.append((index, space))
            } else if block.kind == .paragraph, block.text.isEmpty || block.text.hasPrefix(" ") || block.text.hasPrefix("\t") {
                continue
            } else {
                finish()
            }
        }
        finish()
    }

    /// Numbering: items at a level count on from the number their list starts with (`start`, read on the first item
    /// of a level; nil: 1); a paragraph that is no numbered item at that level ends them.
    static func next(counters: inout [Int: Int], kind: NoteBlock.Kind, indent: Int, start: Int? = nil) -> Int {
        if kind == .numbered {
            counters = counters.filter { $0.key <= indent }
            counters[indent] = counters[indent].map { $0 + 1 } ?? max(0, start ?? 1)
            return counters[indent]!
        }
        if kind.isList {
            counters = counters.filter { $0.key < indent }
        } else {
            counters = [:]
        }
        return 0
    }

    /// What stands in front of the text of a paragraph: the list marker, the checkbox, or nothing.
    /// - Parameter marker: the mark as written (`NoteBlock.marker`): a checklist item of a numbered list has its
    ///   number in front of its box.
    static func marker(kind: NoteBlock.Kind, number: Int, marker: String? = nil) -> NSAttributedString {
        switch kind {
        case .bullet: return markerText("•\t")
        case .numbered: return markerText("\(max(0, number)).\t")
        case .checklist(let checked):
            guard NoteBlock.isNumberedChecklist(kind, marker: marker) else { return checkbox(checked: checked) }
            let result = NSMutableAttributedString(attributedString: markerText("\(max(0, number)).\t"))
            // The paragraph's start carries whether it is ticked (`kind(of:)` reads it there).
            result.addAttribute(.noteChecked, value: checked, range: NSRange(location: 0, length: result.length))
            result.append(checkbox(checked: checked))
            return result
        default: return NSAttributedString()
        }
    }

    private static func markerText(_ text: String) -> NSAttributedString {
        var attributes = inlineAttributes(kind: .paragraph, bold: false, italic: false)
        attributes[.foregroundColor] = secondaryColor
        return NSAttributedString(string: text, attributes: attributes)
    }

    /// How many characters at the start of a paragraph are its marker.
    static func markerLength(in attributed: NSAttributedString, paragraph: NSRange) -> Int {
        guard paragraph.length > 0 else { return 0 }
        let (kind, _) = paragraphKind(in: attributed, at: paragraph.location)
        switch kind {
        case .bullet, .numbered:
            let text = (attributed.string as NSString).substring(with: paragraph)
            guard let tab = text.firstIndex(of: "\t") else { return 0 }
            // Only a real marker ("•" or "12."): a line pasted into a list has none, and cutting up to its
            // first tab would take text away.
            let head = text[..<tab]
            let isNumber = head.count > 1 && head.last == "." && head.dropLast().allSatisfy(\.isNumber)
            guard head == "•" || isNumber else { return 0 }
            return (text[...tab] as NSString).length
        case .checklist:
            func isBox(_ location: Int) -> Bool {
                location < attributed.length && attributed.attribute(.attachment, at: location, effectiveRange: nil) != nil
                    && attributed.attribute(.noteEntryLink, at: location, effectiveRange: nil) == nil
            }
            if isBox(paragraph.location) { return 1 }
            // A numbered checklist item: its number ("3.\t"), then the box.
            let text = (attributed.string as NSString).substring(with: NSRange(location: paragraph.location, length: min(paragraph.length, 6)))
            guard let tab = text.firstIndex(of: "\t") else { return 0 }
            let head = text[..<tab]
            guard head.count > 1, head.last == ".", head.dropLast().allSatisfy(\.isNumber) else { return 0 }
            let length = (text[...tab] as NSString).length
            return isBox(paragraph.location + length) ? length + 1 : 0
        case .quote:
            // A callout's icon.
            let isIcon = attributed.attribute(.attachment, at: paragraph.location, effectiveRange: nil) != nil
                && attributed.attribute(.noteCallout, at: paragraph.location, effectiveRange: nil) != nil
            return isIcon ? 1 : 0
        default:
            return 0
        }
    }

    /// Bold (`**`, `__`) and italic (`*`, `_`) as fonts, struck through (`~~`), highlighted (`==`) and code spans
    /// (monospaced on a tint) and `[text](url)` links (only the text, in the link color) of one line, read by the
    /// CommonMark rules (`NoteInline`): their marks are hidden, everything else stays as typed (images, reference
    /// links, autolinks and bare addresses, which are colored as links by `colorLinks`, escapes). Each run keeps the delimiter it was written with
    /// (`.noteStrongMark`, `.noteEmphasisMark`, `.noteCode`) and the order of its marks (`.noteMarkOrder`), so `__x__`
    /// is written back as `__x__` and `~~**x**~~` as such. A line whose marks the editor could not write back as they
    /// stand (bold inside bold, say) is shown as typed, marks and all: opening a note never changes its text.
    static func inline(_ text: String, kind: NoteBlock.Kind) -> NSAttributedString {
        // Code is shown as typed.
        if kind == .code { return NSAttributedString(string: text, attributes: inlineAttributes(kind: kind, bold: false, italic: false)) }
        let pieces = inlinePieces(text)
        let result = NSMutableAttributedString()
        if let pieces, NoteInline.markdown(pieces.map(\.run)) == text {
            var previousLink: String?
            for piece in pieces {
                // An image with a web address: a picture symbol in front of its text (never written back).
                if let link = piece.run.link, link.image, link.id != previousLink {
                    var attributes = inlineAttributes(kind: kind, bold: false, italic: false)
                    attributes[.noteLink] = linkValue(link)
                    attributes[.noteLinkURL] = piece.linkURL ?? ""
                    result.append(imageSymbol(attributes: attributes))
                }
                previousLink = piece.run.link?.id
                result.append(inlineString(piece, kind: kind))
            }
        } else {
            // As typed: only links to entries are links.
            for piece in inlinePieces(text, marks: false) ?? [] { result.append(inlineString(piece, kind: kind)) }
        }
        return result
    }

    /// The marks of a character written as HTML tags (the opening tag as written): `<s>`, `<mark>`, `<u>`, `<sub>`, `<sup>`,
    /// `<kbd>`.
    struct HTMLMarks {
        var strike: String?
        var highlight: String?
        var underline: String?
        var lowered: String?
        var raised: String?
        var keyboard: String?

        subscript(trait: NoteInline.Trait) -> String? {
            get {
                switch trait {
                case .underline: underline
                case .lowered: lowered
                case .raised: raised
                case .keyboard: keyboard
                default: nil
                }
            }
            set {
                switch trait {
                case .underline: underline = newValue
                case .lowered: lowered = newValue
                case .raised: raised = newValue
                case .keyboard: keyboard = newValue
                default: break
                }
            }
        }
    }

    /// A run of a line with its traits, or a link to an entry (its run holds the link's Markdown as written).
    struct InlinePiece {
        var run: NoteInline.StyledRun
        var link: EntryLinks.Link?
        /// Where its text starts in the line's Markdown (UTF-16).
        var start = 0
        /// The address of the `[text](url)` link it is text of.
        var linkURL: String?

        /// How many characters it is in the editor (a link to an entry is one).
        var shownLength: Int { link == nil ? run.text.utf16.count : 1 }
    }

    /// Where `offset` of a line's Markdown is in the line as shown from `pieces` (hidden marks count nothing, a link
    /// to an entry one).
    static func shownOffset(_ offset: Int, in pieces: [InlinePiece]) -> Int {
        var shown = 0
        for piece in pieces {
            let length = piece.run.text.utf16.count
            if offset <= piece.start { break }
            if offset >= piece.start + length { shown += piece.shownLength; continue }
            shown += piece.link == nil ? offset - piece.start : 0
            break
        }
        return shown
    }

    /// How many picture symbols `inline` puts in front of images with a web address that start before `offset` of the
    /// line's Markdown (they are shown characters no piece counts).
    static func imageSymbols(before offset: Int, in pieces: [InlinePiece]) -> Int {
        var count = 0
        var previous: String?
        for piece in pieces {
            guard piece.start < offset else { break }
            if let link = piece.run.link, link.image, link.id != previous { count += 1 }
            previous = piece.run.link?.id
        }
        return count
    }

    /// The line as runs of the same traits (a `[text](url)` link's text is runs with its `NoteInline.LinkMark`, the
    /// address to open in `InlinePiece.linkURL`). Without `marks` only links to entries are taken apart.
    static func inlinePieces(_ text: String, marks: Bool = true) -> [InlinePiece]? {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return [] }
        var hidden = [Bool](repeating: false, count: length)
        var strong = [String?](repeating: nil, count: length)
        var emphasis = [String?](repeating: nil, count: length)
        var outside = [Bool](repeating: false, count: length)
        var strike = [Bool](repeating: false, count: length)
        var highlight = [Bool](repeating: false, count: length)
        var code = [String?](repeating: nil, count: length)
        var order = [[NoteInline.Trait]](repeating: [], count: length)
        var link = [NoteInline.LinkMark?](repeating: nil, count: length)
        var escaped = [Bool](repeating: false, count: length)
        var entities = [String?](repeating: nil, count: length)
        // Marks written as tags: `<s>`/`<del>`, `<mark>`; `<u>`, `<sub>`, `<sup>`, `<kbd>` (the opening tag as written).
        // Made only for a line that has such marks (a line costs nothing more without them).
        var html: [HTMLMarks]?
        func setHTML(_ i: Int, _ change: (inout HTMLMarks) -> Void) {
            if html == nil { html = [HTMLMarks](repeating: HTMLMarks(), count: length) }
            change(&html![i])
        }
        var linkURLs: [String: String] = [:]
        var links: [Int: EntryLinks.Link] = [:]
        let spans = NoteInline.spans(in: text)
        let strongStarts = Set(spans.filter { $0.kind == .strong }.map(\.range.location))
        for span in spans {
            switch span.kind {
            case .strong where marks, .emphasis where marks:
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                let isStrong = span.kind == .strong
                // Italic around bold that begins with it: `_**x**_`.
                let around = !isStrong && strongStarts.contains(span.content.location)
                for i in span.content.location..<(span.content.location + span.content.length) {
                    if isStrong {
                        if strong[i] == nil { strong[i] = span.delimiter; order[i].append(.strong) }
                    } else {
                        if emphasis[i] == nil { emphasis[i] = span.delimiter; order[i].append(.emphasis) }
                        if around { outside[i] = true }
                    }
                }
            case .strikethrough where marks, .highlight where marks, .code where marks:
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                let tag = span.delimiter.hasPrefix("<") ? span.delimiter : nil
                for i in span.content.location..<(span.content.location + span.content.length) {
                    switch span.kind {
                    case .strikethrough:
                        if !strike[i] {
                            strike[i] = true
                            order[i].append(.strike)
                            if let tag { setHTML(i) { $0.strike = tag } }
                        }
                    case .highlight:
                        if !highlight[i] {
                            highlight[i] = true
                            order[i].append(.highlight)
                            if let tag { setHTML(i) { $0.highlight = tag } }
                        }
                    default: if code[i] == nil { code[i] = span.delimiter; order[i].append(.code) }
                    }
                }
            case .underline where marks, .lowered where marks, .raised where marks, .keyboard where marks:
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                let trait: NoteInline.Trait = switch span.kind {
                case .underline: .underline
                case .lowered: .lowered
                case .raised: .raised
                default: .keyboard
                }
                for i in span.content.location..<NSMaxRange(span.content) where html?[i][trait] == nil {
                    setHTML(i) { $0[trait] = span.delimiter }
                    order[i].append(trait)
                }
            case .link where marks:
                // Only its text is shown; `[` and `](url)` (a reference link's `][label]`) are kept with it to be written
                // back as they were.
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                guard let close = span.markers.last, close.length >= 1 else { continue }
                // `<a href="u">text</a>`: its opening tag as written is its tail.
                let html = span.delimiter.hasPrefix("<")
                let mark = html ? NoteInline.LinkMark(id: UUID().uuidString, tail: span.delimiter, html: true)
                    : NoteInline.LinkMark(id: UUID().uuidString, tail: ns.substring(with: NSRange(location: close.location + 1, length: close.length - 1)))
                linkURLs[mark.id] = html ? NoteInline.decodingEntities(span.destination ?? "") : NoteInline.unescapeDestination(span.destination ?? "")
                for i in span.content.location..<(span.content.location + span.content.length) where link[i] == nil {
                    link[i] = mark
                    order[i].append(.link)
                }
            case .image where marks:
                // An image with a web address: its text (alt) as a link to it, never loaded.
                let address = NoteInline.unescapeDestination(span.destination ?? "")
                guard span.content.length > 0, NoteLinks.isWebAddress(address), let close = span.markers.last, close.length > 1 else { continue }
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                let mark = NoteInline.LinkMark(id: UUID().uuidString, tail: ns.substring(with: NSRange(location: close.location + 1, length: close.length - 1)), image: true)
                linkURLs[mark.id] = address
                for i in span.content.location..<(span.content.location + span.content.length) where link[i] == nil {
                    link[i] = mark
                    order[i].append(.link)
                }
            case .entity where marks:
                // Shown as its character, the first of its letters standing for it; written back as written.
                guard span.content.length > 1 else { continue }
                for i in (span.content.location + 1)..<NSMaxRange(span.content) { hidden[i] = true }
                entities[span.content.location] = ns.substring(with: span.content)
            case .escape where marks:
                // The backslash is hidden; the character carries it (`.noteEscape`) and is written back with it.
                for marker in span.markers { for i in marker.location..<(marker.location + marker.length) { hidden[i] = true } }
                for i in span.content.location..<(span.content.location + span.content.length) { escaped[i] = true }
            case .entryLink:
                guard let id = span.entryID else { continue }
                links[span.range.location] = EntryLinks.Link(id: id, label: EntryLinks.unescape(ns.substring(with: span.content)), range: span.range)
            default:
                continue
            }
        }
        var pieces: [InlinePiece] = []
        var i = 0
        var runStart = -1
        var current = NoteInline.StyledRun(text: "")
        func style(at index: Int) -> NoteInline.StyledRun {
            NoteInline.StyledRun(text: "", bold: strong[index] != nil, italic: emphasis[index] != nil,
                                 strong: strong[index] ?? "**", emphasis: emphasis[index] ?? "*",
                                 emphasisOutside: strong[index] != nil && emphasis[index] != nil && outside[index],
                                 strike: strike[index], highlight: highlight[index], code: code[index],
                                 order: order[index].count > 1 ? order[index] : [], link: link[index], escaped: escaped[index],
                                 entity: entities[index], strikeMark: html?[index].strike ?? "~~", highlightMark: html?[index].highlight ?? "==",
                                 underline: html?[index].underline, lowered: html?[index].lowered,
                                 raised: html?[index].raised, keyboard: html?[index].keyboard)
        }
        func flush(to end: Int) {
            guard runStart >= 0, end > runStart else { runStart = -1; return }
            current.text = ns.substring(with: NSRange(location: runStart, length: end - runStart))
            if let entity = current.entity, let character = NoteInline.entityCharacter(entity) {
                current.text = String(repeating: character, count: current.text.utf16.count)
            }
            pieces.append(InlinePiece(run: current, start: runStart, linkURL: current.link.flatMap { linkURLs[$0.id] }))
            runStart = -1
        }
        while i < length {
            if let link = links[i] {
                flush(to: i)
                var run = style(at: i)
                run.text = ns.substring(with: link.range)
                pieces.append(InlinePiece(run: run, link: link, start: i))
                i = link.range.location + link.range.length
                continue
            }
            if hidden[i] {
                flush(to: i)
                i += 1
                continue
            }
            let here = style(at: i)
            if runStart < 0 || here != current {
                flush(to: i)
                current = here
                runStart = i
            }
            i += 1
        }
        flush(to: length)
        return pieces
    }

    private static func inlineString(_ piece: InlinePiece, kind: NoteBlock.Kind) -> NSAttributedString {
        let run = piece.run
        var attributes = inlineAttributes(kind: kind, bold: run.bold, italic: run.italic)
        if let link = run.link {
            attributes[.noteLink] = linkValue(link)
            attributes[.noteLinkURL] = piece.linkURL ?? ""
        }
        if run.bold { attributes[.noteStrongMark] = run.strong }
        if run.italic { attributes[.noteEmphasisMark] = run.emphasis }
        if run.emphasisOutside { attributes[.noteEmphasisOutside] = true }
        if run.strike { attributes[.noteStrike] = true }
        if run.highlight { attributes[.noteHighlight] = true }
        if run.strike, run.strikeMark.hasPrefix("<") { attributes[.noteStrikeTag] = run.strikeMark }
        if run.highlight, run.highlightMark.hasPrefix("<") { attributes[.noteHighlightTag] = run.highlightMark }
        if let tag = run.underline { attributes[.noteUnderline] = tag }
        if let tag = run.lowered { attributes[.noteSubscript] = tag }
        if let tag = run.raised { attributes[.noteSuperscript] = tag }
        if let tag = run.keyboard { attributes[.noteKeyboard] = tag }
        if run.escaped { attributes[.noteEscape] = true }
        if let entity = run.entity { attributes[.noteEntity] = entity }
        if let code = run.code { attributes[.noteCode] = code }
        if !run.order.isEmpty { attributes[.noteMarkOrder] = String(run.order.map(\.rawValue)) }
        decorate(&attributes, kind: kind)
        if let link = piece.link { return entryLinkString(id: link.id, label: link.label, attributes: attributes) }
        return NSAttributedString(string: run.text, attributes: attributes)
    }

    // MARK: - Struck through, highlighted, code

    /// The keys of the marks a run was read with or given (`markdown(from:)` reads them back).
    static let markKeys: [NSAttributedString.Key] = [.noteStrongMark, .noteEmphasisMark, .noteEmphasisOutside, .noteStrike, .noteHighlight, .noteCode, .noteMarkOrder,
                                                     .noteStrikeTag, .noteHighlightTag, .noteUnderline, .noteSubscript, .noteSuperscript, .noteKeyboard]

    /// The look of a run from its marks: a monospaced font for code and math (bold and italic kept), a line through
    /// struck text, the code tint or the highlight behind; a footnote reference raised and smaller, a footnote's
    /// definition smaller. Other runs lose these (an older code run's background included).
    static func decorate(_ attributes: inout [NSAttributedString.Key: Any], kind: NoteBlock.Kind) {
        let font = attributes[.font] as? PlatformFont
        let bold = font.map(isBold) ?? false, italic = font.map(isItalic) ?? false
        let isCode = attributes[.noteCode] != nil
        let isMath = attributes[.noteMath] != nil && kind != .code
        let isReference = (attributes[.noteFootnote] as? String)?.hasPrefix("ref:") == true
        // `<kbd>`: a key, monospaced on its own tint; raw HTML tags monospaced (dimmed by `colorTags`).
        let isKey = attributes[.noteKeyboard] != nil && kind != .code
        let isTag = attributes[.noteHTML] as? String == "tag" && kind != .code
        let isSuper = attributes[.noteSuperscript] != nil, isSub = attributes[.noteSubscript] != nil
        var raised: CGFloat?
        if attributes[.attachment] == nil, font != nil || isCode || isMath || isKey || isTag {
            var newFont = self.font(kind: kind, bold: bold, italic: italic, code: isCode || isMath || isKey || isTag)
            if attributes[.noteFootnoteLine] != nil { newFont = scaled(newFont, by: 0.86) }
            if isReference {
                raised = (newFont.pointSize * 0.36).rounded()
                newFont = scaled(newFont, by: 0.72)
            }
            if kind != .code, isSuper || isSub {
                // `<sup>` raised, `<sub>` lowered, both smaller.
                let size = newFont.pointSize
                raised = (raised ?? 0) + (isSuper ? (size * 0.36).rounded() : -(size * 0.18).rounded())
                newFont = scaled(newFont, by: 0.74)
            }
            if isKey { newFont = scaled(newFont, by: 0.94) }
            attributes[.font] = newFont
        }
        attributes[.baselineOffset] = raised
        attributes[.strikethroughStyle] = attributes[.noteStrike] != nil ? NSUnderlineStyle.single.rawValue : nil
        if attributes[.noteUnderline] != nil, kind != .code {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        } else if attributes[.noteLink] == nil, attributes[.noteLinkURL] == nil {
            attributes[.underlineStyle] = nil
        }
        if attributes[.noteHighlight] != nil {
            attributes[.backgroundColor] = highlightBackground
        } else if isKey {
            attributes[.backgroundColor] = keyboardBackground
        } else if isCode || isMath, kind != .code {
            attributes[.backgroundColor] = inlineCodeBackground
        } else {
            attributes[.backgroundColor] = nil
        }
    }

    /// `font` at `factor` of its size, its traits kept.
    static func scaled(_ font: PlatformFont, by factor: CGFloat) -> PlatformFont {
        #if os(macOS)
        NSFont(descriptor: font.fontDescriptor, size: font.pointSize * factor) ?? font
        #else
        UIFont(descriptor: font.fontDescriptor, size: font.pointSize * factor)
        #endif
    }

    /// `decorate` over a range of a text (a paragraph given another kind; marks put on or taken off).
    static func decorate(_ text: NSMutableAttributedString, range: NSRange, kind: NoteBlock.Kind) {
        guard range.length > 0 else { return }
        var changes: [(NSRange, [NSAttributedString.Key: Any])] = []
        text.enumerateAttributes(in: range, options: []) { attributes, run, _ in
            guard attributes[.attachment] == nil || attributes[.noteEntryLink] != nil else { return }
            var new = attributes
            decorate(&new, kind: kind)
            changes.append((run, new))
        }
        for (run, attributes) in changes { text.setAttributes(attributes, range: run) }
    }

    /// Attributes without the marks of bold, italic, struck through, highlighted and code: plain text of `kind`.
    static func withoutMarks(_ attributes: [NSAttributedString.Key: Any], kind: NoteBlock.Kind) -> [NSAttributedString.Key: Any] {
        var result = attributes
        for key in markKeys { result[key] = nil }
        result[.font] = font(kind: kind, bold: false, italic: false)
        decorate(&result, kind: kind)
        return result
    }

    /// The tint behind highlighted text: yellow, light enough to read the text on it in light and dark.
    static var highlightBackground: PlatformColor {
        #if os(macOS)
        NSColor(name: "PorridgeHighlight") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.62, green: 0.50, blue: 0.05, alpha: 0.55) : NSColor(srgbRed: 1, green: 0.86, blue: 0.25, alpha: 0.55)
        }
        #else
        UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.62, green: 0.50, blue: 0.05, alpha: 0.55) : UIColor(red: 1, green: 0.86, blue: 0.25, alpha: 0.55) }
        #endif
    }

    /// The tint behind a `<kbd>` key: a touch stronger than inline code's.
    static var keyboardBackground: PlatformColor {
        #if os(macOS)
        NSColor(name: "PorridgeKeyboard") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.2) : NSColor(white: 0, alpha: 0.1)
        }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.2) : UIColor(white: 0, alpha: 0.1) }
        #endif
    }

    /// The thin frame around a `<kbd>` key (`NoteLayoutFragment` draws it, rounded, over its tint).
    static var keyboardBorder: PlatformColor {
        #if os(macOS)
        NSColor(name: "PorridgeKeyboardBorder") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.35) : NSColor(white: 0, alpha: 0.28)
        }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.35) : UIColor(white: 0, alpha: 0.28) }
        #endif
    }

    /// The tint behind inline code (a touch apart from the text around it).
    static var inlineCodeBackground: PlatformColor {
        #if os(macOS)
        NSColor(name: "PorridgeInlineCode") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 0, alpha: 0.06)
        }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.06) }
        #endif
    }

    // MARK: - Attributed → Markdown

    /// - Parameter openEnded: the text is cut off at the cursor: bold or italic running at its end is not closed,
    ///   so the length of the result is the place of the cursor in the Markdown of the whole text.
    static func markdown(from attributed: NSAttributedString, openEnded: Bool = false) -> String {
        let string = attributed.string as NSString
        var lines: [String] = []
        var counters: [Int: Int] = [:]
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            var content = range
            if string.character(at: range.location + range.length - 1) == 0x0A { content.length -= 1 }
            let (kind, indent) = paragraphKind(in: attributed, at: range.location)
            let isLast = range.location + range.length >= string.length
            if let blockLines = blockLines(in: attributed, content: content, closes: !(openEnded && isLast)) {
                // A table, image or divider: its source, and any text typed beside it on lines of their own.
                _ = next(counters: &counters, kind: .paragraph, indent: 0)
                lines.append(contentsOf: blockLines)
                location = range.location + range.length
                continue
            }
            let marker = markerLength(in: attributed, paragraph: range)
            let text = NSRange(location: content.location + marker, length: max(0, content.length - marker))
            let first = attributed.attributes(at: range.location, effectiveRange: nil)
            let callout = kind == .quote ? first[.noteCallout] as? String : nil
            let body = kind == .code
                ? codeText(attributed, range: text)
                : inlineMarkdown(attributed, range: text, kind: kind, closes: !(openEnded && isLast), boldByKind: callout != nil)
            let mark = listMark(of: first)
            let block = NoteBlock(kind: kind, indent: indent, text: body, marker: mark.marker, start: mark.start, indentWidths: mark.widths)
            if kind == .paragraph, let continuation = continuation(of: first) {
                // A line of a list item: its whitespace as written; it does not end its list's numbering.
                lines.append(continuation.space + body)
            } else if let callout {
                lines.append(block.mark(number: 0) + callout + body)
            } else {
                let number = next(counters: &counters, kind: block.countingKind, indent: indent, start: mark.start)
                lines.append(block.mark(number: number) + block.text)
                if kind.headingLevel > 0, let underline = first[.noteSetext] as? String, !(openEnded && isLast) {
                    // A Setext heading: its text, then its underline (a line of a heading of several: only its text).
                    lines[lines.count - 1] = body
                    if !underline.isEmpty { lines.append(underline) }
                } else if kind.headingLevel > 0, first[.noteSetext] != nil {
                    lines[lines.count - 1] = body
                }
            }
            location = range.location + range.length
        }
        // A text that ends with a newline has one more, empty, paragraph (no characters, so no kind).
        if string.length == 0 || string.character(at: string.length - 1) == 0x0A { lines.append("") }
        return lines.joined(separator: "\n")
    }

    /// The Markdown lines of a paragraph that holds blocks (nil when it has none): each block's source, and the
    /// text before or after it as plain lines.
    static func blockLines(in attributed: NSAttributedString, content: NSRange, closes: Bool = true) -> [String]? {
        guard content.length > 0 else { return nil }
        var hasBlock = false
        attributed.enumerateAttribute(.noteRawBlock, in: content, options: []) { value, _, stop in
            if value is String { hasBlock = true; stop.pointee = true }
        }
        guard hasBlock else { return nil }
        var lines: [String] = []
        attributed.enumerateAttribute(.noteRawBlock, in: content, options: []) { value, range, _ in
            if let source = value as? String {
                // Two equal blocks side by side are one run: one source per character.
                for _ in 0..<range.length { lines.append(source) }
            } else {
                let text = inlineMarkdown(attributed, range: range, kind: .paragraph, closes: closes)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(text) }
            }
        }
        return lines
    }

    /// The text of a code line as typed (no marks; attachments left out).
    static func codeText(_ attributed: NSAttributedString, range: NSRange) -> String {
        var out = ""
        attributed.enumerateAttribute(.attachment, in: range, options: []) { value, runRange, _ in
            if value is EntryLinkAttachment {
                for offset in 0..<runRange.length { out += entryLinkMarkdown(in: attributed, at: runRange.location + offset) ?? "" }
            }
            guard value == nil else { return }
            out += (attributed.string as NSString).substring(with: runRange)
        }
        return out
    }

    /// Kind and indent of the paragraph that starts at `location`.
    static func paragraphKind(in attributed: NSAttributedString, at location: Int) -> (NoteBlock.Kind, Int) {
        guard location < attributed.length else { return (.paragraph, 0) }
        return kind(of: attributed.attributes(at: location, effectiveRange: nil))
    }

    /// A list item's or quote's mark as written (`NoteBlock.marker`), a numbered list's start (`NoteBlock.start`) and a
    /// list item's whitespace per level as written (`NoteBlock.indentWidths`).
    typealias ListMark = (marker: String?, start: Int?, widths: [String])

    /// A paragraph's mark as it was written (`.noteMarker`) and its list's start (`.noteListStart`).
    static func listMark(in attributed: NSAttributedString, at location: Int) -> ListMark {
        guard location < attributed.length else { return (nil, nil, []) }
        return listMark(of: attributed.attributes(at: location, effectiveRange: nil))
    }

    static func listMark(of attributes: [NSAttributedString.Key: Any]) -> ListMark {
        let widths = (attributes[.noteIndentWidths] as? String).map { $0.components(separatedBy: "|") } ?? []
        return (attributes[.noteMarker] as? String, attributes[.noteListStart] as? Int, widths)
    }

    static func kind(of attributes: [NSAttributedString.Key: Any]) -> (NoteBlock.Kind, Int) {
        let indent = attributes[.noteIndent] as? Int ?? 0
        switch attributes[.noteBlock] as? String {
        case "h1": return (.heading(1), 0)
        case "h2": return (.heading(2), 0)
        case "h3": return (.heading(3), 0)
        case "h4": return (.heading(4), 0)
        case "h5": return (.heading(5), 0)
        case "h6": return (.heading(6), 0)
        case "quote": return (.quote, 0)
        case "bullet": return (.bullet, indent)
        case "numbered": return (.numbered, indent)
        case "checklist": return (.checklist(checked: attributes[.noteChecked] as? Bool ?? false), indent)
        case "code": return (.code, 0)
        default: return (.paragraph, 0)
        }
    }

    /// The text of a paragraph with `**` and `*` (or the `__`/`_` it was read with) around bold and italic runs
    /// (`NoteInline.markdown`). In a heading, whose letters are all bold, only runs read from marks are bold.
    /// - Parameter boldByKind: the line's letters are bold by its look (a callout's title), not by marks.
    static func inlineMarkdown(_ attributed: NSAttributedString, range: NSRange, kind: NoteBlock.Kind, closes: Bool = true,
                               boldByKind: Bool = false) -> String {
        var runs: [NoteInline.StyledRun] = []
        let heading = kind.headingLevel > 0 || boldByKind
        attributed.enumerateAttributes(in: range, options: []) { attributes, runRange, _ in
            let isLink = attributes[.noteEntryLink] != nil
            guard attributes[.attachment] == nil || isLink else { return }
            let text = isLink
                ? (0..<runRange.length).compactMap { entryLinkMarkdown(in: attributed, at: runRange.location + $0) }.joined()
                : (attributed.string as NSString).substring(with: runRange)
            let font = attributes[.font] as? PlatformFont
            let strongMark = attributes[.noteStrongMark] as? String
            let bold = (font.map(isBold) ?? false) && (!heading || strongMark != nil)
            let order = (attributes[.noteMarkOrder] as? String).map { $0.compactMap(NoteInline.Trait.init(rawValue:)) } ?? []
            let link = isLink ? nil : (attributes[.noteLink] as? String).flatMap(linkMark(from:))
            let emphasisMark = attributes[.noteEmphasisMark] as? String
            func tag(_ key: NSAttributedString.Key) -> String? { isLink ? nil : (attributes[key] as? String).flatMap { $0.hasPrefix("<") ? $0 : nil } }
            runs.append(NoteInline.StyledRun(
                text: text, bold: bold, italic: font.map(isItalic) ?? false,
                strong: strongMark == "__" || strongMark?.hasPrefix("<") == true ? strongMark! : "**",
                emphasis: emphasisMark == "_" || emphasisMark?.hasPrefix("<") == true ? emphasisMark! : "*",
                emphasisOutside: attributes[.noteEmphasisOutside] as? Bool ?? false,
                strike: attributes[.noteStrike] != nil,
                highlight: attributes[.noteHighlight] != nil,
                code: isLink ? nil : (attributes[.noteCode] as? String).map { $0.isEmpty ? "`" : $0 },
                order: order,
                link: link,
                escaped: !isLink && attributes[.noteEscape] != nil,
                entity: isLink ? nil : attributes[.noteEntity] as? String,
                strikeMark: tag(.noteStrikeTag) ?? "~~",
                highlightMark: tag(.noteHighlightTag) ?? "==",
                underline: tag(.noteUnderline),
                lowered: tag(.noteSubscript),
                raised: tag(.noteSuperscript),
                keyboard: tag(.noteKeyboard)
            ))
        }
        return NoteInline.markdown(runs, closes: closes)
    }

    // MARK: - Attributes

    /// - Parameters:
    ///   - marker: the mark as it was written (`NoteBlock.marker`), kept on bullets, numbered items and quotes.
    ///   - start: a numbered item's list start (`NoteBlock.start`).
    ///   - widths: a list item's whitespace per level as written (`NoteBlock.indentWidths`).
    static func paragraphAttributes(kind: NoteBlock.Kind, indent: Int, marker: String? = nil, start: Int? = nil,
                                    widths: [String] = []) -> [NSAttributedString.Key: Any] {
        let numberedChecklist = NoteBlock.isNumberedChecklist(kind, marker: marker)
        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraphStyle(kind: kind, indent: indent, numbered: numberedChecklist)]
        if kind.isList, !widths.isEmpty { attributes[.noteIndentWidths] = widths.joined(separator: "|") }
        if let marker = NoteBlock.written(kind, marker: marker) { attributes[.noteMarker] = marker }
        if kind == .numbered || numberedChecklist, let start, start != 1 { attributes[.noteListStart] = start }
        switch kind {
        case .heading(let level): attributes[.noteBlock] = "h\(level)"
        case .quote: attributes[.noteBlock] = "quote"
        case .bullet: attributes[.noteBlock] = "bullet"
        case .numbered: attributes[.noteBlock] = "numbered"
        case .checklist: attributes[.noteBlock] = "checklist"
        case .code: attributes[.noteBlock] = "code"
        case .paragraph: break
        }
        if kind.isList { attributes[.noteIndent] = indent }
        return attributes
    }

    /// The paragraph-level attributes a plain paragraph must not carry.
    static let blockKeys: [NSAttributedString.Key] = [.noteBlock, .noteIndent, .noteMarker, .noteListStart, .noteIndentWidths,
                                                      .noteContinuation, .noteSetext, .noteCallout, .noteCalloutKind, .noteCodeKind]

    /// The attributes of a whole paragraph (its kind, mark, look) found on its characters: kept on text put in for a
    /// part of it (a span formatted as typed, a line pasted).
    static func paragraphLevel(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        attributes.filter { blockKeys.contains($0.key) || $0.key == .paragraphStyle }
    }

    /// Where the marker of a list item at `indent` starts: a step per level, smaller ones from the fifth on, so eight
    /// levels leave room for the text on a phone.
    static func listHead(indent: Int) -> CGFloat {
        indentStep * CGFloat(min(indent, 4)) + indentStep * 0.6 * CGFloat(max(0, indent - 4))
    }

    /// - Parameter numbered: a checklist item of a numbered list (its number, then its box).
    static func paragraphStyle(kind: NoteBlock.Kind, indent: Int, numbered: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 4
        style.lineSpacing = 2
        switch kind {
        case .heading(let level): style.paragraphSpacingBefore = level > 3 ? 8 : 12
        case .bullet, .numbered:
            let head = listHead(indent: indent)
            style.firstLineHeadIndent = head
            style.headIndent = head + markerWidth
            style.tabStops = [NSTextTab(textAlignment: .left, location: head + markerWidth)]
            style.defaultTabInterval = markerWidth
        case .checklist:
            let head = listHead(indent: indent)
            style.firstLineHeadIndent = head
            style.headIndent = head + checkboxSize + checkboxGap
            if numbered {
                style.headIndent += markerWidth
                style.tabStops = [NSTextTab(textAlignment: .left, location: head + markerWidth)]
                style.defaultTabInterval = markerWidth
            }
        case .quote:
            style.firstLineHeadIndent = 14
            style.headIndent = 14
        case .code:
            style.paragraphSpacing = 0
            style.lineSpacing = 1
            style.firstLineHeadIndent = 10
            style.headIndent = 10
        case .paragraph: break
        }
        return style
    }

    /// Font and color of a run. Quotes and code get no `.backgroundColor`: their bar and tint are drawn per
    /// paragraph (`NoteLayoutFragment`), across the whole width and every line.
    static func inlineAttributes(kind: NoteBlock.Kind, bold: Bool, italic: Bool) -> [NSAttributedString.Key: Any] {
        [.font: font(kind: kind, bold: bold, italic: italic), .foregroundColor: textColor(kind: kind)]
    }

    /// The bar beside a quote.
    static var quoteBarColor: PlatformColor {
        #if os(macOS)
        .tertiaryLabelColor
        #else
        .tertiaryLabel
        #endif
    }

    /// The tint behind a code block.
    /// Opaque (light and dark), so the tints of two code lines may overlap by a point without a darker seam.
    static var codeBackground: PlatformColor {
        #if os(macOS)
        NSColor(name: "PorridgeCodeBackground") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.94, alpha: 1)
        }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1) : UIColor(white: 0.94, alpha: 1) }
        #endif
    }

    /// Quotes and the smallest heading (`######`) are secondary.
    static func textColor(kind: NoteBlock.Kind) -> PlatformColor {
        kind == .quote || kind == .heading(6) ? secondaryColor : primaryColor
    }

    static var primaryColor: PlatformColor {
        #if os(macOS)
        .labelColor
        #else
        .label
        #endif
    }

    static var secondaryColor: PlatformColor {
        #if os(macOS)
        .secondaryLabelColor
        #else
        .secondaryLabel
        #endif
    }

    static var tagColor: PlatformColor {
        #if os(macOS)
        NSColor(named: "AccentColor") ?? .controlAccentColor
        #else
        UIColor(named: "AccentColor") ?? .tintColor
        #endif
    }

    /// `#tags` in the accent color; links in the accent color, underlined (`colorLinks`); the rest in the color of the
    /// kind. `range` is the text after the marker. `pendingURLEnd`: where the cursor is while typing, a bare address
    /// ending there is not a link yet (it is once a space or Return follows, or the paragraph is set again).
    static func colorTags(in text: NSMutableAttributedString, range: NSRange, kind: NoteBlock.Kind, pendingURLEnd: Int? = nil) {
        guard range.length > 0 else { return }
        let line = (text.string as NSString).substring(with: range)
        // The fences of a code block ("```") and of a math block ("$$") are dimmed: they frame it, they are not part of it.
        let trimmed = line.trimmingCharacters(in: .newlines)
        let isFence = kind == .code && (NoteRichText.isFence(trimmed) || NoteRichText.isMathFence(trimmed))
        // A footnote's definition (`[^1]: …`) and a reference link's (`[a]: url`): its line in the secondary color.
        let definition = kind == .paragraph ? footnoteDefinition(in: line) : nil
        let reference = kind == .paragraph && definition == nil && line.contains("]:") ? NoteInline.referenceDefinition(in: line.trimmingCharacters(in: .newlines)) : nil
        // An HTML block's lines: dimmed, as source.
        let isHTMLBlock = kind == .code && text.attribute(.noteCodeKind, at: range.location, effectiveRange: nil) as? String == "html"
        var color = isFence || isHTMLBlock || definition != nil || reference != nil ? secondaryColor : textColor(kind: kind)
        if kind == .quote, let callout = text.attribute(.noteCallout, at: range.location, effectiveRange: nil) as? String,
           let header = calloutHeader(callout) {
            // A callout's title in its color.
            color = calloutColor(header.kind)
        }
        text.addAttribute(.foregroundColor, value: color, range: range)
        // In code a "#" is no tag (`NoteText.tags` skips fenced blocks too).
        guard kind != .code else { return }
        dimHardBreak(in: text, range: range, line: line, kind: kind)
        for tag in NoteText.tagRanges(in: line) {
            let location = range.location + tag.location
            // Inside inline code a "#" is text too.
            if text.attribute(.noteCode, at: location, effectiveRange: nil) != nil { continue }
            text.addAttribute(.foregroundColor, value: tagColor, range: NSRange(location: location, length: tag.length))
        }
        colorLinks(in: text, range: range, line: line, pendingURLEnd: pendingURLEnd)
        styleFootnotesAndMath(in: text, range: range, line: line, kind: kind, definition: definition, reference: reference != nil)
    }

    /// A hard line break's backslash at a line's end (`text\`) dimmed; two spaces at its end are a break too (not seen).
    /// Never in headings, where it is text.
    static func dimHardBreak(in text: NSMutableAttributedString, range: NSRange, line: String, kind: NoteBlock.Kind) {
        guard kind.headingLevel == 0, line.hasSuffix("\\") || line.hasSuffix("\\\n") else { return }
        var end = NSMaxRange(range)
        if (text.string as NSString).character(at: end - 1) == 0x0A { end -= 1 }
        let last = end - 1
        guard last >= range.location, (text.string as NSString).character(at: last) == 0x5C else { return }
        let attributes = text.attributes(at: last, effectiveRange: nil)
        guard attributes[.noteEscape] == nil, attributes[.noteCode] == nil, attributes[.noteLink] == nil, attributes[.noteMath] == nil else { return }
        text.addAttribute(.foregroundColor, value: secondaryColor, range: NSRange(location: last, length: 1))
    }

    // MARK: - Footnotes and math

    private static let footnoteDefinitionPattern = try! NSRegularExpression(pattern: #"^ {0,3}\[\^([^\]\s\[]+)\]:"#)

    /// The mark of a footnote's definition at the start of a line (`[^1]:`) and its label.
    static func footnoteDefinition(in line: String) -> (mark: NSRange, label: String)? {
        guard line.contains("[^"), let match = footnoteDefinitionPattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return nil }
        return (match.range, (line as NSString).substring(with: match.range(at: 1)))
    }

    /// Footnote references (`[^1]`) raised, smaller and in the accent color; the line of a footnote's definition smaller,
    /// its mark in the accent color; math (`$x$`, `$$x$$`) monospaced on a tint, its dollar signs dimmed. Their text stays
    /// as typed: only looks (`.noteFootnote`, `.noteFootnoteLine`, `.noteMath` and `decorate`), set again whenever the
    /// paragraph is; never in code, a link's address or with escaped dollar signs.
    static func styleFootnotesAndMath(in text: NSMutableAttributedString, range: NSRange, line: String, kind: NoteBlock.Kind,
                                      definition: (mark: NSRange, label: String)?, reference: Bool = false) {
        var touched: [NSRange] = []
        text.enumerateAttributes(in: range, options: []) { attributes, run, _ in
            if attributes[.noteFootnote] != nil || attributes[.noteFootnoteLine] != nil || attributes[.noteMath] != nil || attributes[.noteHTML] != nil { touched.append(run) }
        }
        for run in touched {
            for key in [NSAttributedString.Key.noteFootnote, .noteFootnoteLine, .noteMath, .noteHTML] { text.removeAttribute(key, range: run) }
        }
        func holds(_ found: NSRange, _ keys: [NSAttributedString.Key]) -> Bool {
            var result = false
            text.enumerateAttributes(in: found, options: []) { attributes, _, stop in
                if keys.contains(where: { attributes[$0] != nil }) { result = true; stop.pointee = true }
            }
            return result
        }
        if line.contains("[^") || line.contains("$") || line.contains("<") {
            for span in NoteInline.spans(in: line) where span.kind == .footnote || span.kind == .math || span.kind == .html {
                let found = NSRange(location: range.location + span.range.location, length: span.range.length)
                guard NSMaxRange(found) <= NSMaxRange(range), !holds(found, [.noteCode, .attachment]) else { continue }
                if span.kind == .html {
                    // Raw HTML (a tag, `<br>`, a comment) as typed, dimmed; a tag monospaced. Not where the text shows
                    // an entity or an escaped character (`&lt;b&gt;`, `\<b>`).
                    if holds(found, [.noteEntity, .noteEscape, .noteLink]) { continue }
                    text.addAttributes([.noteHTML: span.destination ?? "tag", .foregroundColor: secondaryColor], range: found)
                } else if span.kind == .footnote {
                    if let definition, span.range.location == definition.mark.location { continue }
                    text.addAttributes([.noteFootnote: "ref:" + (span.destination ?? ""), .foregroundColor: tagColor], range: found)
                } else {
                    let markers = span.markers.map { NSRange(location: range.location + $0.location, length: $0.length) }
                    if markers.contains(where: { holds($0, [.noteEscape]) }) { continue }
                    text.addAttribute(.noteMath, value: true, range: found)
                    for marker in markers { text.addAttribute(.foregroundColor, value: secondaryColor, range: marker) }
                }
                touched.append(found)
            }
        }
        if reference {
            // A reference link's definition looks like a footnote's: smaller, secondary.
            var body = range
            if body.length > 0, (text.string as NSString).character(at: NSMaxRange(body) - 1) == 0x0A { body.length -= 1 }
            text.addAttribute(.noteFootnoteLine, value: true, range: body)
            touched.append(body)
        }
        if let definition {
            var body = range
            if body.length > 0, (text.string as NSString).character(at: NSMaxRange(body) - 1) == 0x0A { body.length -= 1 }
            text.addAttribute(.noteFootnoteLine, value: true, range: body)
            let mark = NSRange(location: range.location + definition.mark.location, length: definition.mark.length)
            text.addAttributes([.noteFootnote: "def:" + definition.label, .foregroundColor: tagColor], range: mark)
            touched.append(body)
        }
        for run in touched { decorate(text, range: run, kind: kind) }
    }

    // MARK: - Syntax colors of code blocks

    /// Syntax colors (`CodeHighlight`) for the fenced code blocks of `text` whose fence names a language: all of them,
    /// or only the block around `location` (a line of it typed). Blocks over `CodeHighlight.maxLength` and blocks
    /// without a known language keep the code's own color. Fences pair within each run of code lines.
    static func highlightCode(in text: NSMutableAttributedString, at location: Int? = nil) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        func isCode(_ paragraph: NSRange) -> Bool {
            paragraph.length > 0 && paragraph.location < string.length
                && text.attribute(.noteBlock, at: paragraph.location, effectiveRange: nil) as? String == "code"
        }
        func paragraph(at index: Int) -> NSRange { string.paragraphRange(for: NSRange(location: min(index, string.length), length: 0)) }
        var from = 0, to = string.length
        if let location {
            let here = paragraph(at: location)
            guard isCode(here) else { return }
            from = here.location
            while from > 0, case let above = paragraph(at: from - 1), isCode(above) { from = above.location }
            to = NSMaxRange(here)
            while to < string.length, case let below = paragraph(at: to), isCode(below) { to = NSMaxRange(below) }
        }
        var open: (language: CodeHighlight.Language?, start: Int, fence: Int)?
        func finish(at end: Int, closing: Int) {
            guard let block = open else { return }
            open = nil
            if let location, location < block.fence || location >= closing { return }
            var code = NSRange(location: block.start, length: max(0, end - block.start))
            if code.length > 0, string.character(at: NSMaxRange(code) - 1) == 0x0A { code.length -= 1 }
            guard code.length > 0 else { return }
            text.addAttribute(.foregroundColor, value: textColor(kind: .code), range: code)
            guard let language = block.language, code.length <= CodeHighlight.maxLength else { return }
            CodeHighlight.apply(CodeHighlight.spans(in: string.substring(with: code), language: language), to: text, offset: code.location)
        }
        var index = from
        while index < to {
            let current = paragraph(at: index)
            let next = NSMaxRange(current)
            guard next > index else { break }
            if isCode(current) {
                var content = current
                if string.character(at: NSMaxRange(content) - 1) == 0x0A { content.length -= 1 }
                let line = string.substring(with: content)
                if NoteRichText.isFence(line) {
                    if open != nil {
                        finish(at: current.location, closing: next)
                    } else {
                        let info = String(line.drop { $0 == " " }.drop { $0 == "`" })
                        open = (CodeHighlight.language(of: info), next, current.location)
                    }
                }
            } else if open != nil {
                // A block without its closing fence ends with its run of code lines.
                finish(at: current.location, closing: current.location)
            }
            index = next
        }
        finish(at: to, closing: to + 1)
    }

    // MARK: - Links

    /// The color of links: the accent, as tags, but underlined.
    static var linkColor: PlatformColor { tagColor }

    /// `.noteLink`'s value: the link's identity and what follows its text as written.
    /// An image (`![alt](https://…)`) has a "!" in front of its identity.
    /// An HTML link (`<a href>`) has a "<" in front of its identity, its tail is its opening tag.
    static func linkValue(_ link: NoteInline.LinkMark) -> String { (link.image ? "!" : link.html ? "<" : "") + link.id + "|" + link.tail }

    static func linkMark(from value: String) -> NoteInline.LinkMark? {
        guard let bar = value.firstIndex(of: "|") else { return nil }
        let id = value[..<bar]
        return NoteInline.LinkMark(id: String(id.hasPrefix("!") || id.hasPrefix("<") ? id.dropFirst() : id), tail: String(value[value.index(after: bar)...]),
                                   image: id.hasPrefix("!"), html: id.hasPrefix("<"))
    }

    /// A new link's `.noteLink` value for `url` (a link put in or edited).
    static func newLinkValue(url: String) -> String {
        linkValue(NoteInline.LinkMark(id: UUID().uuidString, tail: "(" + NoteInline.linkDestination(url) + ")"))
    }

    /// Links in `range`: the text of `[text](url)` links (`.noteLink`), `<url>` autolinks and bare addresses
    /// (`https://`, `http://`, `www.`, `mailto:`) in the link color, underlined, with the address to open
    /// (`.noteLinkURL`). Autolinks and bare addresses keep their text as typed; never in code or a link of its own.
    static func colorLinks(in text: NSMutableAttributedString, range: NSRange, line: String, pendingURLEnd: Int? = nil) {
        var linked: [NSRange] = [], stale: [NSRange] = []
        text.enumerateAttributes(in: range, options: []) { attributes, run, _ in
            if attributes[.noteLink] != nil {
                linked.append(run)
            } else if attributes[.noteLinkURL] != nil {
                stale.append(run)
            }
        }
        for run in stale {
            text.removeAttribute(.noteLinkURL, range: run)
            if text.attribute(.noteUnderline, at: run.location, effectiveRange: nil) == nil { text.removeAttribute(.underlineStyle, range: run) }
        }
        for run in linked {
            text.addAttributes([.foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue], range: run)
        }
        guard line.contains("<") || line.contains(":") || line.range(of: "www.", options: .caseInsensitive) != nil else { return }
        for span in NoteInline.spans(in: line) where span.kind == .bareURL || span.kind == .autolink {
            let found = NSRange(location: range.location + span.range.location, length: span.range.length)
            guard NSMaxRange(found) <= NSMaxRange(range) else { continue }
            if span.kind == .bareURL, let pendingURLEnd, NSMaxRange(found) == pendingURLEnd { continue }
            var inside = false
            text.enumerateAttributes(in: found, options: []) { attributes, _, stop in
                if attributes[.noteLink] != nil || attributes[.noteCode] != nil || attributes[.attachment] != nil || attributes[.noteEscape] != nil {
                    inside = true
                    stop.pointee = true
                }
            }
            if inside { continue }
            var address = span.destination ?? ""
            if span.kind == .autolink, !address.contains(":") { address = "mailto:" + address }
            text.addAttributes([.foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .noteLinkURL: address], range: found)
        }
    }

    // MARK: Fonts

    static func baseFont(kind: NoteBlock.Kind) -> PlatformFont {
        switch kind {
        case .heading(1): PlatformFont.preferredFont(forTextStyle: .title1)
        case .heading(2): PlatformFont.preferredFont(forTextStyle: .title2)
        case .heading(3): PlatformFont.preferredFont(forTextStyle: .title3)
        // Below a Subheading the sizes step down to the body's and under it; all headings are bold (`font`), the
        // smallest also secondary (`textColor`), so each stays apart from body text.
        case .heading(4): PlatformFont.preferredFont(forTextStyle: .headline)
        case .heading(5): PlatformFont.preferredFont(forTextStyle: .subheadline)
        case .heading: PlatformFont.preferredFont(forTextStyle: .footnote)
        case .code: PlatformFont.monospacedSystemFont(ofSize: PlatformFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        default: PlatformFont.preferredFont(forTextStyle: .body)
        }
    }

    /// - Parameter code: inline code: monospaced at the size of the text around it.
    static func font(kind: NoteBlock.Kind, bold: Bool, italic: Bool, code: Bool = false) -> PlatformFont {
        if kind == .code { return baseFont(kind: .code) }
        var heading = false
        if case .heading = kind { heading = true }
        let base = baseFont(kind: kind)
        if code {
            let mono = PlatformFont.monospacedSystemFont(ofSize: base.pointSize * 0.94, weight: .regular)
            return withTraits(mono, bold: bold || heading, italic: italic)
        }
        return withTraits(base, bold: bold || heading, italic: italic)
    }

    static func withTraits(_ font: PlatformFont, bold: Bool, italic: Bool) -> PlatformFont {
        #if os(macOS)
        var result = font
        let manager = NSFontManager.shared
        result = manager.convert(result, toNotHaveTrait: [.boldFontMask, .italicFontMask])
        if bold { result = manager.convert(result, toHaveTrait: .boldFontMask) }
        if italic { result = manager.convert(result, toHaveTrait: .italicFontMask) }
        return result
        #else
        var traits = font.fontDescriptor.symbolicTraits
        traits.remove([.traitBold, .traitItalic])
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #endif
    }

    static func isBold(_ font: PlatformFont) -> Bool {
        #if os(macOS)
        font.fontDescriptor.symbolicTraits.contains(.bold)
        #else
        font.fontDescriptor.symbolicTraits.contains(.traitBold)
        #endif
    }

    static func isItalic(_ font: PlatformFont) -> Bool {
        #if os(macOS)
        font.fontDescriptor.symbolicTraits.contains(.italic)
        #else
        font.fontDescriptor.symbolicTraits.contains(.traitItalic)
        #endif
    }

    // MARK: Picture symbol

    /// The picture symbol in front of an image with a web address (an attachment: never written back).
    static func imageSymbol(attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let font = baseFont(kind: .paragraph)
        let size = (font.pointSize * 0.95).rounded()
        let attachment = NSTextAttachment()
        #if os(macOS)
        let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.85, weight: .regular).applying(.init(paletteColors: [linkColor]))
        attachment.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "Image")?.withSymbolConfiguration(configuration)
        #else
        let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.85, weight: .regular)
        attachment.image = UIImage(systemName: "photo", withConfiguration: configuration)?.withTintColor(linkColor, renderingMode: .alwaysOriginal)
        #endif
        let imageSize = attachment.image?.size ?? CGSize(width: size, height: size)
        attachment.bounds = CGRect(x: 0, y: -2, width: imageSize.width + 4, height: imageSize.height)
        let result = NSMutableAttributedString(attachment: attachment)
        var all = attributes
        all[.noteImageSymbol] = true
        all.removeValue(forKey: .attachment)
        result.addAttributes(all, range: NSRange(location: 0, length: result.length))
        return result
    }

    // MARK: Checkbox

    static func checkbox(checked: Bool) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = checkboxImage(checked: checked)
        // Sits on the baseline of the body text, a touch below so it centers on the x-height.
        // The image has the gap after the box built in: a kern on an attachment is ignored by TextKit 2.
        attachment.bounds = CGRect(x: 0, y: -3 * checkboxSize / 18, width: checkboxSize + checkboxGap, height: checkboxSize)
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes([
            .noteChecked: checked,
            .font: baseFont(kind: .paragraph),
        ], range: NSRange(location: 0, length: result.length))
        return result
    }

    static func checkboxImage(checked: Bool) -> PlatformImage? {
        let name = checked ? "checkmark.circle.fill" : "circle"
        #if os(macOS)
        // Two colors for the ticked box: its check white on the accent (one color for both layers hid the check).
        let configuration = NSImage.SymbolConfiguration(pointSize: checkboxSize - 2, weight: .regular)
            .applying(.init(paletteColors: checked ? [.white, tagColor] : [.secondaryLabelColor]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: checked ? "Checked" : "Not checked")?
            .withSymbolConfiguration(configuration) else { return nil }
        return NSImage(size: NSSize(width: checkboxSize + checkboxGap, height: checkboxSize), flipped: false) { _ in
            symbol.draw(in: NSRect(x: 0, y: 0, width: checkboxSize, height: checkboxSize))
            return true
        }
        #else
        let configuration = UIImage.SymbolConfiguration(pointSize: checkboxSize - 2, weight: .regular)
        let symbol = UIImage(systemName: name, withConfiguration: configuration)?
            .withTintColor(checked ? tagColor : .secondaryLabel, renderingMode: .alwaysOriginal)
        let asset = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: checkboxSize + checkboxGap, height: checkboxSize), format: UIGraphicsImageRendererFormat(for: traits))
            let image = renderer.image { _ in
                traits.performAsCurrent { symbol?.draw(in: CGRect(x: 0, y: 0, width: checkboxSize, height: checkboxSize)) }
            }
            asset.register(image, with: traits)
        }
        return asset.image(with: .current)
        #endif
    }
}
