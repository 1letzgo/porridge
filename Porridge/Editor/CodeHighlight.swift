import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Syntax colors for fenced code blocks: small, fast tokenizers (keywords, strings, comments, numbers, and keys of
/// JSON, YAML, CSS and HTML attributes) for the languages people paste into notes. Colors are only shown: the text
/// of the block stays exactly as typed and is written back so. Pure apart from the palette; every range counts
/// UTF-16 units, as `NSString` does.
enum CodeHighlight {
    enum Token: Equatable {
        case keyword, string, comment, number, key
    }

    struct Span: Equatable {
        var token: Token
        var range: NSRange
    }

    enum Language: Equatable {
        case swift, javascript, python, json, shell, html, css, sql, yaml
    }

    /// Blocks longer than this (UTF-16 units) are not colored: typing in them stays as fast as in any text.
    static let maxLength = 20_000

    /// The language of a fence's info string (```` ```swift ````, ```` ``` js ````, ```` ```{.python} ````); nil for
    /// none or one without a tokenizer (the block is shown as before).
    static func language(of info: String) -> Language? {
        var word = info.trimmingCharacters(in: .whitespaces)
        while let first = word.first, first == "`" { word.removeFirst() }
        word = word.trimmingCharacters(in: CharacterSet(charactersIn: " \t{}."))
        let name = String(word.prefix { !$0.isWhitespace && $0 != "," && $0 != "}" }).lowercased()
        switch name {
        case "swift": return .swift
        case "js", "javascript", "jsx", "mjs", "cjs", "ts", "typescript", "tsx", "node": return .javascript
        case "py", "python", "python3", "py3": return .python
        case "json", "jsonc", "json5", "geojson": return .json
        case "sh", "bash", "zsh", "shell", "console", "shellscript", "fish", "ksh": return .shell
        case "html", "htm", "xhtml", "xml", "svg", "plist", "vue": return .html
        case "css", "scss", "less": return .css
        case "sql", "mysql", "postgres", "postgresql", "psql", "sqlite", "plsql", "tsql": return .sql
        case "yaml", "yml": return .yaml
        default: return nil
        }
    }

    /// The colored pieces of `code` (lines joined by "\n"), ordered by where they start.
    static func spans(in code: String, language: Language) -> [Span] {
        let units = Array(code.utf16)
        switch language {
        case .html: return HTMLScanner(units: units).scan()
        case .yaml: return YAMLScanner(units: units).scan()
        default: return CScanner(units: units, grammar: Grammar.of(language)).scan()
        }
    }

    // MARK: - Grammars

    struct Grammar {
        var keywords: Set<String> = []
        var caseInsensitive = false
        var lineComments: [[UInt16]] = []
        /// A `#` comment only at a line's start or after whitespace (shell: `$#`, `a#b` are no comments).
        var hashNeedsSpace = false
        var blockComment: (open: [UInt16], close: [UInt16])?
        var quotes: Set<UInt16> = [0x22, 0x27]
        /// Quotes whose strings run over lines (JavaScript's backticks).
        var multilineQuotes: Set<UInt16> = []
        /// `"""` (Swift, Python) and `'''` (Python).
        var tripleQuotes: Set<UInt16> = []
        /// A string followed by `:` is a key (JSON).
        var stringKeys = false
        /// `$name`, `${…}` are keys (shell).
        var variables = false
        /// `@name` is a keyword (Swift attributes, Python decorators, CSS at-rules).
        var atWords = false
        /// `name:` inside `{…}` is a key (CSS properties).
        var cssProperties = false
        /// `$` may be part of a name (JavaScript).
        var dollarInNames = false

        static func of(_ language: Language) -> Grammar {
            var g = Grammar()
            let slashes: [UInt16] = [0x2F, 0x2F]
            let cBlock = (open: [UInt16]([0x2F, 0x2A]), close: [UInt16]([0x2A, 0x2F]))
            switch language {
            case .swift:
                g.keywords = Keywords.swift
                g.lineComments = [slashes]
                g.blockComment = cBlock
                g.quotes = [0x22]
                g.tripleQuotes = [0x22]
                g.atWords = true
            case .javascript:
                g.keywords = Keywords.javascript
                g.lineComments = [slashes]
                g.blockComment = cBlock
                g.quotes = [0x22, 0x27, 0x60]
                g.multilineQuotes = [0x60]
                g.atWords = true
                g.dollarInNames = true
            case .python:
                g.keywords = Keywords.python
                g.lineComments = [[0x23]]
                g.tripleQuotes = [0x22, 0x27]
                g.atWords = true
            case .json:
                g.keywords = ["true", "false", "null"]
                g.lineComments = [slashes]
                g.blockComment = cBlock
                g.quotes = [0x22]
                g.stringKeys = true
            case .shell:
                g.keywords = Keywords.shell
                g.lineComments = [[0x23]]
                g.hashNeedsSpace = true
                g.variables = true
            case .css:
                g.blockComment = cBlock
                g.atWords = true
                g.cssProperties = true
                g.keywords = ["!important"]
            case .sql:
                g.keywords = Keywords.sql
                g.caseInsensitive = true
                g.lineComments = [[0x2D, 0x2D], [0x23]]
                g.hashNeedsSpace = true
                g.blockComment = cBlock
            case .html, .yaml:
                break
            }
            return g
        }
    }

    enum Keywords {
        static let swift: Set<String> = [
            "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class", "continue",
            "convenience", "default", "defer", "deinit", "didSet", "do", "dynamic", "else", "enum", "extension",
            "fallthrough", "false", "fileprivate", "final", "for", "func", "get", "guard", "if", "import", "in", "indirect",
            "init", "inout", "internal", "is", "lazy", "let", "macro", "mutating", "nil", "nonisolated", "nonmutating",
            "open", "operator", "override", "package", "private", "protocol", "public", "repeat", "required", "rethrows",
            "return", "self", "Self", "set", "some", "static", "struct", "subscript", "super", "switch", "throw", "throws",
            "true", "try", "typealias", "unowned", "var", "weak", "where", "while", "willSet", "consuming", "borrowing",
        ]
        static let javascript: Set<String> = [
            "abstract", "as", "async", "await", "break", "case", "catch", "class", "const", "constructor", "continue",
            "debugger", "declare", "default", "delete", "do", "else", "enum", "export", "extends", "false", "finally",
            "for", "from", "function", "get", "if", "implements", "import", "in", "infer", "instanceof", "interface", "is",
            "keyof", "let", "namespace", "new", "null", "of", "private", "protected", "public", "readonly", "return",
            "satisfies", "set", "static", "super", "switch", "this", "throw", "true", "try", "type", "typeof", "undefined",
            "var", "void", "while", "with", "yield",
        ]
        static let python: Set<String> = [
            "False", "None", "True", "and", "as", "assert", "async", "await", "break", "case", "class", "continue", "def",
            "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda",
            "match", "nonlocal", "not", "or", "pass", "raise", "return", "self", "try", "while", "with", "yield",
        ]
        static let shell: Set<String> = [
            "alias", "case", "cd", "declare", "do", "done", "echo", "elif", "else", "esac", "eval", "exec", "exit",
            "export", "fi", "for", "function", "if", "in", "local", "printf", "read", "readonly", "return", "select",
            "set", "shift", "source", "then", "trap", "unset", "until", "while",
        ]
        static let sql: Set<String> = [
            "add", "all", "alter", "and", "as", "asc", "avg", "begin", "between", "boolean", "by", "cascade", "case",
            "check", "column", "commit", "constraint", "count", "create", "date", "default", "delete", "desc", "distinct",
            "drop", "else", "end", "exists", "false", "foreign", "from", "full", "group", "having", "if", "in", "index",
            "inner", "insert", "int", "integer", "into", "is", "join", "key", "left", "like", "limit", "max", "min", "not",
            "null", "offset", "on", "or", "order", "outer", "primary", "references", "replace", "returning", "right",
            "rollback", "select", "serial", "set", "sum", "table", "text", "then", "timestamp", "transaction", "true",
            "union", "unique", "update", "values", "varchar", "view", "when", "where", "with",
        ]
        static let yaml: Set<String> = ["true", "false", "null", "yes", "no", "on", "off", "True", "False", "Null", "TRUE", "FALSE", "NULL", "~"]
    }

    // MARK: - Characters

    static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isLetter(_ c: UInt16) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c >= 0x80 }
    static func isNameStart(_ c: UInt16) -> Bool { isLetter(c) || c == 0x5F }
    static func isName(_ c: UInt16) -> Bool { isNameStart(c) || isDigit(c) }
    static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    /// A number from `i` (digits, hex, separators, a fraction, an exponent): its end.
    static func numberEnd(_ units: [UInt16], _ i: Int) -> Int {
        var j = i
        let n = units.count
        if j + 1 < n, units[j] == 0x30, [0x78, 0x58, 0x62, 0x42, 0x6F, 0x4F].contains(units[j + 1]) { j += 2 }
        while j < n {
            let c = units[j]
            if isDigit(c) || c == 0x5F || (c >= 0x61 && c <= 0x66) || (c >= 0x41 && c <= 0x46) { j += 1; continue }
            if c == 0x2E, j + 1 < n, isDigit(units[j + 1]) { j += 1; continue }
            if (c == 0x2B || c == 0x2D), j > i, units[j - 1] == 0x65 || units[j - 1] == 0x45 { j += 1; continue }
            break
        }
        // Units and suffixes (`10px`, `1.5em`, `42L`) belong to the number.
        while j < n, isLetter(units[j]) || units[j] == 0x25 { j += 1 }
        return j
    }

    // MARK: - C-like languages, JSON, shell, CSS, SQL

    private struct CScanner {
        let units: [UInt16]
        let grammar: Grammar

        func has(_ token: [UInt16], at i: Int) -> Bool {
            guard !token.isEmpty, i + token.count <= units.count else { return false }
            for (k, unit) in token.enumerated() where units[i + k] != unit { return false }
            return true
        }

        func lineEnd(_ i: Int) -> Int {
            var j = i
            while j < units.count, units[j] != 0x0A { j += 1 }
            return j
        }

        func scan() -> [Span] {
            var spans: [Span] = []
            let n = units.count
            var i = 0
            var depth = 0
            func add(_ token: Token, _ from: Int, _ to: Int) {
                if to > from { spans.append(Span(token: token, range: NSRange(location: from, length: to - from))) }
            }
            while i < n {
                let c = units[i]
                // Comments.
                if let block = grammar.blockComment, has(block.open, at: i) {
                    var j = i + block.open.count
                    while j < n, !has(block.close, at: j) { j += 1 }
                    j = min(n, j + block.close.count)
                    add(.comment, i, j)
                    i = j
                    continue
                }
                if grammar.lineComments.contains(where: { has($0, at: i) }) {
                    let isHash = c == 0x23
                    if !(isHash && grammar.hashNeedsSpace) || i == 0 || CodeHighlight.isSpace(units[i - 1]) {
                        let end = lineEnd(i)
                        add(.comment, i, end)
                        i = end
                        continue
                    }
                }
                // Strings.
                if grammar.quotes.contains(c) || grammar.tripleQuotes.contains(c) {
                    let start = i
                    var end: Int
                    if grammar.tripleQuotes.contains(c), i + 2 < n, units[i + 1] == c, units[i + 2] == c {
                        var j = i + 3
                        while j < n {
                            if units[j] == 0x5C { j += 2; continue }
                            if j + 2 < n, units[j] == c, units[j + 1] == c, units[j + 2] == c { j += 3; break }
                            j += 1
                        }
                        end = min(j, n)
                    } else if grammar.quotes.contains(c) {
                        let multiline = grammar.multilineQuotes.contains(c)
                        var j = i + 1
                        while j < n {
                            let d = units[j]
                            if d == 0x5C, c != 0x27 || !grammar.variables { j += 2; continue }
                            if d == c { j += 1; break }
                            if d == 0x0A, !multiline { break }
                            j += 1
                        }
                        end = min(j, n)
                    } else {
                        i += 1
                        continue
                    }
                    var token = Token.string
                    if grammar.stringKeys {
                        var k = end
                        while k < n, units[k] == 0x20 || units[k] == 0x09 { k += 1 }
                        if k < n, units[k] == 0x3A { token = .key }
                    }
                    add(token, start, end)
                    i = end
                    continue
                }
                // Shell variables.
                if grammar.variables, c == 0x24, i + 1 < n {
                    var j = i + 1
                    if units[j] == 0x7B {
                        while j < n, units[j] != 0x7D, units[j] != 0x0A { j += 1 }
                        j = min(n, j + 1)
                    } else if CodeHighlight.isNameStart(units[j]) {
                        while j < n, CodeHighlight.isName(units[j]) { j += 1 }
                    } else if CodeHighlight.isDigit(units[j]) || [0x40, 0x23, 0x3F, 0x2A, 0x24, 0x21].contains(units[j]) {
                        j += 1
                    }
                    if j > i + 1 { add(.key, i, j); i = j; continue }
                }
                // `@name`.
                if grammar.atWords, c == 0x40, i + 1 < n, CodeHighlight.isNameStart(units[i + 1]) {
                    var j = i + 1
                    while j < n, CodeHighlight.isName(units[j]) || units[j] == 0x2D { j += 1 }
                    add(.keyword, i, j)
                    i = j
                    continue
                }
                if grammar.cssProperties {
                    if c == 0x7B { depth += 1; i += 1; continue }
                    if c == 0x7D { depth = max(0, depth - 1); i += 1; continue }
                    if c == 0x21, has(Array("!important".utf16), at: i) { add(.keyword, i, i + 10); i += 10; continue }
                    // A hex color is a value like a number.
                    if c == 0x23, depth > 0, i + 1 < n, CodeHighlight.isName(units[i + 1]) {
                        var j = i + 1
                        while j < n, CodeHighlight.isName(units[j]) { j += 1 }
                        add(.number, i, j)
                        i = j
                        continue
                    }
                }
                // Numbers (not inside a name: `x2`, `v1_2`).
                if CodeHighlight.isDigit(c) || (c == 0x2E && i + 1 < n && CodeHighlight.isDigit(units[i + 1])) {
                    let before = i > 0 ? units[i - 1] : 0x20
                    if !(CodeHighlight.isName(before) || (grammar.cssProperties && before == 0x2D && i > 1 && CodeHighlight.isName(units[i - 2]))) {
                        let end = CodeHighlight.numberEnd(units, i)
                        add(.number, i, end)
                        i = end
                        continue
                    }
                }
                // Names: keywords, CSS properties.
                let cssName = grammar.cssProperties && c == 0x2D && i + 1 < n && (CodeHighlight.isNameStart(units[i + 1]) || units[i + 1] == 0x2D)
                if CodeHighlight.isNameStart(c) || (grammar.dollarInNames && c == 0x24) || cssName {
                    var j = i + 1
                    while j < n, CodeHighlight.isName(units[j]) || (grammar.dollarInNames && units[j] == 0x24)
                            || ((grammar.cssProperties || grammar.variables) && units[j] == 0x2D) { j += 1 }
                    if grammar.cssProperties {
                        var k = j
                        while k < n, units[k] == 0x20 || units[k] == 0x09 { k += 1 }
                        if depth > 0, k < n, units[k] == 0x3A, k + 1 < n, units[k + 1] != 0x3A { add(.key, i, j) }
                        i = j
                        continue
                    }
                    let word = String(utf16CodeUnits: Array(units[i..<j]), count: j - i)
                    if grammar.keywords.contains(grammar.caseInsensitive ? word.lowercased() : word) {
                        // Not a member (`x.default`, `obj.class`) or a shell option (`--for`).
                        let before = i > 0 ? units[i - 1] : 0x20
                        if before != 0x2E || grammar.caseInsensitive { add(.keyword, i, j) }
                    }
                    i = j
                    continue
                }
                i += 1
            }
            return spans
        }
    }

    // MARK: - HTML and XML

    private struct HTMLScanner {
        let units: [UInt16]

        func has(_ text: String, at i: Int) -> Bool {
            let token = Array(text.utf16)
            guard i + token.count <= units.count else { return false }
            for (k, unit) in token.enumerated() where units[i + k] != unit { return false }
            return true
        }

        func scan() -> [Span] {
            var spans: [Span] = []
            let n = units.count
            var i = 0
            func add(_ token: Token, _ from: Int, _ to: Int) {
                if to > from { spans.append(Span(token: token, range: NSRange(location: from, length: to - from))) }
            }
            while i < n {
                let c = units[i]
                if has("<!--", at: i) {
                    var j = i + 4
                    while j < n, !has("-->", at: j) { j += 1 }
                    j = min(n, j + 3)
                    add(.comment, i, j)
                    i = j
                    continue
                }
                if c == 0x26 {
                    // An entity: `&amp;`, `&#38;`.
                    var j = i + 1
                    while j < n, j - i < 12, CodeHighlight.isName(units[j]) || units[j] == 0x23 { j += 1 }
                    if j < n, units[j] == 0x3B, j > i + 1 { add(.number, i, j + 1); i = j + 1; continue }
                    i += 1
                    continue
                }
                guard c == 0x3C, i + 1 < n else { i += 1; continue }
                // A tag: its name, then attributes and their values until `>`.
                var j = i + 1
                if units[j] == 0x2F || units[j] == 0x21 || units[j] == 0x3F { j += 1 }
                let nameStart = j
                while j < n, CodeHighlight.isName(units[j]) || units[j] == 0x2D || units[j] == 0x3A || units[j] == 0x2E { j += 1 }
                guard j > nameStart else { i += 1; continue }
                add(.keyword, nameStart, j)
                while j < n, units[j] != 0x3E, units[j] != 0x3C {
                    let d = units[j]
                    if d == 0x22 || d == 0x27 {
                        var k = j + 1
                        while k < n, units[k] != d { k += 1 }
                        k = min(n, k + 1)
                        add(.string, j, k)
                        j = k
                        continue
                    }
                    if CodeHighlight.isNameStart(d) {
                        var k = j + 1
                        while k < n, CodeHighlight.isName(units[k]) || units[k] == 0x2D || units[k] == 0x3A || units[k] == 0x2E { k += 1 }
                        add(.key, j, k)
                        j = k
                        continue
                    }
                    j += 1
                }
                i = j
            }
            return spans
        }
    }

    // MARK: - YAML

    private struct YAMLScanner {
        let units: [UInt16]

        func scan() -> [Span] {
            var spans: [Span] = []
            let n = units.count
            func add(_ token: Token, _ from: Int, _ to: Int) {
                if to > from { spans.append(Span(token: token, range: NSRange(location: from, length: to - from))) }
            }
            var lineStart = 0
            while lineStart <= n {
                var end = lineStart
                while end < n, units[end] != 0x0A { end += 1 }
                scanLine(lineStart, end, add)
                lineStart = end + 1
            }
            return spans
        }

        private func scanLine(_ start: Int, _ end: Int, _ add: (Token, Int, Int) -> Void) {
            var i = start
            while i < end, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
            // A list item's dash.
            while i + 1 < end, units[i] == 0x2D, units[i + 1] == 0x20 {
                i += 2
                while i < end, units[i] == 0x20 { i += 1 }
            }
            // `key:` (quoted or not) before a space or the line's end.
            var k = i
            if k < end, units[k] == 0x22 || units[k] == 0x27 {
                let q = units[k]
                k += 1
                while k < end, units[k] != q { k += 1 }
                k = min(end, k + 1)
            } else {
                while k < end, units[k] != 0x3A {
                    if units[k] == 0x23, k == i || units[k - 1] == 0x20 { break }
                    k += 1
                }
                while k > i, units[k - 1] == 0x20 { k -= 1 }
            }
            if k > i, k < end, units[k] == 0x3A, k + 1 == end || units[k + 1] == 0x20 || units[k + 1] == 0x09 {
                add(.key, i, k)
                i = k + 1
            }
            // The value.
            while i < end {
                let c = units[i]
                if c == 0x23, i == start || units[i - 1] == 0x20 || units[i - 1] == 0x09 {
                    add(.comment, i, end)
                    return
                }
                if c == 0x22 || c == 0x27 {
                    var j = i + 1
                    while j < end, units[j] != c { if c == 0x22, units[j] == 0x5C { j += 1 }; j += 1 }
                    j = min(end, j + 1)
                    add(.string, i, j)
                    i = j
                    continue
                }
                if c == 0x20 || c == 0x09 || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D || c == 0x2C { i += 1; continue }
                // A plain word: a number, a keyword, or text.
                var j = i
                while j < end, ![0x20, 0x09, 0x2C, 0x5D, 0x7D].contains(units[j]) { j += 1 }
                let word = String(utf16CodeUnits: Array(units[i..<j]), count: j - i)
                if Keywords.yaml.contains(word) {
                    add(.keyword, i, j)
                } else if let first = word.utf16.first, CodeHighlight.isDigit(first) || ((first == 0x2D || first == 0x2E) && word.utf16.count > 1),
                          Double(word.replacingOccurrences(of: "_", with: "")) != nil {
                    add(.number, i, j)
                }
                i = j
            }
        }
    }

    // MARK: - Colors

    /// Muted colors that read on the code tint in light and dark (`NoteMarkdown.codeBackground`); comments dimmed.
    static func color(_ token: Token) -> PlatformColor {
        switch token {
        case .keyword: dynamic(light: (0.56, 0.20, 0.55), dark: (0.85, 0.58, 0.85))
        case .string: dynamic(light: (0.16, 0.48, 0.22), dark: (0.58, 0.80, 0.56))
        case .number: dynamic(light: (0.12, 0.36, 0.68), dark: (0.56, 0.73, 0.95))
        case .key: dynamic(light: (0.62, 0.36, 0.06), dark: (0.90, 0.70, 0.44))
        case .comment: NoteMarkdown.secondaryColor
        }
    }

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
        #else
        UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
        #endif
    }

    /// Puts the colors of `spans` on `text`, whose code starts at `offset`; the rest of the code keeps its color.
    static func apply(_ spans: [Span], to text: NSMutableAttributedString, offset: Int) {
        var colors: [Token: PlatformColor] = [:]
        for span in spans {
            let color = colors[span.token] ?? color(span.token)
            colors[span.token] = color
            text.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + span.range.location, length: span.range.length))
        }
    }
}
