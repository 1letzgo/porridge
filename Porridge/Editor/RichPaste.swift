import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
import UniformTypeIdentifiers
#endif

/// Pasting from other apps: what is on the pasteboard becomes the note's Markdown, so it stands there formatted
/// at once and nothing foreign (fonts, colors, sizes) gets into the note. Pure conversions; the text views read
/// the pasteboard (`Contents`) and put the result in through `NoteTextCoordinator.pasteMarkdown`.
///
/// Order: Porridge's own Markdown (its private type), plain text that already is Markdown, HTML (also inside a
/// web archive), RTF/RTFD. What none of them turns into Markdown is pasted as plain text.
enum RichPaste {
    /// Porridge's own copies carry their Markdown under this type too: pasted into a note it is taken as it is.
    static let markdownType = "de.letzgo.porridge.markdown"
    static let plainType = "public.utf8-plain-text"
    static let htmlType = "public.html"
    static let rtfType = "public.rtf"
    static let rtfdType = "com.apple.flat-rtfd"
    static let webArchiveTypes = ["com.apple.webarchive", "Apple Web Archive pasteboard type"]

    /// What the pasteboard holds, read once.
    struct Contents {
        var own: String?
        var plain: String?
        var html: String?
        var rtf: Data?
        var rtfd: Data?

        var isRich: Bool { html != nil || rtf != nil || rtfd != nil }
    }

    /// The Markdown to paste formatted; nil when the pasteboard holds nothing that converts (paste it as plain text).
    static func markdown(for contents: Contents) -> String? {
        if let own = contents.own, !own.isEmpty { return own }
        // Plain text that already is Markdown wins; beside rich text only with signs no browser writes as plain text.
        if let plain = contents.plain, looksLikeMarkdown(plain, strict: contents.isRich) { return plain }
        if let html = contents.html {
            let converted = markdown(fromHTML: html)
            if !converted.isEmpty { return converted }
        }
        for (data, type) in [(contents.rtf, NSAttributedString.DocumentType.rtf), (contents.rtfd, .rtfd)] {
            guard let data, let attributed = try? NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil) else { continue }
            let converted = markdown(from: attributed)
            if !converted.isEmpty { return converted }
        }
        return nil
    }

    // MARK: - Plain text that is Markdown

    private static func re(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    /// Signs plain text from a browser or a mail never has.
    private static let strongSigns = [
        re(#"^#{1,6}[ \t]+\S"#),
        re(#"^[ \t]*[-*+][ \t]+\[[ xX]\]([ \t]|$)"#),
        re(#"^[ \t]*```"#),
        re(#"\*\*[^*\s](?:[^*\n]*[^*\s])?\*\*"#),
        re(#"~~[^~\s](?:[^~\n]*[^~\s])?~~"#),
        re(#"(?<!!)\[[^\]\n]+\]\((?:https?|mailto|porridge):[^)\s]*\)"#),
    ]
    /// Signs that plain text of a list or a quote has as well.
    private static let weakSigns = [
        re(#"^[ \t]*[-*+][ \t]+\S"#),
        re(#"^[ \t]*\d{1,3}[.)][ \t]+\S"#),
        re(#"^>[ \t]?\S"#),
        re(#"(?<![*\w])\*[^*\s](?:[^*\n]*[^*\s])?\*(?![*\w])"#),
    ]

    /// Whether `text` is written in Markdown: headings, lists, checklists, marks, links, code, tables, images,
    /// dividers. `strict` (rich text beside it) asks for signs plain text of a web page has not.
    static func looksLikeMarkdown(_ text: String, strict: Bool = false) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if !EntryLinks.links(in: text).isEmpty { return true }
        if NoteRichText.scan(text).contains(where: { if case .block = $0 { true } else { false } }) { return true }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let signs = strict ? strongSigns : strongSigns + weakSigns
        return signs.contains { $0.firstMatch(in: text, range: whole) != nil }
    }

    // MARK: - Inline runs

    /// A piece of text with its marks, as HTML and attributed text both give it.
    struct Run: Equatable {
        var text: String
        var bold = false
        var italic = false
        var strike = false
        var code = false
        var link: String?
        var highlight = false
        /// `<u>`, `<sup>`, `<sub>`, `<kbd>`: Markdown has none of its own, the editor shows these HTML tags.
        var underline = false
        var raised = false
        var lowered = false
        var keyboard = false
    }

    /// Outer marks first: they open first and close last.
    private enum Mark: CaseIterable {
        case strike, highlight, underline, bold, italic, raised, lowered, keyboard, code

        var open: String {
            switch self {
            case .strike: "~~"
            case .highlight: "=="
            case .underline: "<u>"
            case .bold: "**"
            case .italic: "*"
            case .raised: "<sup>"
            case .lowered: "<sub>"
            case .keyboard: "<kbd>"
            case .code: "`"
            }
        }

        var close: String {
            switch self {
            case .underline: "</u>"
            case .raised: "</sup>"
            case .lowered: "</sub>"
            case .keyboard: "</kbd>"
            default: open
            }
        }
    }

    /// Runs as one line of Markdown: `**bold**`, `*italic*`, `~~struck~~`, `==marked==`, `` `code` ``, `[text](url)`, and
    /// `<u>`, `<sup>`, `<sub>`, `<kbd>` as the editor shows them. Marks open
    /// after leading and close before trailing whitespace; links group the runs that point to the same address.
    static func inlineMarkdown(_ runs: [Run], boldAllowed: Bool = true) -> String {
        var out = ""
        var index = 0
        while index < runs.count {
            let link = runs[index].link
            var end = index
            while end + 1 < runs.count, runs[end + 1].link == link { end += 1 }
            let group = Array(runs[index...end])
            if let link {
                let label = marked(group, boldAllowed: boldAllowed, escapeBrackets: true)
                let trimmed = label.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    out += label
                } else {
                    let lead = String(label.prefix { $0.isWhitespace })
                    let trail = String(label.reversed().prefix { $0.isWhitespace })
                    out += lead + "[" + trimmed + "](" + NoteInline.linkDestination(link) + ")" + trail
                }
            } else {
                out += marked(group, boldAllowed: boldAllowed, escapeBrackets: false)
            }
            index = end + 1
        }
        return out
    }

    private static func marked(_ runs: [Run], boldAllowed: Bool, escapeBrackets: Bool) -> String {
        var out = ""
        var open: [Mark] = []
        var pending = ""
        for run in runs {
            var text = run.text
            if escapeBrackets, !run.code {
                text = text.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            }
            let lead = String(text.prefix { $0.isWhitespace })
            let rest = text.dropFirst(lead.count)
            let trail = String(rest.reversed().prefix { $0.isWhitespace }.reversed())
            let core = String(rest.dropLast(trail.count))
            guard !core.isEmpty else { pending += text; continue }
            var want: Set<Mark> = []
            if run.strike { want.insert(.strike) }
            if run.highlight { want.insert(.highlight) }
            if run.bold, boldAllowed { want.insert(.bold) }
            if run.italic { want.insert(.italic) }
            if run.code { want.insert(.code) }
            if run.underline { want.insert(.underline) }
            if run.raised { want.insert(.raised) } else if run.lowered { want.insert(.lowered) }
            if run.keyboard, !run.code { want.insert(.keyboard) }
            // What ends is closed, with everything opened inside it.
            if let first = open.firstIndex(where: { !want.contains($0) }) {
                for mark in open[first...].reversed() { out += mark.close }
                open.removeSubrange(first...)
            }
            out += pending + lead
            pending = ""
            for mark in Mark.allCases where want.contains(mark) && !open.contains(mark) {
                out += mark.open
                open.append(mark)
            }
            out += core
            pending = trail
        }
        for mark in open.reversed() { out += mark.close }
        return out + pending
    }

    // MARK: - HTML → Markdown

    /// HTML (a web page, a mail, Google Docs, Word, Notion) as Markdown: bold, italic, struck through, links, code,
    /// lists (nested, numbered, checkboxes), headings (h1–h6), quotes, code blocks, dividers, data
    /// tables; fonts, colors, sizes, images and scripts are left out.
    static func markdown(fromHTML html: String) -> String {
        var converter = HTMLConverter()
        converter.run(html)
        return converter.result()
    }

    // MARK: - Attributed text → Markdown

    /// Rich text (RTF from Pages, TextEdit, Word, Notes) as Markdown: font traits for bold and italic, strikethrough,
    /// links, text lists (nested, numbered) and bullet characters, headings from the font size against the body
    /// text's, monospaced paragraphs as code. Fonts, colors and sizes themselves go.
    static func markdown(from attributed: NSAttributedString) -> String {
        let string = attributed.string as NSString
        let body = bodySize(of: attributed)
        var lines: [String] = []
        var counters: [Int: Int] = [:]
        var inCode = false
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            var content = range
            while content.length > 0, let last = UnicodeScalar(string.character(at: NSMaxRange(content) - 1)),
                  CharacterSet.newlines.contains(last) {
                content.length -= 1
            }
            let style = content.length > 0 ? attributed.attribute(.paragraphStyle, at: content.location, effectiveRange: nil) as? NSParagraphStyle : nil
            let lists = style?.textLists ?? []
            let text = string.substring(with: content)

            // A list item: the marker the text list put in front goes, the list gives the kind.
            var start = 0
            var kind: NoteBlock.Kind = .paragraph
            var indent = 0
            if let list = lists.last {
                start = markerLength(in: text, pattern: listMarker)
                let format = list.markerFormat.rawValue.lowercased()
                let ordered = ["decimal", "alpha", "roman", "octal", "hexadecimal"].contains { format.contains($0) }
                let marker = (text as NSString).substring(to: start)
                if marker.contains("☑") || marker.contains("✓") || marker.contains("✔") {
                    kind = .checklist(checked: true)
                } else if marker.contains("☐") || format.contains("box") || format.contains("check") {
                    kind = .checklist(checked: false)
                } else {
                    kind = ordered ? .numbered : .bullet
                }
                indent = min(NoteBlock.maxIndent, lists.count - 1)
            } else if case let length = markerLength(in: text, pattern: bulletCharacter), length > 0 {
                start = length
                let marker = (text as NSString).substring(to: length)
                if marker.contains("☑") || marker.contains("✓") || marker.contains("✔") {
                    kind = .checklist(checked: true)
                } else if marker.contains("☐") {
                    kind = .checklist(checked: false)
                } else {
                    kind = .bullet
                }
                indent = min(NoteBlock.maxIndent, marker.prefix { $0 == "\t" }.count)
            }
            let textRange = NSRange(location: content.location + start, length: content.length - start)
            let runs = runs(in: attributed, range: textRange)
            let visible = runs.filter { !$0.run.text.trimmingCharacters(in: .whitespaces).isEmpty }

            // Monospaced paragraphs are code, as typed.
            let isCode = !kind.isList && !visible.isEmpty && visible.allSatisfy(\.monospaced)
            if isCode != inCode {
                lines.append("```")
                inCode = isCode
            }
            if isCode {
                lines.append(runs.map(\.run.text).joined())
                continue
            }

            if !kind.isList, body > 0, !visible.isEmpty, text.count <= 200 {
                let size = visible.map(\.size).max() ?? body
                let ratio = size / body
                if ratio >= 1.5 { kind = .heading(1) } else if ratio >= 1.25 { kind = .heading(2) } else if ratio >= 1.1 { kind = .heading(3) }
            }
            let line = inlineMarkdown(runs.map(\.run), boldAllowed: kind.headingLevel == 0).trimmingCharacters(in: .whitespaces)
            if line.isEmpty && !kind.isList {
                if let last = lines.last, !last.isEmpty { lines.append("") }
                counters = [:]
                continue
            }
            let number = NoteMarkdown.next(counters: &counters, kind: kind, indent: indent)
            lines.append(NoteBlock(kind: kind, indent: indent, text: "").mark(number: number) + line)
        }
        if inCode { lines.append("```") }
        return trimmed(lines)
    }

    /// The marker a text list put in front of an item ("\t•\t", "1.\t"); a bullet character typed by hand ("• ").
    private static let listMarker = try! NSRegularExpression(pattern: #"^\t*(?:[•◦▪▫‣⁃●○■□◆◇✓✔☐☑–\-*]|[0-9]{1,4}[.)]?|[a-zA-Z]{1,3}[.)]|[ivxlcdmIVXLCDM]{1,6}[.)]?)\t"#)
    private static let bulletCharacter = try! NSRegularExpression(pattern: #"^\t*[•◦▪▫‣⁃●○■□◆◇☐☑][ \t]+"#)

    private static func markerLength(in text: String, pattern: NSRegularExpression) -> Int {
        pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))?.range.length ?? 0
    }

    private struct SizedRun {
        var run: Run
        var size: CGFloat
        var monospaced: Bool
    }

    private static func runs(in attributed: NSAttributedString, range: NSRange) -> [SizedRun] {
        guard range.length > 0 else { return [] }
        var result: [SizedRun] = []
        attributed.enumerateAttributes(in: range, options: []) { attributes, runRange, _ in
            var text = (attributed.string as NSString).substring(with: runRange)
            text = text.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{2028}", with: " ")
            guard !text.isEmpty else { return }
            let font = attributes[.font] as? PlatformFont
            var run = Run(text: text)
            run.bold = font.map(NoteMarkdown.isBold) ?? false
            run.italic = font.map(NoteMarkdown.isItalic) ?? false
            run.strike = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
            if let url = attributes[.link] as? URL {
                run.link = url.absoluteString
            } else if let string = attributes[.link] as? String, !string.isEmpty {
                run.link = string
            }
            // Underlined (not a link's own underline), raised and lowered (the superscript level of TextEdit and
            // Pages, else the baseline moved).
            run.underline = run.link == nil && (attributes[.underlineStyle] as? Int ?? 0) != 0
            let level = attributes[NSAttributedString.Key("NSSuperScript")] as? Int ?? 0
            let offset = attributes[.baselineOffset] as? CGFloat ?? 0
            run.raised = level > 0 || (level == 0 && offset > 0)
            run.lowered = level < 0 || (level == 0 && offset < 0)
            result.append(SizedRun(run: run, size: font?.pointSize ?? 0, monospaced: font.map(isMonospaced) ?? false))
        }
        return result
    }

    private static func isMonospaced(_ font: PlatformFont) -> Bool {
        #if os(macOS)
        font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        #else
        font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
        #endif
    }

    /// The size most of the text has: headings are measured against it.
    private static func bodySize(of attributed: NSAttributedString) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length), options: []) { value, range, _ in
            guard let font = value as? PlatformFont else { return }
            let letters = (attributed.string as NSString).substring(with: range).filter { !$0.isWhitespace }.count
            counts[font.pointSize, default: 0] += letters
        }
        return counts.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key ?? 0
    }

    /// Lines without empty ones at the start and end, and never two empty ones in a row.
    static func trimmed(_ lines: [String]) -> String {
        var out: [String] = []
        for line in lines {
            if line.isEmpty, out.last?.isEmpty ?? true { continue }
            out.append(line)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    // MARK: - Reading the pasteboard

    /// HTML from pasteboard data (UTF-8, else UTF-16, else Latin-1).
    static func string(fromHTMLData data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .isoLatin1)
    }

    /// The page's HTML inside a web archive (Safari).
    static func html(fromWebArchive data: Data) -> String? {
        guard let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let main = archive["WebMainResource"] as? [String: Any],
              let resource = main["WebResourceData"] as? Data else { return nil }
        return string(fromHTMLData: resource)
    }

    #if os(macOS)
    static func contents(of board: NSPasteboard) -> Contents {
        var contents = Contents()
        contents.own = board.string(forType: NSPasteboard.PasteboardType(markdownType))
        contents.plain = board.string(forType: .string)
        contents.html = board.string(forType: .html) ?? board.data(forType: .html).flatMap(string(fromHTMLData:))
        if contents.html == nil {
            for type in webArchiveTypes {
                if let data = board.data(forType: NSPasteboard.PasteboardType(type)), let html = html(fromWebArchive: data) {
                    contents.html = html
                    break
                }
            }
        }
        contents.rtf = board.data(forType: .rtf)
        contents.rtfd = board.data(forType: .rtfd)
        return contents
    }
    #else
    static func contents(of board: UIPasteboard) -> Contents {
        var contents = Contents()
        if let data = board.data(forPasteboardType: markdownType) { contents.own = String(data: data, encoding: .utf8) }
        contents.plain = board.string
        if let data = board.data(forPasteboardType: htmlType) {
            contents.html = string(fromHTMLData: data)
        } else if let html = board.value(forPasteboardType: htmlType) as? String {
            contents.html = html
        } else {
            for type in webArchiveTypes {
                if let data = board.data(forPasteboardType: type), let html = html(fromWebArchive: data) {
                    contents.html = html
                    break
                }
            }
        }
        contents.rtf = board.data(forPasteboardType: rtfType)
        contents.rtfd = board.data(forPasteboardType: rtfdType)
        return contents
    }
    #endif
}

// MARK: - Copying

/// Copying from a note: the Markdown of the selection as plain text (what other editors, chats and Porridge itself
/// read), the same as HTML (Mail, Pages, Docs paste it formatted), and under Porridge's own type.
enum RichCopy {
    #if os(macOS)
    static func write(_ markdown: String, to board: NSPasteboard = .general) {
        let own = NSPasteboard.PasteboardType(RichPaste.markdownType)
        board.clearContents()
        board.declareTypes([.string, .html, own], owner: nil)
        board.setString(markdown, forType: .string)
        board.setString(html(fromMarkdown: markdown), forType: .html)
        board.setString(markdown, forType: own)
    }
    #else
    static func write(_ markdown: String, to board: UIPasteboard = .general) {
        board.setItems([items(for: markdown)])
    }

    /// The one pasteboard item of a copy.
    static func items(for markdown: String) -> [String: Any] {
        [
            UTType.utf8PlainText.identifier: markdown,
            UTType.html.identifier: Data(html(fromMarkdown: markdown).utf8),
            RichPaste.markdownType: Data(markdown.utf8),
        ]
    }
    #endif

    // MARK: Markdown → HTML

    /// The note's Markdown as a small HTML document: headings, paragraphs, nested lists, checklists (☐ ☑), quotes,
    /// code blocks, tables, dividers; bold, italic, struck through, code and links inline. Images are left out.
    static func html(fromMarkdown markdown: String) -> String {
        let segments = NoteRichText.scan(markdown)
        var definitions: [String: String] = [:]
        if markdown.contains("]:") {
            definitions = NoteInline.referenceDefinitions(in: segments.compactMap { if case .line(let line, false) = $0 { line } else { nil } })
        }
        return NoteInline.$referenceDefinitions.withValue(definitions) { html(segments: segments) }
    }

    private static func html(segments: [NoteSegment]) -> String {
        var blocks: [NoteBlock?] = segments.map { if case .line(let line, false) = $0 { NoteBlock.parse(line: line) } else { nil } }
        // Indented code blocks (as `<pre><code>`) and HTML blocks (as their source, never as HTML).
        let raw = NoteMarkdown.rawBlockLines(segments, blocks: blocks, math: [])
        for (index, _) in raw { if case .line(let line, _) = segments[index] { blocks[index] = NoteBlock(kind: .code, text: line) } }
        // Setext headings (`Title` over `===`, lines of a paragraph): the heading, its underline left out.
        var setext: [Int: (level: Int, lines: ClosedRange<Int>)] = [:]
        var setextLines = Set<Int>()
        for heading in NoteMarkdown.setextHeadings(segments, blocks: blocks, math: []) {
            setext[heading.lines.lowerBound] = (heading.underline.contains("=") ? 1 : 2, heading.lines)
            setextLines.formUnion(heading.lines)
            setextLines.insert(heading.lines.upperBound + 1)
        }
        var rawLines: [String] = []
        var rawKind: String?
        func flushRaw() {
            guard let kind = rawKind else { return }
            if kind == "indented" {
                // The code without its four columns; empty lines at its end left out.
                var lines = rawLines.map { line -> String in
                    var columns = 0
                    var rest = Substring(line)
                    while columns < 4, let first = rest.first, first == " " || first == "\t" {
                        columns = first == "\t" ? 4 : columns + 1
                        rest = rest.dropFirst()
                    }
                    return String(rest)
                }
                while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
                body += "<pre><code>" + lines.map(escape).joined(separator: "\n") + "</code></pre>"
            } else {
                body += "<pre>" + rawLines.map(escape).joined(separator: "\n") + "</pre>"
            }
            rawLines = []
            rawKind = nil
        }
        var body = ""
        // The open lists, outermost first: "ul", "ol" or "check".
        var lists: [String] = []
        var inQuote = false
        var code: [String]?
        // The language a code block's fence names (```` ```swift ````): `class="language-swift"`, no colors.
        var language = ""
        func codeHTML(_ lines: [String]) -> String {
            let name = language.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "+" || $0 == "_" }
            return (name.isEmpty ? "<pre><code>" : "<pre><code class=\"language-\(name)\">") + lines.map(escape).joined(separator: "\n") + "</code></pre>"
        }

        func closeLists(to depth: Int) {
            while lists.count > depth {
                body += "</li>" + closing(lists.removeLast())
            }
        }
        func closeQuote() {
            if inQuote { body += "</blockquote>"; inQuote = false }
        }

        for (index, segment) in segments.enumerated() {
            if let kind = raw[index] {
                if rawKind != kind { flushRaw() }
                closeLists(to: 0)
                closeQuote()
                rawKind = kind
                if case .line(let line, _) = segment { rawLines.append(line) }
                continue
            }
            flushRaw()
            if setextLines.contains(index), setext[index] == nil { continue }
            switch segment {
            case .block(let block, _):
                closeLists(to: 0)
                closeQuote()
                switch block {
                case .table(let table):
                    body += "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\"><tr>"
                    body += table.header.map { "<th>" + inlineHTML($0) + "</th>" }.joined() + "</tr>"
                    for row in table.rows {
                        body += "<tr>" + row.map { "<td>" + inlineHTML($0) + "</td>" }.joined() + "</tr>"
                    }
                    body += "</table>"
                case .image:
                    break
                case .divider:
                    body += "<hr>"
                }
            case .line(let line, let isCode):
                if isCode {
                    closeLists(to: 0)
                    closeQuote()
                    if NoteRichText.isFence(line) {
                        if let lines = code {
                            body += codeHTML(lines)
                            code = nil
                        } else {
                            code = []
                            language = line.drop { $0 == " " }.drop { $0 == "`" }.trimmingCharacters(in: .whitespaces)
                        }
                    } else {
                        code = (code ?? []) + [line]
                    }
                    continue
                }
                if let heading = setext[index] {
                    closeLists(to: 0)
                    closeQuote()
                    let text = heading.lines.compactMap { k -> String? in
                        if case .line(let line, _) = segments[k] { return inlineHTML(line.trimmingCharacters(in: .whitespaces)) }
                        return nil
                    }.joined(separator: "\n")
                    body += "<h\(heading.level)>" + text + "</h\(heading.level)>"
                    continue
                }
                // A reference link's definition is no text.
                if NoteInline.referenceDefinition(in: line) != nil { continue }
                let block = NoteBlock.parse(line: line)
                // A line of a list item without a mark: a line break in the item.
                if !lists.isEmpty, block.kind == .paragraph, line.first == " " || line.first == "\t",
                   !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    body += "<br>" + inlineHTML(hardBreakless(line.trimmingCharacters(in: .whitespaces)))
                    continue
                }
                let kind: String? = switch block.kind {
                case .bullet: "ul"
                case .numbered: "ol"
                case .checklist: block.isNumberedChecklist ? "ol" : "check"
                default: nil
                }
                if let kind {
                    closeQuote()
                    let depth = block.indent
                    closeLists(to: depth + 1)
                    if lists.count == depth + 1 {
                        if lists.last == kind {
                            body += "</li><li>"
                        } else {
                            body += "</li>" + closing(lists.removeLast()) + opening(kind) + "<li>"
                            lists.append(kind)
                        }
                    }
                    while lists.count < depth + 1 {
                        body += opening(kind) + "<li>"
                        lists.append(kind)
                    }
                    if case .checklist(let checked) = block.kind { body += checked ? "☑ " : "☐ " }
                    body += inlineHTML(hardBreakless(block.text))
                    continue
                }
                closeLists(to: 0)
                if block.kind == .quote {
                    if !inQuote {
                        body += "<blockquote>"
                        inQuote = true
                        // A callout: its title (or its kind's name) first.
                        if let header = NoteMarkdown.calloutHeader(block.text) {
                            let title = header.title.isEmpty ? escape(NoteMarkdown.calloutStyle(header.kind).title) : inlineHTML(header.title)
                            body += "<p><strong>" + title + "</strong></p>"
                            continue
                        }
                    }
                    body += "<p>" + inlineHTML(hardBreakless(block.text)) + "</p>"
                    continue
                }
                closeQuote()
                if case .heading(let level) = block.kind {
                    body += "<h\(level)>" + inlineHTML(block.text) + "</h\(level)>"
                } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    body += "<p><br></p>"
                } else {
                    body += "<p>" + inlineHTML(hardBreakless(line)) + "</p>"
                }
            }
        }
        flushRaw()
        closeLists(to: 0)
        closeQuote()
        if let lines = code { body += codeHTML(lines) }
        return "<html><head><meta charset=\"utf-8\"></head><body>" + body + "</body></html>"
    }

    /// A line without the backslash of a hard line break at its end (`text\`; an escaped one, `\\`, stays).
    static func hardBreakless(_ line: String) -> String {
        let slashes = line.reversed().prefix { $0 == "\\" }.count
        return slashes % 2 == 1 ? String(line.dropLast()) : line
    }

    private static func opening(_ kind: String) -> String {
        switch kind {
        case "ol": "<ol>"
        case "check": "<ul style=\"list-style-type:none\">"
        default: "<ul>"
        }
    }

    private static func closing(_ kind: String) -> String {
        kind == "ol" ? "</ol>" : "</ul>"
    }

    /// One line's marks and links as HTML, read as the editor reads them (`NoteInline`): `**`/`__` strong, `*`/`_`
    /// em, `~~` s, `==` mark, code spans, `[text](url)`, `<url>` (without its angle brackets), bare addresses and links
    /// to entries as links; escapes lose their backslash; the HTML marks (`<u>`, `<sub>`, `<sup>`, `<kbd>`, `<b>` …) as
    /// their tags. The rest (footnotes, images, other HTML) is text, escaped: no tag of the note reaches the pasteboard.
    static func inlineHTML(_ text: String) -> String {
        let ns = text as NSString
        var hidden = IndexSet()
        var opens: [Int: [String]] = [:]
        var closes: [Int: [String]] = [:]
        for span in NoteInline.spans(in: text) {
            let tag: (open: String, close: String)
            switch span.kind {
            case .strong: tag = ("<strong>", "</strong>")
            case .emphasis: tag = ("<em>", "</em>")
            case .strikethrough: tag = ("<s>", "</s>")
            case .highlight: tag = ("<mark>", "</mark>")
            case .code: tag = ("<code>", "</code>")
            case .underline: tag = ("<u>", "</u>")
            case .lowered: tag = ("<sub>", "</sub>")
            case .raised: tag = ("<sup>", "</sup>")
            case .keyboard: tag = ("<kbd>", "</kbd>")
            case .escape: tag = ("", "")
            case .link where span.delimiter.hasPrefix("<"):
                // `<a href>`: its address with entities read; only addresses that open as links.
                let address = NoteInline.decodingEntities(span.destination ?? "")
                tag = NoteLinks.openableURL(address) != nil ? ("<a href=\"" + escape(address) + "\">", "</a>") : ("", "")
            case .link: tag = ("<a href=\"" + escape(NoteInline.unescapeDestination(span.destination ?? "")) + "\">", "</a>")
            case .image:
                // An image with a web address: a link to it with its text (never `<img>`, nothing is loaded).
                let address = NoteInline.unescapeDestination(span.destination ?? "")
                guard NoteLinks.isWebAddress(address), span.content.length > 0 else { continue }
                tag = ("<a href=\"" + escape(address) + "\">", "</a>")
            case .entity:
                // As written: it is HTML already.
                opens[span.content.location, default: []].append(ns.substring(with: span.content))
                hidden.insert(integersIn: span.content.location..<NSMaxRange(span.content))
                continue
            case .autolink, .bareURL:
                var address = span.destination ?? ""
                if span.kind == .autolink, !address.contains(":") { address = "mailto:" + address }
                if address.lowercased().hasPrefix("www.") { address = "https://" + address }
                tag = ("<a href=\"" + escape(address) + "\">", "</a>")
            case .entryLink:
                // Its label as the entry link reads it (only `\[`, `\]`, `\\` are escapes there).
                let label = EntryLinks.unescape(ns.substring(with: span.content))
                tag = ("<a href=\"" + escape(span.destination ?? "") + "\">" + escape(label), "</a>")
                hidden.insert(integersIn: span.content.location..<(span.content.location + span.content.length))
            default: continue
            }
            for marker in span.markers { hidden.insert(integersIn: marker.location..<(marker.location + marker.length)) }
            let end = span.content.location + span.content.length
            // Outer spans come first: they open first and close last.
            opens[span.content.location, default: []].append(tag.open)
            closes[end, default: []].insert(tag.close, at: 0)
        }
        var cuts = Set(opens.keys).union(closes.keys)
        for range in hidden.rangeView { cuts.insert(range.lowerBound); cuts.insert(range.upperBound) }
        cuts.insert(0)
        cuts.insert(ns.length)
        let points = cuts.filter { $0 <= ns.length }.sorted()
        var out = ""
        for (index, point) in points.enumerated() {
            out += (closes[point] ?? []).joined()
            out += (opens[point] ?? []).joined()
            guard index + 1 < points.count else { break }
            let next = points[index + 1]
            if !hidden.contains(point) {
                out += escape(ns.substring(with: NSRange(location: point, length: next - point)))
            }
        }
        return out
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - The HTML reader

/// A forgiving reader of the HTML that pasteboards hold: tags may be left open or closed out of order.
private struct HTMLConverter {
    private struct Frame {
        var name: String
        var bold: Bool?
        var italic: Bool?
        var strike: Bool?
        var code: Bool?
        var link: String?
        var highlight: Bool?
        var underline: Bool?
        var raised: Bool?
        var lowered: Bool?
        var keyboard: Bool?
        var hidden = false
    }

    private struct ListState {
        var ordered: Bool
        var counter: Int
    }

    private struct TableState {
        var rows: [[[String]]] = []
        var row: [[String]]?
        /// The lines around the table while a cell collects its own.
        var outside: [String]?
    }

    private var lines: [String] = []
    private var runs: [RichPaste.Run] = []
    private var frames: [Frame] = []
    private var lists: [ListState] = []
    private var tables: [TableState] = []
    /// The mark the next line of a list item starts with.
    private var pendingMarker: (kind: NoteBlock.Kind, indent: Int, number: Int)?
    private var heading = 0
    private var quoteDepth = 0
    private var pre: String?

    private static let skipped: Set<String> = ["script", "style", "title", "head", "template", "noscript", "svg", "textarea", "select", "object", "iframe", "math"]
    private static let void: Set<String> = ["br", "hr", "img", "input", "meta", "link", "wbr", "col", "area", "base", "source", "param", "track", "embed"]
    private static let blocks: Set<String> = ["p", "div", "section", "article", "header", "footer", "main", "aside", "nav", "figure", "figcaption",
                                              "address", "dd", "dt", "dl", "center", "form", "fieldset", "details", "summary", "body", "html", "caption"]

    mutating func run(_ html: String) {
        let s = Array(html.unicodeScalars)
        var i = 0
        var text = String.UnicodeScalarView()
        func flushText(_ converter: inout HTMLConverter) {
            guard !text.isEmpty else { return }
            converter.handleText(Self.decode(String(text)))
            text = String.UnicodeScalarView()
        }
        func starts(_ prefix: String, at index: Int) -> Bool {
            let p = Array(prefix.unicodeScalars)
            guard index + p.count <= s.count else { return false }
            for k in 0..<p.count where Character(s[index + k]).lowercased() != Character(p[k]).lowercased() { return false }
            return true
        }
        func find(_ needle: String, from index: Int) -> Int? {
            var k = index
            while k < s.count {
                if starts(needle, at: k) { return k }
                k += 1
            }
            return nil
        }
        while i < s.count {
            guard s[i] == "<" else { text.append(s[i]); i += 1; continue }
            if starts("<!--", at: i) {
                flushText(&self)
                i = (find("-->", from: i + 4).map { $0 + 3 }) ?? s.count
                continue
            }
            if starts("<!", at: i) || starts("<?", at: i) {
                flushText(&self)
                i = (find(">", from: i + 2).map { $0 + 1 }) ?? s.count
                continue
            }
            // A tag: its name, attributes and end.
            var j = i + 1
            let closing = j < s.count && s[j] == "/"
            if closing { j += 1 }
            var name = ""
            while j < s.count, CharacterSet.alphanumerics.contains(s[j]) || s[j] == "-" || s[j] == ":" {
                name.unicodeScalars.append(s[j]); j += 1
            }
            guard !name.isEmpty else { text.append(s[i]); i += 1; continue }
            flushText(&self)
            var attributes: [String: String] = [:]
            var selfClosing = false
            while j < s.count, s[j] != ">" {
                if s[j] == "/" { selfClosing = true; j += 1; continue }
                if CharacterSet.whitespacesAndNewlines.contains(s[j]) { j += 1; continue }
                var key = ""
                while j < s.count, !CharacterSet.whitespacesAndNewlines.contains(s[j]), s[j] != "=", s[j] != ">", s[j] != "/" {
                    key.unicodeScalars.append(s[j]); j += 1
                }
                selfClosing = false
                var value = ""
                while j < s.count, CharacterSet.whitespacesAndNewlines.contains(s[j]) { j += 1 }
                if j < s.count, s[j] == "=" {
                    j += 1
                    while j < s.count, CharacterSet.whitespacesAndNewlines.contains(s[j]) { j += 1 }
                    if j < s.count, s[j] == "\"" || s[j] == "'" {
                        let quote = s[j]
                        j += 1
                        while j < s.count, s[j] != quote { value.unicodeScalars.append(s[j]); j += 1 }
                        j += 1
                    } else {
                        while j < s.count, !CharacterSet.whitespacesAndNewlines.contains(s[j]), s[j] != ">" { value.unicodeScalars.append(s[j]); j += 1 }
                    }
                }
                if !key.isEmpty { attributes[key.lowercased()] = Self.decode(value) }
            }
            i = min(j + 1, s.count)
            let tag = name.lowercased()
            if closing {
                close(tag)
            } else if Self.skipped.contains(tag) {
                // Their content is no text of the page.
                i = (find("</" + tag, from: i).flatMap { start in find(">", from: start).map { $0 + 1 } }) ?? s.count
            } else {
                open(tag, attributes: attributes, selfClosing: selfClosing)
            }
        }
        flushText(&self)
    }

    mutating func result() -> String {
        while !tables.isEmpty { endTable() }
        if pre != nil { endPre() }
        flushLine()
        return RichPaste.trimmed(lines)
    }

    // MARK: Tags

    private mutating func open(_ tag: String, attributes: [String: String], selfClosing: Bool) {
        var frame = Frame(name: tag)
        switch tag {
        case "b", "strong": frame.bold = true
        case "i", "em", "cite", "dfn", "var": frame.italic = true
        case "s", "strike", "del": frame.strike = true
        case "mark": frame.highlight = true
        case "code", "samp", "tt": frame.code = true
        case "kbd": frame.keyboard = true
        case "u", "ins": frame.underline = true
        case "sup": frame.raised = true; frame.lowered = false
        case "sub": frame.lowered = true; frame.raised = false
        case "a":
            if let href = attributes["href"]?.trimmingCharacters(in: .whitespacesAndNewlines), Self.isLink(href) { frame.link = href }
        default: break
        }
        if let style = attributes["style"] { Self.apply(style: style, to: &frame) }
        if attributes["hidden"] != nil { frame.hidden = true }

        switch tag {
        case "br":
            lineBreak()
        case "hr":
            flushLine()
            lines.append("---")
        case "img":
            break
        case "input":
            if attributes["type"]?.lowercased() == "checkbox", let marker = pendingMarker {
                pendingMarker = (.checklist(checked: attributes["checked"] != nil), marker.indent, marker.number)
            }
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flushLine()
            heading = min(6, Int(String(tag.dropFirst())) ?? 3)
        case "ul", "ol":
            flushLine()
            let start = Int(attributes["start"] ?? "") ?? 1
            lists.append(ListState(ordered: tag == "ol", counter: start - 1))
        case "li":
            flushLine()
            if lists.isEmpty { lists.append(ListState(ordered: false, counter: 0)) }
            lists[lists.count - 1].counter += 1
            let list = lists[lists.count - 1]
            var kind: NoteBlock.Kind = list.ordered ? .numbered : .bullet
            if let checked = attributes["data-checked"] ?? attributes["aria-checked"] { kind = .checklist(checked: checked == "true") }
            pendingMarker = (kind, min(NoteBlock.maxIndent, lists.count - 1), list.counter)
        case "blockquote":
            flushLine()
            quoteDepth += 1
        case "pre":
            flushLine()
            pre = ""
        case "table":
            flushLine()
            tables.append(TableState())
        case "tr":
            if !tables.isEmpty { endRow(); tables[tables.count - 1].row = [] }
        case "td", "th":
            if !tables.isEmpty {
                endCell()
                if tables[tables.count - 1].row == nil { tables[tables.count - 1].row = [] }
                flushLine()
                tables[tables.count - 1].outside = lines
                lines = []
            }
        default:
            if Self.blocks.contains(tag) { flushLine() }
        }
        if !Self.void.contains(tag), !selfClosing { frames.append(frame) }
    }

    private mutating func close(_ tag: String) {
        if let index = frames.lastIndex(where: { $0.name == tag }) { frames.removeSubrange(index...) }
        switch tag {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flushLine()
            heading = 0
        case "li":
            flushLine()
            pendingMarker = nil
        case "ul", "ol":
            flushLine()
            pendingMarker = nil
            if !lists.isEmpty { lists.removeLast() }
        case "blockquote":
            flushLine()
            quoteDepth = max(0, quoteDepth - 1)
        case "pre":
            endPre()
        case "td", "th":
            endCell()
        case "tr":
            endRow()
        case "table":
            endTable()
        default:
            if Self.blocks.contains(tag) { flushLine() }
        }
    }

    // MARK: Text

    private var state: Frame {
        var result = Frame(name: "")
        for frame in frames {
            if let bold = frame.bold { result.bold = bold }
            if let italic = frame.italic { result.italic = italic }
            if let strike = frame.strike { result.strike = strike }
            if let code = frame.code { result.code = code }
            if let highlight = frame.highlight { result.highlight = highlight }
            if let underline = frame.underline { result.underline = underline }
            if let raised = frame.raised { result.raised = raised }
            if let lowered = frame.lowered { result.lowered = lowered }
            if let keyboard = frame.keyboard { result.keyboard = keyboard }
            if let link = frame.link { result.link = link }
            if frame.hidden { result.hidden = true }
        }
        return result
    }

    private mutating func handleText(_ raw: String) {
        let state = state
        guard !state.hidden else { return }
        if pre != nil { pre! += raw; return }
        // Whitespace runs are one space, as a browser shows them; a no-break space is a space.
        var text = raw.replacingOccurrences(of: #"[ \t\r\n\f]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        let lineIsEmpty = runs.isEmpty || runs.last!.text.last == " "
        if lineIsEmpty { text = String(text.drop { $0 == " " }) }
        guard !text.isEmpty else { return }
        // A link's own underline (Google Docs styles it so) is no underline of the text.
        let run = RichPaste.Run(text: text, bold: state.bold ?? false, italic: state.italic ?? false, strike: state.strike ?? false,
                                code: state.code ?? false, link: state.link, highlight: state.highlight ?? false,
                                underline: state.link == nil && state.underline == true, raised: state.raised ?? false,
                                lowered: state.lowered ?? false, keyboard: state.keyboard ?? false)
        if var last = runs.last, last.bold == run.bold, last.italic == run.italic, last.strike == run.strike, last.code == run.code,
           last.highlight == run.highlight, last.link == run.link, last.underline == run.underline, last.raised == run.raised,
           last.lowered == run.lowered, last.keyboard == run.keyboard {
            last.text += run.text
            runs[runs.count - 1] = last
        } else {
            runs.append(run)
        }
    }

    private var inCell: Bool { tables.last?.outside != nil }

    private mutating func lineBreak() {
        if pre != nil { pre! += "\n"; return }
        if inCell { handleText(" "); return }
        if runs.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) {
            flushLine()
        } else {
            runs = []
            lines.append("")
        }
    }

    private mutating func flushLine() {
        var text = RichPaste.inlineMarkdown(runs, boldAllowed: heading == 0).trimmingCharacters(in: .whitespaces)
        runs = []
        guard !text.isEmpty else { return }
        var prefix = quoteDepth > 0 ? "> " : ""
        if heading > 0 {
            prefix = String(repeating: "#", count: heading) + " "
        } else if var marker = pendingMarker {
            // A box typed in front of the item (Porridge's own HTML, Notes): a checklist line.
            for (box, checked) in [("☐", false), ("☑", true)] where text.hasPrefix(box) {
                marker.kind = .checklist(checked: checked)
                text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            prefix += NoteBlock(kind: marker.kind, indent: marker.indent).mark(number: marker.number)
            pendingMarker = nil
        }
        lines.append(prefix + text)
    }

    private mutating func endPre() {
        guard let text = pre else { return }
        pre = nil
        var body = text
        if body.hasPrefix("\n") { body.removeFirst() }
        while body.hasSuffix("\n") { body.removeLast() }
        lines.append("```")
        lines += body.components(separatedBy: "\n")
        lines.append("```")
    }

    // MARK: Tables

    private mutating func endCell() {
        guard let outside = tables.last?.outside else { return }
        flushLine()
        let cell = lines
        lines = outside
        tables[tables.count - 1].outside = nil
        if tables[tables.count - 1].row == nil { tables[tables.count - 1].row = [] }
        tables[tables.count - 1].row!.append(cell)
    }

    private mutating func endRow() {
        guard !tables.isEmpty else { return }
        endCell()
        if let row = tables[tables.count - 1].row, !row.isEmpty { tables[tables.count - 1].rows.append(row) }
        tables[tables.count - 1].row = nil
    }

    /// A table of data (two rows and two columns or more, one short line per cell) as a Markdown table; a table
    /// that lays out a page or a mail as its cells' lines, one after the other.
    private mutating func endTable() {
        guard !tables.isEmpty else { return }
        endRow()
        let table = tables.removeLast()
        let columns = table.rows.map(\.count).max() ?? 0
        let isData = table.rows.count >= 2 && columns >= 2
            && table.rows.allSatisfy { $0.allSatisfy { $0.count <= 1 && ($0.first?.count ?? 0) <= 200 } }
        if isData {
            func line(_ cells: [String]) -> String {
                let padded = cells + Array(repeating: "", count: columns - cells.count)
                return "| " + padded.map { $0.isEmpty ? " " : $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
            }
            let rows = table.rows.map { $0.map { $0.first ?? "" } }
            lines.append(line(rows[0]))
            lines.append("| " + Array(repeating: "---", count: columns).joined(separator: " | ") + " |")
            lines += rows.dropFirst().map(line)
        } else {
            for row in table.rows {
                for cell in row { lines += cell }
            }
        }
    }

    // MARK: Helpers

    private static func isLink(_ href: String) -> Bool {
        let lower = href.lowercased()
        return ["http://", "https://", "mailto:", "porridge://", "tel:"].contains { lower.hasPrefix($0) }
    }

    /// The parts of an inline style that are marks; the rest (fonts, colors, sizes) goes.
    private static func apply(style: String, to frame: inout Frame) {
        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            guard parts.count == 2 else { continue }
            let (property, value) = (parts[0], parts[1])
            switch property {
            case "font-weight":
                if value == "bold" || value == "bolder" { frame.bold = true }
                else if value == "normal" || value == "lighter" { frame.bold = false }
                else if let weight = Int(value) { frame.bold = weight >= 600 }
            case "font-style":
                frame.italic = value.hasPrefix("italic") || value.hasPrefix("oblique")
            case "text-decoration", "text-decoration-line":
                if value.contains("line-through") { frame.strike = true }
                if value.contains("underline") { frame.underline = true }
                if value == "none" { frame.strike = false; frame.underline = false }
            case "vertical-align":
                // Google Docs and Word raise and lower with a style.
                if value == "super" { frame.raised = true; frame.lowered = false }
                else if value == "sub" { frame.lowered = true; frame.raised = false }
                else if value == "baseline" { frame.raised = false; frame.lowered = false }
            case "display":
                if value == "none" { frame.hidden = true }
            case "mso-list":
                // Word's list bullets, typed out in front of each item.
                if value == "ignore" { frame.hidden = true }
            default:
                break
            }
        }
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "ndash": "–", "mdash": "—",
        "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "sbquo": "‚", "bdquo": "„", "bull": "•",
        "middot": "·", "copy": "©", "reg": "®", "trade": "™", "euro": "€", "laquo": "«", "raquo": "»", "times": "×",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "deg": "°", "shy": "",
        "zwj": "\u{200D}", "zwnj": "\u{200C}", "ensp": " ", "emsp": " ", "thinsp": " ",
    ]

    /// Character references (`&amp;`, `&#228;`, `&#xE4;`) as their characters.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") else {
                out.append(character)
                index = text.index(after: index)
                continue
            }
            let name = String(text[text.index(after: index)..<semicolon])
            var replacement: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(UnicodeScalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                replacement = UInt32(name.dropFirst()).flatMap(UnicodeScalar.init).map { String(Character($0)) }
            } else {
                replacement = entities[name]
            }
            if let replacement {
                out += replacement
                index = text.index(after: semicolon)
            } else {
                out.append(character)
                index = text.index(after: index)
            }
        }
        return out
    }
}
