import Foundation

/// Words, characters and reading time of a note's Markdown, counted on the text a reader sees: the marks of
/// headings, lists, checklists, quotes, bold, italic, struck through, highlighted and code, a link's address, the
/// fences of code blocks, a table's pipes and its row of dashes, dividers and images do not count; the text of a
/// link, the lines of code and a table's cells do. Details shows it ("1,234 words · 7,890 characters · 6 min
/// read"), counted when Details opens, never on each key press.
struct NoteTextStats: Equatable {
    var words = 0
    /// Characters (grapheme clusters: an emoji is one) without line breaks.
    var characters = 0
    /// Characters without spaces, tabs and line breaks.
    var charactersWithoutSpaces = 0

    /// Words a minute for the reading time.
    static let wordsPerMinute = 220

    init(words: Int = 0, characters: Int = 0, charactersWithoutSpaces: Int = 0) {
        self.words = words
        self.characters = characters
        self.charactersWithoutSpaces = charactersWithoutSpaces
    }

    /// The counts of a note's Markdown.
    init(markdown: String) {
        self.init(readable: Self.readableLines(markdown))
    }

    /// The counts of lines already read (`readableLines`).
    init(readable lines: [String]) {
        for line in lines {
            words += Self.wordCount(line)
            for character in line {
                characters += 1
                if !character.isWhitespace { charactersWithoutSpaces += 1 }
            }
        }
    }

    /// Minutes to read, rounded; 0 for less than half a minute.
    var minutes: Int {
        Int((Double(words) / Double(Self.wordsPerMinute)).rounded())
    }

    /// "6 min read", "<1 min read"; nil without words.
    var readingTime: String? {
        guard words > 0 else { return nil }
        return minutes < 1 ? String(localized: "<1 min read") : String(localized: "\(minutes) min read")
    }

    /// "1,234 words · 7,890 characters · 6 min read" (the reading time only with words).
    func summary(locale: Locale = .current) -> String {
        let wordCount = words.formatted(.number.locale(locale))
        let characterCount = characters.formatted(.number.locale(locale))
        var parts = [words == 1 ? String(localized: "\(wordCount) word") : String(localized: "\(wordCount) words"),
                     characters == 1 ? String(localized: "\(characterCount) character") : String(localized: "\(characterCount) characters")]
        if let readingTime { parts.append(readingTime) }
        return parts.joined(separator: " · ")
    }

    /// "6,543 without spaces".
    func withoutSpaces(locale: Locale = .current) -> String {
        String(localized: "\(charactersWithoutSpaces.formatted(.number.locale(locale))) without spaces")
    }

    // MARK: Reading the Markdown

    /// A heading's `#`s, a quote's `>`s (and a callout's `[!note]`), a list's or checklist's mark (a numbered
    /// checklist's `1. [ ]` too) at a line's start.
    private static let blockMark = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:>[ \t]?)*[ \t]*(?:\[![A-Za-z][A-Za-z0-9_-]*\][+-]?(?:[ \t]+|$)|#{1,6}(?:[ \t]+|$)|[-*+][ \t]+\[[ xX]\](?:[ \t]+|$)|[-*+](?:[ \t]+|$)|\d{1,9}[.)][ \t]+\[[ xX]\](?:[ \t]+|$)|\d{1,9}[.)](?:[ \t]+|$))?"#)
    /// The `===` under a Setext heading.
    private static let setextUnderline = try! NSRegularExpression(pattern: #"^ {0,3}=+[ \t]*$"#)

    /// The lines of a note as a reader sees them, without the empty ones.
    static func readableLines(_ markdown: String) -> [String] {
        var result: [String] = []
        var inCode = false
        for raw in markdown.components(separatedBy: "\n") {
            var line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if NoteRichText.isFence(line) {
                // The fence and its language are no text; the lines between them are, as they are.
                inCode.toggle()
                continue
            }
            if inCode {
                if !line.trimmingCharacters(in: .whitespaces).isEmpty { result.append(line) }
                continue
            }
            if NoteRichText.isDivider(line) || MarkdownTable.isDelimiterRow(line) || NoteImageRef(line: line) != nil { continue }
            // A reference link's definition (`[a]: https://…`) is no text.
            if NoteInline.referenceDefinition(in: line) != nil { continue }
            // The backslash of a hard line break at a line's end is no text.
            if line.hasSuffix("\\") { line = RichCopy.hardBreakless(line) }
            let whole = NSRange(location: 0, length: (line as NSString).length)
            if setextUnderline.firstMatch(in: line, range: whole) != nil { continue }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("|"), MarkdownTable.isRow(line) {
                // A table's cells, each read like a line of text.
                line = MarkdownTable.splitRow(line).map(plainText).filter { !$0.isEmpty }.joined(separator: " ")
            } else {
                if let match = blockMark.firstMatch(in: line, range: whole), match.range.length > 0 {
                    line = (line as NSString).replacingCharacters(in: match.range, with: "")
                }
                line = plainText(line)
            }
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { result.append(line) }
        }
        return result
    }

    /// A line's text without inline marks: links to entries as their labels, `[text](url)` as its text, bold,
    /// italic, struck through, highlighted and code without their marks (`NoteInline.plain`).
    private static func plainText(_ line: String) -> String {
        NoteInline.plain(EntryLinks.plain(line))
    }

    /// Words as the system finds them (CJK text by its word boundaries, not by spaces).
    private static func wordCount(_ line: String) -> Int {
        var count = 0
        line.enumerateSubstrings(in: line.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return count
    }
}
