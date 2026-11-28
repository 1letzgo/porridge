import Foundation

/// Inline Markdown of one line or paragraph, read by the CommonMark rules (plus GFM's `~~`, bare URLs and footnote
/// references, `==` highlights and `$…$` math): which spans there are, where their content is and where their marks are.
/// Pure (no UIKit/AppKit); every range counts UTF-16 units, as `NSString` does.
///
/// Read: `**`/`__` (strong), `*`/`_` (emphasis) by the delimiter-run rules (left/right-flanking, `_` not inside
/// words, the rule of three), code spans with any number of backticks (nothing inside them is a mark), `~~`, `==`,
/// `[text](url)` (the text has spans of its own, the address none), `![alt](src)`, `<url>` autolinks, bare
/// `https://`/`http://`/`www.`/`mailto:` addresses, footnote references `[^n]`, math (`$x$` and `$$x$$`: nothing inside
/// is a mark; not for prices, see `mathClose`), links to entries (`EntryLinks`; before every other kind: nothing runs
/// into them), backslash escapes (`\*` is a star, no mark), entities (every HTML5 name, `HTMLEntities`, and numbers)
/// and inline HTML: the tags of `<b>`, `<strong>`, `<i>`, `<em>`, `<s>`, `<del>`, `<strike>`, `<mark>`, `<code>`, `<u>`,
/// `<sub>`, `<sup>`, `<kbd>` and `<a href>` around text are marks like `**` (their `delimiter` is the opening tag as
/// written; the closing tag must be `</name>` as the name was written); every other tag, a comment, a processing
/// instruction or declaration is `.html`, kept as typed (nothing inside it is a mark).
///
/// `markdown(_:)` writes styled runs back: the editor's way from fonts to `**`/`*` marks, with the delimiters a
/// span was written with (`__`, `_`) and the nesting it had.
enum NoteInline {
    enum Kind: Hashable {
        case strong, emphasis, strikethrough, highlight, code, link, image, entryLink, autolink, bareURL, footnote, escape, math, entity
        /// `<u>`, `<sub>`, `<sup>`, `<kbd>` (their marks are the tags).
        case underline, lowered, raised, keyboard
        /// Raw inline HTML shown as typed: `destination` "tag", "br" (`<br>`, `<br/>`) or "comment" (`<!-- … -->`).
        case html
    }

    struct Span: Equatable {
        var kind: Kind
        /// What the span holds, without its marks (an escape: the escaped character).
        var content: NSRange
        /// The marks, in order (`**` and `**`; `[` and `](url)`; the backslash of an escape). Bare URLs have none.
        var markers: [NSRange]
        /// The delimiter as written: `**`, `__`, `*`, `_`, `~~`, `==`, the backticks of a code span, `$` or `$$` of math,
        /// the opening tag of an HTML mark (`<b>`, `<a href="u">`); empty for others.
        var delimiter = ""
        /// The address of a link, image, autolink or bare URL; the label of a footnote reference.
        var destination: String?
        /// The entry a link to an entry points to.
        var entryID: UUID?

        /// Marks and content together.
        var range: NSRange {
            var lower = content.location, upper = content.location + content.length
            for marker in markers {
                lower = min(lower, marker.location)
                upper = max(upper, marker.location + marker.length)
            }
            return NSRange(location: lower, length: upper - lower)
        }
    }

    /// The reference definitions of the note being read (`[label]: url "title"`, normalized label → address as
    /// written), set while a whole note is read (`NoteMarkdown.attributed`, `RichCopy.html`): `[text][label]`,
    /// `[text][]` and `[label]` are links only where their label is defined. Empty: none is a link.
    @TaskLocal static var referenceDefinitions: [String: String] = [:]

    /// A reference link's label as CommonMark matches it: case folded, runs of whitespace as one space, trimmed.
    static func normalizedLabel(_ label: String) -> String {
        label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"^ {0,3}\[((?:[^\[\]\\]|\\.)+)\]:[ \t]*(<[^>\n]*>|\S+)(?:[ \t]+(?:"[^"]*"|'[^']*'|\([^)]*\)))?[ \t]*$"#)

    /// A reference definition line (`[label]: url "title"`, up to three spaces in front; not a footnote's `[^1]:`): its
    /// label, its address (without `<…>`) and the range of its `[label]:` mark. Nil for every other line.
    static func referenceDefinition(in line: String) -> (label: String, destination: String, mark: NSRange)? {
        guard line.contains("]:"), let first = line.first(where: { $0 != " " }), first == "[" else { return nil }
        let ns = line as NSString
        guard let match = definitionPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let label = ns.substring(with: match.range(at: 1))
        guard !label.hasPrefix("^"), !label.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var destination = ns.substring(with: match.range(at: 2))
        if destination.hasPrefix("<"), destination.hasSuffix(">") { destination = String(destination.dropFirst().dropLast()) }
        let mark = NSRange(location: 0, length: match.range(at: 1).location + match.range(at: 1).length + 2)
        return (label, destination, mark)
    }

    /// The reference definitions of a note's lines (outside code; the first of a label counts).
    static func referenceDefinitions(in lines: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for line in lines where line.contains("]:") {
            guard let definition = referenceDefinition(in: line) else { continue }
            let key = normalizedLabel(definition.label)
            if result[key] == nil { result[key] = unescapeDestination(definition.destination) }
        }
        return result
    }

    /// The spans of `text`, ordered by where they start (an outer span before the spans inside it).
    static func spans(in text: String) -> [Span] {
        let scanner = Scanner(text)
        var result = scanner.scan(0, scanner.units.count)
        result.sort {
            let a = $0.range, b = $1.range
            return a.location != b.location ? a.location < b.location : a.length > b.length
        }
        return result
    }

    // MARK: - Scanner

    private struct Delimiter {
        var char: UInt16
        var start: Int
        var count: Int
        let original: Int
        let canOpen: Bool
        let canClose: Bool
    }

    private struct Scanner {
        let text: String
        let units: [UInt16]
        /// Links to entries by where they start.
        let entries: [Int: EntryLinks.Link]
        /// The reference definitions a `[text][label]` may use (none on a definition's own line).
        let references: [String: String]

        init(_ text: String) {
            self.text = text
            units = Array(text.utf16)
            var entries: [Int: EntryLinks.Link] = [:]
            for link in EntryLinks.links(in: text) { entries[link.range.location] = link }
            self.entries = entries
            let definitions = NoteInline.referenceDefinitions
            references = definitions.isEmpty || NoteInline.referenceDefinition(in: text) != nil ? [:] : definitions
        }

        func string(_ lower: Int, _ upper: Int) -> String {
            String(utf16CodeUnits: Array(units[lower..<upper]), count: upper - lower)
        }

        func scan(_ lower: Int, _ upper: Int) -> [Span] {
            var spans: [Span] = []
            var delimiters: [Delimiter] = []
            var i = lower
            while i < upper {
                let c = units[i]
                if let link = entries[i], link.range.location + link.range.length <= upper {
                    let end = link.range.location + link.range.length
                    let label = labelEnd(i, upper) ?? (i + 1)
                    spans.append(Span(kind: .entryLink, content: NSRange(location: i + 1, length: label - i - 1),
                                      markers: [NSRange(location: i, length: 1), NSRange(location: label, length: end - label)],
                                      destination: string(label + 2, end - 1), entryID: link.id))
                    i = end
                    continue
                }
                switch c {
                case 0x5C: // \
                    if i + 1 < upper, Self.isASCIIPunctuation(units[i + 1]) {
                        spans.append(Span(kind: .escape, content: NSRange(location: i + 1, length: 1), markers: [NSRange(location: i, length: 1)]))
                        i += 2
                    } else {
                        i += 1
                    }
                case 0x60: // `
                    let n = runLength(i, upper)
                    if let close = closingTicks(i + n, upper, count: n) {
                        spans.append(Span(kind: .code, content: NSRange(location: i + n, length: close - i - n),
                                          markers: [NSRange(location: i, length: n), NSRange(location: close, length: n)],
                                          delimiter: String(repeating: "`", count: n)))
                        i = close + n
                    } else {
                        i += n
                    }
                case 0x24: // $
                    let n = runLength(i, upper)
                    if n <= 2, let close = mathClose(i + n, upper, count: n) {
                        spans.append(Span(kind: .math, content: NSRange(location: i + n, length: close - i - n),
                                          markers: [NSRange(location: i, length: n), NSRange(location: close, length: n)],
                                          delimiter: String(repeating: "$", count: n)))
                        i = close + n
                    } else {
                        i += n
                    }
                case 0x21 where i + 1 < upper && units[i + 1] == 0x5B: // ![
                    if let link = link(i + 1, upper) {
                        spans.append(Span(kind: .image, content: NSRange(location: i + 2, length: link.labelEnd - i - 2),
                                          markers: [NSRange(location: i, length: 2), NSRange(location: link.labelEnd, length: link.end - link.labelEnd)],
                                          destination: link.destination))
                        i = link.end
                    } else {
                        i += 2
                    }
                case 0x5B: // [
                    if let link = link(i, upper) {
                        spans.append(Span(kind: .link, content: NSRange(location: i + 1, length: link.labelEnd - i - 1),
                                          markers: [NSRange(location: i, length: 1), NSRange(location: link.labelEnd, length: link.end - link.labelEnd)],
                                          destination: link.destination))
                        // The text of a link has marks of its own; none runs out of it.
                        spans += scan(i + 1, link.labelEnd)
                        i = link.end
                    } else if let end = footnote(i, upper) {
                        spans.append(Span(kind: .footnote, content: NSRange(location: i + 2, length: end - i - 3),
                                          markers: [NSRange(location: i, length: 2), NSRange(location: end - 1, length: 1)],
                                          destination: string(i + 2, end - 1)))
                        i = end
                    } else if let reference = reference(i, upper) {
                        // `[text][label]`, `[text][]`, `[label]`: a link by a definition of the note; written back as it
                        // stands (`]` and the label are its tail).
                        spans.append(Span(kind: .link, content: NSRange(location: i + 1, length: reference.labelEnd - i - 1),
                                          markers: [NSRange(location: i, length: 1), NSRange(location: reference.labelEnd, length: reference.end - reference.labelEnd)],
                                          destination: reference.destination))
                        spans += scan(i + 1, reference.labelEnd)
                        i = reference.end
                    } else {
                        i += 1
                    }
                case 0x3C: // <
                    if let end = autolink(i, upper) {
                        spans.append(Span(kind: .autolink, content: NSRange(location: i + 1, length: end - i - 2),
                                          markers: [NSRange(location: i, length: 1), NSRange(location: end - 1, length: 1)],
                                          destination: string(i + 1, end - 1)))
                        i = end
                    } else if let element = htmlElement(i, upper) {
                        // `<u>x</u>`: its tags are its marks; the text between has marks of its own (not in `<code>`).
                        spans.append(element.span)
                        if element.span.kind != .code { spans += scan(element.span.content.location, NSMaxRange(element.span.content)) }
                        i = element.end
                    } else if let raw = rawHTML(i, upper) {
                        spans.append(Span(kind: .html, content: NSRange(location: i, length: raw.end - i), markers: [], destination: raw.kind))
                        i = raw.end
                    } else {
                        i += 1
                    }
                case 0x2A, 0x5F, 0x7E, 0x3D: // * _ ~ =
                    let n = runLength(i, upper)
                    if (c == 0x7E || c == 0x3D) && n != 2 { i += n; continue }
                    let (canOpen, canClose) = flanking(i, i + n, char: c)
                    if canOpen || canClose {
                        delimiters.append(Delimiter(char: c, start: i, count: n, original: n, canOpen: canOpen, canClose: canClose))
                    }
                    i += n
                case 0x26: // &
                    if let entity = entity(i, upper) {
                        spans.append(Span(kind: .entity, content: NSRange(location: i, length: entity.end - i), markers: [],
                                          destination: entity.character))
                        i = entity.end
                    } else {
                        i += 1
                    }
                case 0x68, 0x48, 0x77, 0x57, 0x6D, 0x4D: // h H w W m M
                    if let end = bareURL(i, upper) {
                        spans.append(Span(kind: .bareURL, content: NSRange(location: i, length: end - i), markers: [], destination: string(i, end)))
                        i = end
                    } else {
                        i += 1
                    }
                default:
                    i += 1
                }
            }
            spans += Self.pair(&delimiters)
            return spans
        }

        // MARK: Pieces

        func runLength(_ i: Int, _ upper: Int) -> Int {
            var j = i
            while j < upper, units[j] == units[i] { j += 1 }
            return j - i
        }

        /// Where the closing run of exactly `count` backticks starts; nil when there is none (before a link to an entry).
        func closingTicks(_ from: Int, _ upper: Int, count: Int) -> Int? {
            var j = from
            while j < upper {
                if entries[j] != nil { return nil }
                if units[j] == 0x60 {
                    let m = runLength(j, upper)
                    if m == count { return j }
                    j += m
                } else {
                    j += 1
                }
            }
            return nil
        }

        /// Where the math opened by `count` dollar signs before `from` closes (nil: no math). Only in pairs: the next
        /// dollar sign must close it. `$`: no whitespace right inside either sign, and no digit right after the closing
        /// one, so prices are no math (`$5 and $10`, `$5-$10`). `$$`: the next `$$`, something but spaces between.
        /// A backslash takes the next character along (`$\$$` is math holding `\$`).
        func mathClose(_ from: Int, _ upper: Int, count: Int) -> Int? {
            guard from < upper, count == 1 || count == 2 else { return nil }
            if count == 1, Self.isWhitespace(scalar(at: from)) { return nil }
            var j = from
            var hasContent = false
            while j < upper {
                if entries[j] != nil { return nil }
                let c = units[j]
                if c == 0x5C { j += 2; hasContent = true; continue }
                if c == 0x24 {
                    let m = runLength(j, upper)
                    guard m == count, j > from, hasContent else { return nil }
                    if count == 1 {
                        if Self.isWhitespace(scalar(before: j)) { return nil }
                        if j + 1 < upper, (0x30...0x39).contains(units[j + 1]) { return nil }
                    }
                    return j
                }
                if c != 0x20, c != 0x09 { hasContent = true }
                j += 1
            }
            return nil
        }

        /// The `]` that closes the `[` at `open` (nesting brackets, skipping escapes); nil when the line has none.
        func labelEnd(_ open: Int, _ upper: Int) -> Int? {
            var depth = 0
            var j = open
            while j < upper {
                let c = units[j]
                if c == 0x5C { j += 2; continue }
                if j > open, entries[j] != nil { return nil }
                if c == 0x5B { depth += 1 }
                if c == 0x5D {
                    depth -= 1
                    if depth == 0 { return j }
                }
                j += 1
            }
            return nil
        }

        /// `[label](destination "title")` from the `[` at `open`.
        func link(_ open: Int, _ upper: Int) -> (labelEnd: Int, destination: String, end: Int, destinationRange: Range<Int>)? {
            guard let close = labelEnd(open, upper), close + 1 < upper, units[close + 1] == 0x28 else { return nil }
            var j = close + 2
            func skipSpaces() { while j < upper, units[j] == 0x20 || units[j] == 0x09 { j += 1 } }
            skipSpaces()
            let destination: String
            let destinationStart = j
            if j < upper, units[j] == 0x3C {
                let start = j + 1
                j += 1
                while j < upper, units[j] != 0x3E, units[j] != 0x3C {
                    if units[j] == 0x5C { j += 1 }
                    j += 1
                }
                guard j < upper, units[j] == 0x3E else { return nil }
                destination = string(start, j)
                j += 1
            } else {
                let start = j
                var depth = 0
                while j < upper {
                    let c = units[j]
                    if c == 0x20 || c == 0x09 { break }
                    if c == 0x5C, j + 1 < upper { j += 2; continue }
                    if c == 0x28 { depth += 1 }
                    if c == 0x29 {
                        if depth == 0 { break }
                        depth -= 1
                    }
                    j += 1
                }
                destination = string(start, min(j, upper))
            }
            let destinationEnd = min(j, upper)
            skipSpaces()
            if j < upper, units[j] == 0x22 || units[j] == 0x27 || units[j] == 0x28 {
                let closer: UInt16 = units[j] == 0x28 ? 0x29 : units[j]
                j += 1
                while j < upper, units[j] != closer {
                    if units[j] == 0x5C { j += 1 }
                    j += 1
                }
                guard j < upper else { return nil }
                j += 1
                skipSpaces()
            }
            guard j < upper, units[j] == 0x29 else { return nil }
            return (close, destination, j + 1, destinationStart..<destinationEnd)
        }

        /// `[text][label]`, `[text][]` or `[label]` from the `[` at `open` whose label is defined (`references`): where
        /// its text ends, its address and its end. A label holds no unescaped bracket; `[^…]` is no label.
        func reference(_ open: Int, _ upper: Int) -> (labelEnd: Int, destination: String, end: Int)? {
            guard !references.isEmpty, let close = labelEnd(open, upper), close > open + 1 else { return nil }
            func label(_ lower: Int, _ end: Int) -> String? {
                var j = lower
                while j < end {
                    if units[j] == 0x5C { j += 2; continue }
                    if units[j] == 0x5B || units[j] == 0x5D { return nil }
                    j += 1
                }
                let raw = string(lower, end)
                return raw.hasPrefix("^") || raw.trimmingCharacters(in: .whitespaces).isEmpty ? nil : raw
            }
            if close + 1 < upper, units[close + 1] == 0x5B {
                var k = close + 2
                while k < upper, units[k] != 0x5D {
                    if units[k] == 0x5C { k += 1 } else if units[k] == 0x5B { return nil }
                    k += 1
                }
                guard k < upper else { return nil }
                // `[text][]`: the text is the label.
                let name = k == close + 2 ? label(open + 1, close) : label(close + 2, k)
                guard let name, let destination = references[NoteInline.normalizedLabel(name)] else { return nil }
                return (close, destination, k + 1)
            }
            guard let name = label(open + 1, close), let destination = references[NoteInline.normalizedLabel(name)] else { return nil }
            return (close, destination, close + 1)
        }

        /// An entity (`&amp;`, `&#39;`, `&#x1F600;`) from the `&` at `open`: its end after `;` and the character it
        /// stands for. Every name of HTML5 (`HTMLEntities`) and every number (`entityCharacter`).
        func entity(_ open: Int, _ upper: Int) -> (end: Int, character: String)? {
            var j = open + 1
            while j < upper, j - open <= 33, Self.isASCIIAlphanumeric(units[j]) || units[j] == 0x23 { j += 1 }
            guard j < upper, units[j] == 0x3B, j > open + 1 else { return nil }
            let name = string(open + 1, j)
            guard let character = NoteInline.entityCharacter(name) else { return nil }
            return (j + 1, character)
        }

        // MARK: HTML

        /// A tag (CommonMark's open or closing tag) from the `<` at `open`: its end after `>`, its name as written, its
        /// attributes (names lower case, values without quotes).
        struct Tag {
            var end: Int
            var name: String
            var closing: Bool
            var selfClosing: Bool
            var attributes: [String: String]
        }

        static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A }

        func htmlTag(_ open: Int, _ upper: Int) -> Tag? {
            var j = open + 1
            guard j < upper else { return nil }
            var closing = false
            if units[j] == 0x2F { closing = true; j += 1 }
            guard j < upper, Self.isASCIILetter(units[j]) else { return nil }
            let nameStart = j
            while j < upper, Self.isASCIIAlphanumeric(units[j]) || units[j] == 0x2D { j += 1 }
            let name = string(nameStart, j)
            if closing {
                while j < upper, Self.isSpace(units[j]) { j += 1 }
                guard j < upper, units[j] == 0x3E else { return nil }
                return Tag(end: j + 1, name: name, closing: true, selfClosing: false, attributes: [:])
            }
            var attributes: [String: String] = [:]
            while true {
                let spaceStart = j
                while j < upper, Self.isSpace(units[j]) { j += 1 }
                guard j < upper, entries[j] == nil else { return nil }
                if units[j] == 0x3E { return Tag(end: j + 1, name: name, closing: false, selfClosing: false, attributes: attributes) }
                if units[j] == 0x2F {
                    guard j + 1 < upper, units[j + 1] == 0x3E else { return nil }
                    return Tag(end: j + 2, name: name, closing: false, selfClosing: true, attributes: attributes)
                }
                // An attribute: after whitespace, a name, maybe `=` and a value.
                guard j > spaceStart, Self.isASCIILetter(units[j]) || units[j] == 0x5F || units[j] == 0x3A else { return nil }
                let attributeStart = j
                while j < upper, Self.isASCIIAlphanumeric(units[j]) || units[j] == 0x5F || units[j] == 0x2E || units[j] == 0x3A || units[j] == 0x2D { j += 1 }
                let attribute = string(attributeStart, j).lowercased()
                var k = j
                while k < upper, Self.isSpace(units[k]) { k += 1 }
                guard k < upper, units[k] == 0x3D else {
                    if attributes[attribute] == nil { attributes[attribute] = "" }
                    continue
                }
                k += 1
                while k < upper, Self.isSpace(units[k]) { k += 1 }
                guard k < upper else { return nil }
                let quote = units[k]
                if quote == 0x22 || quote == 0x27 {
                    var m = k + 1
                    while m < upper, units[m] != quote { m += 1 }
                    guard m < upper else { return nil }
                    if attributes[attribute] == nil { attributes[attribute] = string(k + 1, m) }
                    j = m + 1
                } else {
                    var m = k
                    while m < upper, !Self.isSpace(units[m]), ![0x22, 0x27, 0x3D, 0x3C, 0x3E, 0x60].contains(units[m]) { m += 1 }
                    guard m > k else { return nil }
                    if attributes[attribute] == nil { attributes[attribute] = string(k, m) }
                    j = m
                }
            }
        }

        /// The kind of an HTML mark by its tag's name (lower case); nil for every other tag.
        static func elementKind(_ name: String) -> Kind? {
            switch name {
            case "b", "strong": .strong
            case "i", "em": .emphasis
            case "s", "del", "strike": .strikethrough
            case "mark": .highlight
            case "code": .code
            case "u": .underline
            case "sub": .lowered
            case "sup": .raised
            case "kbd": .keyboard
            case "a": .link
            default: nil
            }
        }

        /// `<u>x</u>` (and the other marks of `elementKind`) from the `<` at `open`: the span (its markers the two tags) and
        /// its end. Only with text between, and a closing tag written `</name>` with the name as the opening tag has it
        /// (else the tags are text, as typed); `<a>` only with an `href`.
        func htmlElement(_ open: Int, _ upper: Int) -> (span: Span, end: Int)? {
            guard let tag = htmlTag(open, upper), !tag.closing, !tag.selfClosing else { return nil }
            let lower = tag.name.lowercased()
            guard let kind = Self.elementKind(lower) else { return nil }
            if kind == .link, tag.attributes["href"] == nil { return nil }
            var depth = 0
            var j = tag.end
            while j < upper {
                if let link = entries[j] { j = link.range.location + link.range.length; continue }
                let c = units[j]
                if c == 0x5C, kind != .code { j += 2; continue }
                if c == 0x60, kind != .code {
                    // A code span's backticks hide what is in them.
                    let n = runLength(j, upper)
                    j = closingTicks(j + n, upper, count: n).map { $0 + n } ?? (j + n)
                    continue
                }
                if c == 0x3C, let inner = htmlTag(j, upper) {
                    if inner.name.lowercased() == lower {
                        if inner.closing {
                            if depth == 0 {
                                guard string(j, inner.end) == "</" + tag.name + ">", j > tag.end else { return nil }
                                let span = Span(kind: kind, content: NSRange(location: tag.end, length: j - tag.end),
                                                markers: [NSRange(location: open, length: tag.end - open), NSRange(location: j, length: inner.end - j)],
                                                delimiter: string(open, tag.end), destination: tag.attributes["href"])
                                return (span, inner.end)
                            }
                            depth -= 1
                        } else if !inner.selfClosing {
                            depth += 1
                        }
                    }
                    j = inner.end
                    continue
                }
                j += 1
            }
            return nil
        }

        /// Raw HTML from the `<` at `open` (CommonMark's inline HTML): a tag, a comment (`<!-- … -->`, `<!-->`), a
        /// processing instruction (`<? … ?>`), a declaration (`<!DOCTYPE …>`) or `<![CDATA[ … ]]>`. Its end and its kind:
        /// "comment", "br" or "tag".
        func rawHTML(_ open: Int, _ upper: Int) -> (end: Int, kind: String)? {
            guard open + 1 < upper else { return nil }
            func has(_ prefix: String, at index: Int) -> Bool {
                let p = Array(prefix.utf16)
                guard index + p.count <= upper else { return false }
                for (k, unit) in p.enumerated() where units[index + k] != unit { return false }
                return true
            }
            func find(_ needle: String, from index: Int) -> Int? {
                let n = Array(needle.utf16)
                var j = index
                while j + n.count <= upper {
                    if entries[j] != nil { return nil }
                    if has(needle, at: j) { return j + n.count }
                    j += 1
                }
                return nil
            }
            switch units[open + 1] {
            case 0x21: // !
                if has("<!-->", at: open) { return (open + 5, "comment") }
                if has("<!--->", at: open) { return (open + 6, "comment") }
                if has("<!--", at: open) { return find("-->", from: open + 4).map { ($0, "comment") } }
                if has("<![CDATA[", at: open) { return find("]]>", from: open + 9).map { ($0, "tag") } }
                guard open + 2 < upper, Self.isASCIILetter(units[open + 2]) else { return nil }
                return find(">", from: open + 2).map { ($0, "tag") }
            case 0x3F: // ?
                return find("?>", from: open + 2).map { ($0, "tag") }
            default:
                guard let tag = htmlTag(open, upper) else { return nil }
                return (tag.end, !tag.closing && tag.name.lowercased() == "br" ? "br" : "tag")
            }
        }

        /// `[^label]` from the `[` at `open`: the end after `]`.
        func footnote(_ open: Int, _ upper: Int) -> Int? {
            guard open + 2 < upper, units[open + 1] == 0x5E else { return nil }
            var j = open + 2
            while j < upper, units[j] != 0x5D {
                if units[j] == 0x20 || units[j] == 0x09 || units[j] == 0x5B { return nil }
                j += 1
            }
            guard j < upper, j > open + 2 else { return nil }
            return j + 1
        }

        /// `<scheme:…>` or `<name@host>` from the `<` at `open`: the end after `>`.
        func autolink(_ open: Int, _ upper: Int) -> Int? {
            var j = open + 1
            var hasColon = false, hasAt = false
            // Scheme: a letter, then 1–31 letters, digits, "+", ".", "-", then ":".
            var k = j
            while k < upper, Self.isASCIIAlphanumeric(units[k]) || units[k] == 0x2B || units[k] == 0x2E || units[k] == 0x2D { k += 1 }
            if k < upper, units[k] == 0x3A, k - j >= 2, k - j <= 32, Self.isASCIILetter(units[j]) { hasColon = true }
            while j < upper {
                let c = units[j]
                if c == 0x3E { break }
                if c == 0x3C || c == 0x20 || c == 0x09 || entries[j] != nil { return nil }
                if c == 0x40 { hasAt = true }
                j += 1
            }
            guard j < upper, j > open + 1, hasColon || hasAt else { return nil }
            if !hasColon {
                // An e-mail address: no backslash, something before and after the "@".
                let body = string(open + 1, j)
                let parts = body.split(separator: "@", omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !body.contains("\\") else { return nil }
            }
            return j + 1
        }

        /// A bare address (`https://`, `http://`, `www.`, `mailto:`) from `start`, at the start of a word: its end, trailing
        /// punctuation and an unbalanced ")" left out.
        func bareURL(_ start: Int, _ upper: Int) -> Int? {
            if start > 0 {
                let before = units[start - 1]
                let allowed = before == 0x2A || before == 0x5F || before == 0x7E || before == 0x28
                guard allowed || Self.isWhitespace(scalar(before: start)) else { return nil }
            }
            func has(_ prefix: String) -> Bool {
                let p = Array(prefix.utf16)
                guard start + p.count <= upper else { return false }
                for (k, unit) in p.enumerated() where Self.lowercased(units[start + k]) != unit { return false }
                return true
            }
            let prefixLength: Int
            if has("https://") { prefixLength = 8 } else if has("http://") { prefixLength = 7 } else if has("www.") { prefixLength = 4 }
            else if has("mailto:") { prefixLength = 7 } else { return nil }
            var j = start + prefixLength
            while j < upper {
                let c = units[j]
                if c == 0x3C || entries[j] != nil { break }
                // A line's end too: a paragraph's text may carry its newline (opening a note), which is no part of it.
                if c < 0x80 ? (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C) : Self.isWhitespace(scalar(at: j)) { break }
                j += 1
            }
            // Trailing punctuation is no part of it; a ")" only when it closes a "(" of the address.
            while j > start + prefixLength {
                let last = units[j - 1]
                if [0x3F, 0x21, 0x2E, 0x2C, 0x3A, 0x2A, 0x5F, 0x7E, 0x27, 0x22, 0x3B].contains(last) { j -= 1; continue }
                if last == 0x29 {
                    var open = 0, close = 0
                    for k in start..<j { if units[k] == 0x28 { open += 1 } else if units[k] == 0x29 { close += 1 } }
                    if close > open { j -= 1; continue }
                }
                break
            }
            guard j > start + prefixLength, Self.isASCIIAlphanumeric(units[start + prefixLength]) else { return nil }
            return j
        }

        // MARK: Flanking

        func scalar(before index: Int) -> Unicode.Scalar? {
            guard index > 0 else { return nil }
            let c = units[index - 1]
            if UTF16.isTrailSurrogate(c), index >= 2, UTF16.isLeadSurrogate(units[index - 2]) {
                return Unicode.Scalar(0x10000 + ((UInt32(units[index - 2]) - 0xD800) << 10) + (UInt32(c) - 0xDC00))
            }
            return Unicode.Scalar(c)
        }

        func scalar(at index: Int) -> Unicode.Scalar? {
            guard index < units.count else { return nil }
            let c = units[index]
            if UTF16.isLeadSurrogate(c), index + 1 < units.count, UTF16.isTrailSurrogate(units[index + 1]) {
                return Unicode.Scalar(0x10000 + ((UInt32(c) - 0xD800) << 10) + (UInt32(units[index + 1]) - 0xDC00))
            }
            return Unicode.Scalar(c)
        }

        /// Whether the run `[start, end)` of `char` may open and may close (CommonMark 0.31, 6.2). The start and the
        /// end of the line count as whitespace.
        func flanking(_ start: Int, _ end: Int, char: UInt16) -> (Bool, Bool) {
            let before = scalar(before: start), after = scalar(at: end)
            let beforeSpace = Self.isWhitespace(before), afterSpace = Self.isWhitespace(after)
            let beforePunct = Self.isPunctuation(before), afterPunct = Self.isPunctuation(after)
            let left = !afterSpace && (!afterPunct || beforeSpace || beforePunct)
            let right = !beforeSpace && (!beforePunct || afterSpace || afterPunct)
            if char == 0x5F {
                return (left && (!right || beforePunct), right && (!left || afterPunct))
            }
            return (left, right)
        }

        // MARK: Pairing

        /// CommonMark's "process emphasis": closers from left to right, each with the nearest opener of its kind.
        static func pair(_ delimiters: inout [Delimiter]) -> [Span] {
            var spans: [Span] = []
            var c = 0
            while c < delimiters.count {
                let closer = delimiters[c]
                guard closer.canClose, closer.count > 0 else { c += 1; continue }
                var o = c - 1
                var found = false
                while o >= 0 {
                    let opener = delimiters[o]
                    if opener.char == closer.char, opener.canOpen, opener.count > 0 {
                        let simple = closer.char == 0x7E || closer.char == 0x3D
                        // The rule of three: a run that may both open and close pairs only when the lengths add up to
                        // no multiple of 3, unless both are.
                        let three = !simple && (opener.canClose || closer.canOpen)
                            && (opener.original + closer.original) % 3 == 0
                            && !(opener.original % 3 == 0 && closer.original % 3 == 0)
                        if !three { found = true; break }
                    }
                    o -= 1
                }
                guard found else {
                    if !closer.canOpen { delimiters[c].count = 0 }
                    c += 1
                    continue
                }
                let opener = delimiters[o]
                let char = closer.char
                let use: Int
                let kind: Kind
                switch char {
                case 0x7E: use = 2; kind = .strikethrough
                case 0x3D: use = 2; kind = .highlight
                default:
                    use = opener.count >= 2 && closer.count >= 2 ? 2 : 1
                    kind = use == 2 ? .strong : .emphasis
                }
                let open = NSRange(location: opener.start + opener.count - use, length: use)
                let close = NSRange(location: closer.start, length: use)
                let contentStart = open.location + use
                spans.append(Span(kind: kind, content: NSRange(location: contentStart, length: close.location - contentStart),
                                  markers: [open, close],
                                  delimiter: String(repeating: Character(Unicode.Scalar(char)!), count: use)))
                delimiters[o].count -= use
                delimiters[c].start += use
                delimiters[c].count -= use
                for k in (o + 1)..<c { delimiters[k].count = 0 }
                if delimiters[c].count == 0 { c += 1 }
            }
            return spans
        }

        // MARK: Characters

        static func isWhitespace(_ scalar: Unicode.Scalar?) -> Bool {
            guard let scalar else { return true }
            switch scalar.value {
            case 0x09, 0x0A, 0x0C, 0x0D, 0x20: return true
            default: return scalar.properties.generalCategory == .spaceSeparator
            }
        }

        static func isPunctuation(_ scalar: Unicode.Scalar?) -> Bool {
            guard let scalar else { return false }
            if scalar.value < 0x80 { return isASCIIPunctuation(UInt16(scalar.value)) }
            switch scalar.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
                 .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
                return true
            default:
                return false
            }
        }

        static func isASCIIPunctuation(_ c: UInt16) -> Bool {
            (0x21...0x2F).contains(c) || (0x3A...0x40).contains(c) || (0x5B...0x60).contains(c) || (0x7B...0x7E).contains(c)
        }

        static func isASCIILetter(_ c: UInt16) -> Bool { (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }
        static func isASCIIAlphanumeric(_ c: UInt16) -> Bool { isASCIILetter(c) || (0x30...0x39).contains(c) }
        static func lowercased(_ c: UInt16) -> UInt16 { (0x41...0x5A).contains(c) ? c + 0x20 : c }
    }

    // MARK: - Writing marks

    /// The kinds of marks the editor shows as formatting (`Trait.code` letters for `.noteMarkOrder`).
    enum Trait: Character, CaseIterable {
        case strong = "b", emphasis = "i", strike = "s", highlight = "h", code = "c", link = "l"
        /// `<u>`, `<sub>`, `<sup>`, `<kbd>`.
        case underline = "u", lowered = "d", raised = "p", keyboard = "k"
    }

    /// A `[text](url)` link around runs: which link it is (runs of one link share it, two links side by side differ)
    /// and what follows its text as written, `](url "title")` without the `]`: `(url "title")`.
    struct LinkMark: Hashable {
        var id: String
        var tail: String
        /// An image with a web address (`![alt](https://…)`), shown as a link to it: written with `![`.
        var image = false
        /// An HTML link (`<a href="u">text</a>`): `tail` is its opening tag as written, `</a>` closes it.
        var html = false
    }

    /// A piece of text with the traits the editor gives it, and the delimiters it was read with.
    struct StyledRun: Equatable {
        var text: String
        var bold = false
        var italic = false
        /// `**` or `__`.
        var strong = "**"
        /// `*` or `_`.
        var emphasis = "*"
        /// Where bold and italic begin together: italic is the outer one (`_**x**_`), not bold (`**_x_**`).
        var emphasisOutside = false
        /// `~~…~~`.
        var strike = false
        /// `==…==`.
        var highlight = false
        /// The backticks of a code span around it; nil: no code.
        var code: String?
        /// The marks around it as read, outer to inner (`**~~x~~**` is strong, strike): which is outside where
        /// several begin together. Empty: the default order (link, strong, emphasis, strike, highlight; code inside).
        var order: [Trait] = []
        /// The `[…](…)` link the run is text of; nil: none.
        var link: LinkMark?
        /// Characters read with a backslash in front (`\*`, `\[`): written back with it (ASCII punctuation only).
        var escaped = false
        /// Characters read from an entity (`&amp;` shown as "&"): written back as it (each character that is still the
        /// entity's).
        var entity: String?
        /// The mark struck-through text was written with: `~~`, or a tag (`<s>`, `<del>`).
        var strikeMark = "~~"
        /// The mark highlighted text was written with: `==`, or `<mark>`.
        var highlightMark = "=="
        /// The opening tags of `<u>`, `<sub>`, `<sup>` and `<kbd>` around the text as written; nil: none.
        var underline: String?
        var lowered: String?
        var raised: String?
        var keyboard: String?

        var traits: [Trait] {
            var result: [Trait] = []
            if link != nil { result.append(.link) }
            if bold { result.append(.strong) }
            if italic { result.append(.emphasis) }
            if strike { result.append(.strike) }
            if highlight { result.append(.highlight) }
            if code != nil { result.append(.code) }
            if underline != nil { result.append(.underline) }
            if lowered != nil { result.append(.lowered) }
            if raised != nil { result.append(.raised) }
            if keyboard != nil { result.append(.keyboard) }
            return result
        }
    }

    private enum Mark: Equatable {
        case strong(String), emphasis(String), strike(String), highlight(String), code(String), link(LinkMark)
        /// `<u>`, `<sub>`, `<sup>`, `<kbd>` with their opening tag as written.
        case tag(Trait, String)

        var isEmphasis: Bool { if case .emphasis = self { true } else { false } }
        var isCode: Bool { if case .code = self { true } else { false } }
        var isLink: Bool { if case .link = self { true } else { false } }
        /// Written as HTML tags: no flanking rules, whitespace inside is fine.
        var isHTML: Bool { delimiter.hasPrefix("<") }
        var trait: Trait {
            switch self {
            case .strong: .strong
            case .emphasis: .emphasis
            case .strike: .strike
            case .highlight: .highlight
            case .code: .code
            case .link: .link
            case .tag(let trait, _): trait
            }
        }
        var delimiter: String {
            switch self {
            case .strong(let d), .emphasis(let d), .code(let d), .strike(let d), .highlight(let d), .tag(_, let d): d
            case .link(let link): link.html ? link.tail : link.image ? "![" : "["
            }
        }
        /// What closes it: the delimiter again; a link's `]` and its address as written; a tag's closing tag.
        func closer(_ token: String) -> String {
            if case .link(let link) = self { return link.html ? "</a>" : "]" + link.tail }
            return token.hasPrefix("<") ? NoteInline.closingTag(for: token) : token
        }
    }

    /// The closing tag of an opening tag as written (`<B class="x">` → `</B>`).
    static func closingTag(for open: String) -> String {
        "</" + String(open.dropFirst().prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) + ">"
    }

    /// Backticks for a code span holding `text`: `preferred` unless the text has a run of exactly that many, else
    /// the fewest it has no run of.
    static func codeDelimiter(for text: String, preferred: String) -> String {
        // `<code>` is closed by its tag, whatever backticks it holds.
        if preferred.hasPrefix("<") { return preferred }
        var runs = Set<Int>()
        var count = 0
        for unit in text.utf16 {
            if unit == 0x60 { count += 1 } else { if count > 0 { runs.insert(count) }; count = 0 }
        }
        if count > 0 { runs.insert(count) }
        let wanted = max(1, preferred.count)
        if !runs.contains(wanted) { return String(repeating: "`", count: wanted) }
        var n = 1
        while runs.contains(n) { n += 1 }
        return String(repeating: "`", count: n)
    }

    /// The runs as Markdown: bold, italic, struck through, highlighted, code and links as marks around them, each
    /// written with its own delimiter (a link: `[` and `](url)` as it was read). Only what changes is closed and opened; a mark that ends closes the ones opened
    /// inside it. Marks open after leading whitespace (a run of whitespace opens nothing but code). Where two begin
    /// together, the one that lasts longer is outside; at equal length the order read (`StyledRun.order`). Code is
    /// always innermost (nothing inside a code span is a mark). `_`/`__` become `*`/`**` where a letter or digit
    /// stands right outside (an underscore would not be a mark there). - Parameter closes: false leaves marks open
    /// at the end (text cut off at the cursor).
    static func markdown(_ input: [StyledRun], closes: Bool = true) -> String {
        var runs: [StyledRun] = []
        for var run in input where !run.text.isEmpty {
            if !run.bold { run.strong = "**" }
            if !run.italic { run.emphasis = "*" }
            if !run.strike { run.strikeMark = "~~" }
            if !run.highlight { run.highlightMark = "==" }
            if !(run.bold && run.italic) { run.emphasisOutside = false }
            if let code = run.code { run.code = codeDelimiter(for: run.text, preferred: code) }
            if run.traits.count < 2 { run.order = [] }
            if var last = runs.last, last.bold == run.bold, last.italic == run.italic, last.strong == run.strong,
               last.emphasis == run.emphasis, last.emphasisOutside == run.emphasisOutside, last.strike == run.strike,
               last.highlight == run.highlight, last.code == run.code, last.order == run.order, last.link == run.link,
               last.escaped == run.escaped, last.entity == run.entity, last.strikeMark == run.strikeMark,
               last.highlightMark == run.highlightMark, last.underline == run.underline, last.lowered == run.lowered,
               last.raised == run.raised, last.keyboard == run.keyboard {
                last.text += run.text
                if let code = last.code { last.code = codeDelimiter(for: last.text, preferred: code) }
                runs[runs.count - 1] = last
            } else {
                runs.append(run)
            }
        }
        func marks(_ run: StyledRun) -> [Mark] {
            (run.bold ? [.strong(run.strong)] : []) + (run.italic ? [.emphasis(run.emphasis)] : [])
                + (run.strike ? [.strike(run.strikeMark)] : []) + (run.highlight ? [.highlight(run.highlightMark)] : [])
                + (run.code.map { [.code($0)] } ?? []) + (run.link.map { [.link($0)] } ?? [])
                + (run.underline.map { [.tag(.underline, $0)] } ?? []) + (run.lowered.map { [.tag(.lowered, $0)] } ?? [])
                + (run.raised.map { [.tag(.raised, $0)] } ?? []) + (run.keyboard.map { [.tag(.keyboard, $0)] } ?? [])
        }
        let runMarks = runs.map(marks)
        // The text of a link whose square brackets would not pair (one typed into it, or a link put in with one) has
        // them escaped, so none ends the link; brackets read as they pair stay as written (`[a [b] c](u)`). A
        // backslash at its end is doubled (it would escape the closing `]`).
        var escapesBrackets = [Bool](repeating: false, count: runs.count)
        var doublesBackslash = [Bool](repeating: false, count: runs.count)
        var first = 0
        while first < runs.count {
            // An HTML link's text needs no escapes: `</a>` ends it.
            guard let link = runs[first].link, !link.html else { first += 1; continue }
            var end = first
            while end < runs.count, runs[end].link == link { end += 1 }
            var depth = 0, broken = false
            for r in first..<end where !runs[r].escaped {
                for unit in runs[r].text.utf16 {
                    if unit == 0x5B { depth += 1 } else if unit == 0x5D { depth -= 1; if depth < 0 { broken = true } }
                }
            }
            if broken || depth != 0 {
                for r in first..<end where !runs[r].escaped && runs[r].code == nil { escapesBrackets[r] = true }
            }
            if let last = (first..<end).last(where: { runs[$0].code == nil }), !runs[last].escaped {
                let slashes = runs[last].text.utf16.reversed().prefix { $0 == 0x5C }.count
                if slashes % 2 == 1 { doublesBackslash[last] = true }
            }
            first = end
        }
        func written(_ index: Int) -> String {
            let run = runs[index]
            if let entity = run.entity, let character = entityCharacter(entity) {
                // Only a character that is still the entity's is written as the entity (a replacement typed over it is not).
                return run.text.map { String($0) == character ? entity : String($0) }.joined()
            }
            if run.escaped {
                var text = ""
                for character in run.text {
                    if let ascii = character.asciiValue, Scanner.isASCIIPunctuation(UInt16(ascii)) { text.append("\\") }
                    text.append(character)
                }
                return text
            }
            var text = run.text
            if escapesBrackets[index] { text = escapeLinkText(text) }
            if doublesBackslash[index] { text += "\\" }
            return text
        }
        /// How long `mark` lasts from run `index` (UTF-16 units) and the run after it.
        func extent(_ mark: Mark, from index: Int) -> (length: Int, next: Int) {
            var j = index, length = 0
            while j < runs.count, runMarks[j].contains(mark) { length += runs[j].text.utf16.count; j += 1 }
            return (length, j)
        }
        /// Which of two marks beginning together with the same length is outside: the order read, else strong,
        /// emphasis (or the other way round, `emphasisOutside`), strike, highlight.
        func rank(_ mark: Mark, in run: StyledRun) -> Int {
            if let index = run.order.firstIndex(of: mark.trait) { return index }
            switch mark {
            case .link: return 9
            case .strong: return run.emphasisOutside ? 11 : 10
            case .emphasis: return run.emphasisOutside ? 10 : 11
            case .strike: return 12
            case .highlight: return 13
            case .code: return 14
            case .tag(let trait, _): return 15 + ([Trait.underline, .lowered, .raised, .keyboard].firstIndex(of: trait) ?? 0)
            }
        }
        func isWordCharacter(_ character: Character?) -> Bool {
            guard let character else { return false }
            return character.isLetter || character.isNumber
        }
        var out = ""
        var open: [(mark: Mark, token: String)] = []
        for (index, run) in runs.enumerated() {
            let wanted = runMarks[index]
            let blank = run.text.allSatisfy(\.isWhitespace)
            // Code, links and tags open on whitespace too (`[ x](u)` keeps its space inside).
            var new = wanted.filter { mark in !open.contains { $0.mark == mark } && (!blank || mark.isCode || mark.isLink || mark.isHTML) }
            // Nothing opens inside code: the code span closes first and opens again inside the new marks.
            var close = open.firstIndex { !wanted.contains($0.mark) }
            if new.contains(where: { !$0.isCode }), let code = open.firstIndex(where: { $0.mark.isCode }) {
                close = min(close ?? code, code)
            }
            if let first = close {
                for entry in open[first...].reversed() { out += entry.mark.closer(entry.token) }
                open.removeSubrange(first...)
                new = wanted.filter { mark in !open.contains { $0.mark == mark } && (!blank || mark.isCode || mark.isLink || mark.isHTML) }
            }
            let ordered = new.sorted { a, b in
                if a.isCode != b.isCode { return b.isCode }
                let ea = extent(a, from: index).length, eb = extent(b, from: index).length
                if ea != eb { return ea > eb }
                return rank(a, in: run) < rank(b, in: run)
            }
            for mark in ordered {
                var token = mark.delimiter
                if token.hasPrefix("_") {
                    let next = extent(mark, from: index).next
                    let after = next < runs.count ? runs[next].text.first : nil
                    if isWordCharacter(out.last) || isWordCharacter(after) {
                        token = String(repeating: "*", count: token.count)
                    }
                }
                out += token
                open.append((mark, token))
            }
            out += written(index)
        }
        if closes { for entry in open.reversed() { out += entry.mark.closer(entry.token) } }
        return out
    }

    /// A line as text to read (list previews, titles from the first line): the marks of bold, italic, struck
    /// through, highlighted and code left out, a `[text](url)` link only its text, footnote references (`[^1]`) and the
    /// backslash of escapes left out (a footnote's definition keeps its `[^1]:`), the rest as typed.
    static func plain(_ text: String) -> String {
        guard text.contains(where: { "*_~=`[\\&<".contains($0) }) else { return text }
        var hidden = IndexSet()
        var replaced: [Int: String] = [:]
        let source = Array(text.utf16)
        for span in spans(in: text) {
            switch span.kind {
            case .entity:
                hidden.insert(integersIn: span.content.location..<NSMaxRange(span.content))
                replaced[span.content.location] = span.destination
            case .link where span.markers.count == 2 && span.markers[1].length > 1 && source[span.markers[1].location + 1] == 0x5B:
                // `[text][ref]`, `[text][]`: its text (shortcut references `[x]` stay, they are mostly text).
                for marker in span.markers { hidden.insert(integersIn: marker.location..<(marker.location + marker.length)) }
            case .footnote:
                let end = NSMaxRange(span.range)
                let isDefinition = source[..<span.range.location].allSatisfy { $0 == 0x20 } && span.range.location <= 3
                    && end < source.count && source[end] == 0x3A
                if !isDefinition { hidden.insert(integersIn: span.range.location..<end) }
            case .strong, .emphasis, .strikethrough, .highlight, .code, .link, .escape, .underline, .lowered, .raised, .keyboard:
                for marker in span.markers { hidden.insert(integersIn: marker.location..<(marker.location + marker.length)) }
            case .html where span.destination == "comment":
                hidden.insert(integersIn: span.content.location..<NSMaxRange(span.content))
            default: continue
            }
        }
        guard !hidden.isEmpty else { return text }
        var units: [UInt16] = []
        for (i, unit) in text.utf16.enumerated() {
            if let character = replaced[i] { units.append(contentsOf: character.utf16) }
            if !hidden.contains(i) { units.append(unit) }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    // MARK: - Entities

    /// The named entities the editor shows as their character: every name of HTML5 (`HTMLEntities`); an unknown name
    /// stays as typed.
    static var namedEntities: [String: String] { HTMLEntities.table }

    /// The common ones (kept for reading pasted HTML elsewhere; the editor reads `HTMLEntities`).
    static let commonEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "copy": "©", "reg": "®",
        "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "laquo": "«", "raquo": "»", "bdquo": "„", "sbquo": "‚", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "deg": "°", "times": "×", "divide": "÷", "plusmn": "±", "middot": "·", "bull": "•", "para": "¶", "sect": "§",
        "frac12": "½", "frac14": "¼", "frac34": "¾", "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "eacute": "é",
        "egrave": "è", "agrave": "à", "ccedil": "ç", "check": "✓", "hearts": "♥", "star": "☆", "infin": "∞",
        "ne": "≠", "le": "≤", "ge": "≥", "asymp": "≈", "micro": "µ", "minus": "−", "prime": "′", "Prime": "″",
    ]

    /// The character of an entity as written (`&amp;`) or of its name (`amp`, `#39`, `#x1F600`), by CommonMark: every
    /// name of HTML5, a decimal number of up to 7 digits, a hexadecimal one of up to 6; `&#0;`, a surrogate or a number
    /// past Unicode is U+FFFD. Nil for an unknown name, a number written otherwise, and a control character (`&#10;`,
    /// `&NewLine;`, `&Tab;`): those stay as typed, a line break or tab would change the note's lines.
    static func entityCharacter(_ entity: String) -> String? {
        var name = Substring(entity)
        if name.hasPrefix("&") { name = name.dropFirst() }
        if name.hasSuffix(";") { name = name.dropLast() }
        guard !name.isEmpty else { return nil }
        func isControl(_ value: UInt32) -> Bool { value < 0x20 || value == 0x7F || (0x80..<0xA0).contains(value) }
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                let hex = digits.dropFirst()
                value = (1...6).contains(hex.count) && hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) ? UInt32(hex, radix: 16) : nil
            } else {
                value = (1...7).contains(digits.count) && digits.allSatisfy({ $0.isASCII && $0.isNumber }) ? UInt32(digits) : nil
            }
            guard let value else { return nil }
            if value == 0 || value > 0x10FFFF || (0xD800...0xDFFF).contains(value) { return "\u{FFFD}" }
            guard !isControl(value), let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        guard name.first?.isASCII == true, name.first?.isLetter == true, let character = HTMLEntities.table[String(name)],
              !character.unicodeScalars.contains(where: { isControl($0.value) }) else { return nil }
        return character
    }

    // MARK: - Link addresses

    /// The address of a link as written between `(` and `)`: as it is, or in `<…>` when it has spaces, angle
    /// brackets, backslashes or parentheses that do not pair (CommonMark would end it there).
    static func linkDestination(_ url: String) -> String {
        var depth = 0, balanced = true
        for character in url {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1; if depth < 0 { balanced = false } }
        }
        if depth != 0 { balanced = false }
        let plain = balanced && !url.isEmpty && !url.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\\" })
        if plain { return url }
        return "<" + url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "<", with: "\\<").replacingOccurrences(of: ">", with: "\\>") + ">"
    }

    /// An address as read (`Span.destination`) without its backslash escapes (a backslash before ASCII punctuation):
    /// what is opened.
    static func unescapeDestination(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        let units = Array(raw.utf16)
        var out: [UInt16] = []
        var i = 0
        while i < units.count {
            if units[i] == 0x5C, i + 1 < units.count, Scanner.isASCIIPunctuation(units[i + 1]) {
                out.append(units[i + 1])
                i += 2
            } else {
                out.append(units[i])
                i += 1
            }
        }
        return String(utf16CodeUnits: out, count: out.count)
    }

    /// The text of a link with its square brackets escaped, so none of them ends the link's text.
    static func escapeLinkText(_ text: String) -> String {
        text.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    /// A link's tail as written (`(url "title")`, `.noteLink`) with another address: the title and the spaces around
    /// stay as they were (Edit Link… that changes only the address). Nil when the tail is no link's.
    static func tail(_ tail: String, replacingDestinationWith url: String) -> String? {
        let text = "[x]" + tail
        let scanner = Scanner(text)
        guard let link = scanner.link(0, scanner.units.count), link.end == scanner.units.count else { return nil }
        let before = scanner.string(3, link.destinationRange.lowerBound)
        let after = scanner.string(link.destinationRange.upperBound, scanner.units.count)
        return before + linkDestination(url) + after
    }

    /// The HTML tag at `index` of a text (CommonMark's open or closing tag): its end (UTF-16), its name as written and
    /// whether it closes. Nil when none starts there.
    static func htmlTag(in text: String, at index: Int = 0) -> (end: Int, name: String, closing: Bool)? {
        let scanner = Scanner(text)
        guard index < scanner.units.count, scanner.units[index] == 0x3C, let tag = scanner.htmlTag(index, scanner.units.count) else { return nil }
        return (tag.end, tag.name, tag.closing)
    }

    private static let hrefPattern = try! NSRegularExpression(pattern: #"(\shref\s*=\s*)("[^"]*"|'[^']*'|[^\s"'=<>`]+)"#, options: .caseInsensitive)

    /// An `<a href>` tag as written with another address in its `href` (in double quotes, a `"` in it as `%22`); the rest
    /// of the tag stays.
    static func htmlLinkTag(_ tag: String, replacingHrefWith url: String) -> String {
        let ns = tag as NSString
        guard let match = hrefPattern.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return tag }
        let value = "\"" + url.replacingOccurrences(of: "\"", with: "%22") + "\""
        return ns.replacingCharacters(in: match.range(at: 2), with: value)
    }

    /// A text with its entities (`&amp;`, `&#39;`) as their characters (an HTML attribute's value: the address of `<a href>`).
    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[amp...]
            if let semicolon = tail.prefix(34).firstIndex(of: ";"), let character = entityCharacter(String(tail[..<tail.index(after: semicolon)])) {
                out += character
                rest = tail[tail.index(after: semicolon)...]
            } else {
                out += "&"
                rest = tail.dropFirst()
            }
        }
        return out + rest
    }

    /// `[text](url)` for a link put in.
    static func linkMarkdown(text: String, url: String) -> String {
        "[" + escapeLinkText(text) + "](" + linkDestination(url) + ")"
    }
}
