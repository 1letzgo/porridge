import Foundation

/// One line of a note. The note itself stays Markdown text (so sync, search, tags and summaries keep working);
/// the editor shows it as lines and turns it back into Markdown after every change.
struct NoteBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case paragraph
        /// 1 = Title, 2 = Heading, 3 = Subheading, 4–6 = Heading 4–6 (`####` to `######`).
        case heading(Int)
        case bullet
        case numbered
        case checklist(checked: Bool)
        case quote
        /// A line of a fenced code block, the fences ("```") included: kept exactly as typed, in a monospaced font.
        case code
    }

    var id = UUID()
    var kind: Kind = .paragraph
    /// Nesting level of list items.
    var indent = 0
    var text = ""
    /// How the line's mark was written where the editor's own form differs, so it is written back the same: a
    /// bullet's `* ` or `+ ` (or `-` with more spaces), a numbered item's delimiter and space after the number (`) `),
    /// a quote's `>` without its space (`>>`, `>x`) or with a tab. nil: `- `, `. `, `> `. A checklist has one only
    /// in a numbered list (`1. [ ] x`: its delimiter and spaces, `. `, `) `, and its list's `start`); else it is always
    /// written `- [ ] ` / `- [x] ` (the form `Todos.subtasks` reads).
    var marker: String?
    /// A numbered item: the number its list starts with (nil: 1). `parse(line:)` gives the line's own number; a text
    /// read as a whole (`NoteMarkdown.attributed`) gives every item of a list the number of its first item.
    var start: Int?
    /// A list item: the whitespace in front of it for each level of its list as written (level 1 first: `"    "`,
    /// `"\t"`, `"   "`), so a list indented with four spaces or tabs is written back so. Empty: two spaces per level
    /// (a new list). A level deeper than the list had goes on by its first step (`indentation(for:)`).
    var indentWidths: [String] = []

    var isList: Bool {
        switch kind {
        case .bullet, .numbered, .checklist: true
        default: false
        }
    }

    static let maxIndent = 8

    private static func re(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
    private static let headingMark = re(#"^(#{1,6})[ \t]+(.*)$"#)
    private static let checklistMark = re(#"^([ \t]*)[-*+][ \t]+\[([ xX])\](?:[ \t]+(.*))?$"#)
    private static let numberedChecklistMark = re(#"^([ \t]*)(\d{1,3})([.)][ \t]+)\[([ xX])\](?:[ \t]+(.*))?$"#)
    private static let bulletMark = re(#"^([ \t]*)([-*+][ \t]+)(.*)$"#)
    private static let numberMark = re(#"^([ \t]*)(\d{1,3})([.)][ \t]+)(.*)$"#)
    private static let quoteMark = re(#"^>([ \t]?)(.*)$"#)

    /// One Markdown line as a block. Anything that is no list, heading or quote stays a plain line.
    static func parse(line: String) -> NoteBlock {
        let ns = line as NSString
        let whole = NSRange(location: 0, length: ns.length)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String {
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : ns.substring(with: range)
        }
        func level(_ space: String) -> Int {
            min(maxIndent, space.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
        }
        /// The whitespace of each level up to the line's: two spaces per level, the line's own as written.
        func widths(_ space: String) -> [String] {
            let depth = level(space)
            guard depth > 0 else { return [] }
            return (1..<depth).map { String(repeating: "  ", count: $0) } + [space]
        }
        if let m = headingMark.firstMatch(in: line, range: whole) {
            return NoteBlock(kind: .heading(group(m, 1).count), text: group(m, 2))
        }
        if let m = checklistMark.firstMatch(in: line, range: whole) {
            return NoteBlock(kind: .checklist(checked: group(m, 2) != " "), indent: level(group(m, 1)), text: group(m, 3),
                             indentWidths: widths(group(m, 1)))
        }
        if line.contains("["), let m = numberedChecklistMark.firstMatch(in: line, range: whole) {
            // A checklist in a numbered list (`1. [ ] x`): its number and delimiter are kept, its box ticks.
            let number = Int(group(m, 2)) ?? 1
            return NoteBlock(kind: .checklist(checked: group(m, 4) != " "), indent: level(group(m, 1)), text: group(m, 5),
                             marker: group(m, 3), start: number == 1 ? nil : number, indentWidths: widths(group(m, 1)))
        }
        if let m = bulletMark.firstMatch(in: line, range: whole) {
            let mark = group(m, 2)
            return NoteBlock(kind: .bullet, indent: level(group(m, 1)), text: group(m, 3), marker: mark == "- " ? nil : mark,
                             indentWidths: widths(group(m, 1)))
        }
        if let m = numberMark.firstMatch(in: line, range: whole) {
            let mark = group(m, 3), number = Int(group(m, 2)) ?? 1
            return NoteBlock(kind: .numbered, indent: level(group(m, 1)), text: group(m, 4), marker: mark == ". " ? nil : mark,
                             start: number == 1 ? nil : number, indentWidths: widths(group(m, 1)))
        }
        if let m = quoteMark.firstMatch(in: line, range: whole) {
            let space = group(m, 1)
            return NoteBlock(kind: .quote, text: group(m, 2), marker: space == " " ? nil : ">" + space)
        }
        return NoteBlock(text: line)
    }

    /// Every line as a block; lines of fenced code blocks (`NoteRichText.isFence`) are code, whatever they look like.
    static func parse(_ markdown: String) -> [NoteBlock] {
        var inFence = false
        return markdown.components(separatedBy: "\n").map { line in
            if NoteRichText.isFence(line) {
                inFence.toggle()
                return NoteBlock(kind: .code, text: line)
            }
            return inFence ? NoteBlock(kind: .code, text: line) : parse(line: line)
        }
    }

    /// The number shown for every numbered block (0 for the others); numbering restarts after any other block.
    static func numbers(for blocks: [NoteBlock]) -> [Int] {
        var counters: [Int: Int] = [:]
        // The same counting as `NoteMarkdown.next`: items at a level count on from their list's start, deeper levels
        // start over, and a paragraph that is no list ends every list.
        return blocks.map { NoteMarkdown.next(counters: &counters, kind: $0.countingKind, indent: $0.indent, start: $0.start) }
    }

    /// A checklist item in a numbered list (`1. [ ] x`).
    var isNumberedChecklist: Bool { Self.isNumberedChecklist(kind, marker: marker) }

    static func isNumberedChecklist(_ kind: Kind, marker: String?) -> Bool {
        if case .checklist = kind, let marker, numberMarker(marker) != nil { return true }
        return false
    }

    /// The kind a line counts as in numbering: a numbered checklist item is a numbered item.
    var countingKind: Kind { isNumberedChecklist ? .numbered : kind }

    /// The whitespace in front of a list item at `level`: its list's as written (`indentWidths`), a level deeper than
    /// it had going on by the list's first step; two spaces per level without.
    static func indentation(for level: Int, widths: [String]) -> String {
        guard level > 0 else { return "" }
        if level <= widths.count { return widths[level - 1] }
        guard let last = widths.last, let step = widths.first else { return String(repeating: "  ", count: level) }
        return last + String(repeating: step, count: level - widths.count)
    }

    /// The leading whitespace of a list line as written (`- a` has none).
    static func leadingSpace(_ line: String) -> String {
        String(line.prefix { $0 == " " || $0 == "\t" })
    }

    /// The Markdown mark in front of the text, including the indentation (a list mark as it was written, `marker`;
    /// the whitespace as written, `indentWidths`).
    func mark(number: Int) -> String {
        let space = Self.indentation(for: indent, widths: indentWidths)
        switch kind {
        case .paragraph: return ""
        case .heading(let level): return String(repeating: "#", count: level) + " "
        case .bullet: return space + (marker.flatMap(Self.bulletMarker) ?? "- ")
        case .numbered: return space + "\(number)" + (marker.flatMap(Self.numberMarker) ?? ". ")
        case .checklist(let checked):
            if let marker, let delimiter = Self.numberMarker(marker) { return space + "\(number)" + delimiter + (checked ? "[x] " : "[ ] ") }
            return space + (checked ? "- [x] " : "- [ ] ")
        case .quote: return marker.flatMap(Self.quoteMarker) ?? "> "
        case .code: return ""
        }
    }

    /// A kept mark only where it is one of its kind (a bullet's mark on a quote is not used).
    private static func bulletMarker(_ mark: String) -> String? {
        guard let first = mark.first, "-*+".contains(first), mark.count > 1, mark.dropFirst().allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        return mark
    }

    static func numberMarker(_ mark: String) -> String? {
        guard let first = mark.first, ".)".contains(first), mark.count > 1, mark.dropFirst().allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        return mark
    }

    private static func quoteMarker(_ mark: String) -> String? {
        mark == ">" || mark == ">\t" ? mark : nil
    }

    /// The written mark of a bullet, numbered item or quote line typed at a line's start (`* `, `1) `, `>`); nil
    /// for the editor's own form.
    static func written(_ kind: Kind, marker: String?) -> String? {
        guard let marker else { return nil }
        switch kind {
        case .bullet: return bulletMarker(marker)
        case .numbered, .checklist: return numberMarker(marker)
        case .quote: return quoteMarker(marker)
        default: return nil
        }
    }

    static func markdown(_ blocks: [NoteBlock]) -> String {
        let numbers = numbers(for: blocks)
        return blocks.enumerated().map { $1.mark(number: numbers[$0]) + $1.text }.joined(separator: "\n")
    }

}

extension NoteBlock.Kind {
    var isList: Bool {
        switch self {
        case .bullet, .numbered, .checklist: true
        default: false
        }
    }

    var headingLevel: Int {
        if case .heading(let level) = self { return level }
        return 0
    }
}
