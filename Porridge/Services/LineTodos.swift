import Foundation
import SwiftData

/// "Make To-do" in the editor's menu (owner, 2026-11-28, "todo auch mit mehr Funktionen", part T8): a line of a note,
/// the lines of a selection or the part of a line selected become to-dos of their own, and each line becomes a link to
/// its to-do. On a checklist line of a to-do (a subtask) it is "Make Separate To-do": a ticked one is made done, the
/// deeper checklist lines right under it go along as its subtasks.
///
/// Pure: the Markdown in, what to make and the Markdown after it out (`target`, `applying`, `reverting`).
enum LineTodos {
    /// One to-do to make.
    struct Item: Equatable {
        /// The line's text as read (marks of bold, links and the like left out), before a day is taken from it.
        var title: String
        /// A ticked checklist line: the to-do is made done.
        var done = false
        /// The deeper checklist lines that go along (a subtask's subtasks), as `- [ ] ` lines; "" for none.
        var subtasks = ""
        /// A checklist line of a to-do (Make Separate To-do).
        var isSubtask = false
    }

    /// Where one to-do's link goes.
    struct Edit: Equatable {
        /// The lines replaced (a subtask and the subtasks that go with it); one line for a part of a line.
        var lines: ClosedRange<Int>
        /// A part of a line: the characters replaced in its line. Nil: the whole line, its mark kept (`prefix`).
        var columns: Range<Int>?
        /// What stays in front of the link: the line's mark and indent; a checklist line's becomes a bullet's.
        var prefix: String
        /// The lines as they were (Undo of the toast puts them back).
        var original: [String]
        /// The text the link stands for, as it was written (put back where the line was changed since).
        var piece: String
    }

    /// What the menu would make: its items, and where their links go.
    struct Target: Equatable {
        var items: [Item]
        var edits: [Edit]

        /// Every item is a subtask of a to-do.
        var isSeparate: Bool { !items.isEmpty && items.allSatisfy(\.isSubtask) }

        /// "Make To-do", "Make 3 To-dos", "Make Separate To-do", "Make 2 Separate To-dos".
        var menuTitle: String {
            let count = items.count
            if isSeparate {
                return count == 1 ? String(localized: "Make Separate To-do") : String(localized: "Make \(count) Separate To-dos")
            }
            return count == 1 ? String(localized: "Make To-do") : String(localized: "Make \(count) To-dos")
        }
    }

    /// A to-do as it is stored: the title with a day at its edge taken off as its due day (`TodoDateParser`, as when
    /// a title is typed), and the time with it as its reminder (open ones only).
    struct Made: Equatable {
        var title: String
        var dueDay: String?
        var remind: String?
        var done: Bool
        var text: String
    }

    // MARK: Reading

    /// What "Make To-do" makes of the selection (`selection` in characters of `markdown`; empty: the cursor). Nil when
    /// there is nothing to make: an empty line, code, a table, an image or divider, a line that is only links to
    /// entries. `inTodo`: the note is a to-do, its checklist lines are subtasks.
    ///
    /// A selection inside one line that is not the line's whole text makes a to-do of the part selected, unless it is
    /// a single word (as a long press or a right click selects one): then the whole line.
    static func target(in markdown: String, selection: Range<Int>, inTodo: Bool) -> Target? {
        let lines = markdown.components(separatedBy: "\n")
        let open = textLines(lines)
        var starts: [Int] = []
        var offset = 0
        for line in lines {
            starts.append(offset)
            offset += line.count + 1
        }
        func line(at offset: Int) -> Int {
            var index = 0
            for (i, start) in starts.enumerated() where start <= offset { index = i }
            return index
        }
        let lower = max(0, min(selection.lowerBound, markdown.count))
        let upper = max(lower, min(selection.upperBound, markdown.count))
        let first = line(at: lower)
        var last = line(at: upper)
        // A selection ending at the start of a line ends with the line before.
        if upper > lower, last > first, upper == starts[last] { last -= 1 }

        if first == last, upper > lower, open[first], let part = part(of: lines[first], columns: (lower - starts[first])..<(upper - starts[first])) {
            return Target(items: [Item(title: part.title)],
                          edits: [Edit(lines: first...first, columns: part.columns, prefix: "", original: [lines[first]], piece: part.piece)])
        }

        var items: [Item] = []
        var edits: [Edit] = []
        var i = first
        while i <= last {
            defer { i += 1 }
            guard open[i] else { continue }
            let line = lines[i]
            let block = NoteBlock.parse(line: line)
            let title = clean(block.text)
            guard !title.isEmpty, !isOnlyEntryLinks(block.text) else { continue }
            let markLength = line.count - block.text.count
            let leading = block.text.prefix { $0 == " " || $0 == "\t" }
            var prefix = String(line.prefix(markLength)) + leading
            var item = Item(title: title)
            var end = i
            if case .checklist(let checked) = block.kind {
                item.done = checked
                prefix = String(line.prefix { $0 == " " || $0 == "\t" }) + "- "
                if inTodo {
                    item.isSubtask = true
                    // The deeper checklist lines right under it are its subtasks.
                    var subtasks: [String] = []
                    var next = i + 1
                    while next < lines.count, open[next] {
                        let child = NoteBlock.parse(line: lines[next])
                        guard case .checklist(let ticked) = child.kind, child.indent > block.indent else { break }
                        let text = child.text.trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty {
                            let depth = max(0, child.indent - block.indent - 1)
                            subtasks.append(String(repeating: "  ", count: depth) + (ticked ? "- [x] " : "- [ ] ") + text)
                        }
                        next += 1
                    }
                    item.subtasks = subtasks.joined(separator: "\n")
                    end = next - 1
                }
            }
            items.append(item)
            edits.append(Edit(lines: i...end, columns: nil, prefix: prefix, original: Array(lines[i...end]),
                              piece: block.text.trimmingCharacters(in: .whitespaces)))
            i = end
        }
        guard !items.isEmpty else { return nil }
        return Target(items: items, edits: edits)
    }

    /// A part of a line selected that is not its whole text and not a single word: the part (spaces at its ends left
    /// out), its title and where it is. Nil otherwise.
    private static func part(of line: String, columns: Range<Int>) -> (columns: Range<Int>, piece: String, title: String)? {
        let block = NoteBlock.parse(line: line)
        let textStart = line.count - block.text.count
        var lower = max(columns.lowerBound, textStart)
        var upper = min(columns.upperBound, line.count)
        let characters = Array(line)
        while lower < upper, characters[lower].isWhitespace { lower += 1 }
        while upper > lower, characters[upper - 1].isWhitespace { upper -= 1 }
        guard lower < upper else { return nil }
        let piece = String(characters[lower..<upper])
        // The whole text, or a word alone: the line.
        guard piece != block.text.trimmingCharacters(in: .whitespaces), piece.contains(where: \.isWhitespace) else { return nil }
        // Not through a link to an entry, and not one alone.
        let utf16Lower = (String(characters[0..<lower]) as NSString).length
        let utf16Upper = (String(characters[0..<upper]) as NSString).length
        for link in EntryLinks.links(in: line) {
            let start = link.range.location, end = link.range.location + link.range.length
            if (utf16Lower > start && utf16Lower < end) || (utf16Upper > start && utf16Upper < end) { return nil }
        }
        guard !isOnlyEntryLinks(piece) else { return nil }
        let title = clean(piece)
        guard !title.isEmpty else { return nil }
        return (lower..<upper, piece, title)
    }

    /// For every line: whether it is text that can become a to-do (no code, table, image, divider or fence).
    static func textLines(_ lines: [String]) -> [Bool] {
        var result: [Bool] = []
        for segment in NoteRichText.scan(lines: lines) {
            switch segment {
            case .line(let line, let code):
                result.append(!code && !NoteRichText.isDivider(line))
            case .block(_, let source):
                result.append(contentsOf: Array(repeating: false, count: source.components(separatedBy: "\n").count))
            }
        }
        // The scan gives one entry per line; anything else would be a mistake: nothing then.
        return result.count == lines.count ? result : Array(repeating: false, count: lines.count)
    }

    /// A line's text as a title: marks of bold and the like left out, links as their text, spaces made single.
    static func clean(_ text: String) -> String {
        NoteInline.plain(EntryLinks.plain(text))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Nothing but links to entries (and spaces).
    static func isOnlyEntryLinks(_ text: String) -> Bool {
        let links = EntryLinks.links(in: text)
        guard !links.isEmpty else { return false }
        let rest = EntryLinks.rewrite(text) { _ in "" }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Making

    /// The to-do of an item: a day at the edge of its title is its due day (with a time, an open one's reminder).
    static func made(_ item: Item, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> Made {
        var made = Made(title: item.title, dueDay: nil, remind: nil, done: item.done, text: item.subtasks)
        if let found = TodoDateParser.parse(item.title, now: now, calendar: calendar, locale: locale) {
            made.title = found.title
            made.dueDay = found.dueDay
            made.remind = item.done ? nil : found.remind
        }
        return made
    }

    /// `markdown` with each edit's lines (or part) replaced by its link (`links`, one per edit), and where the last
    /// link ends (a character offset). Nil when the lines are not as they were read.
    static func applying(_ target: Target, links: [String], to markdown: String) -> (markdown: String, end: Int)? {
        guard links.count == target.edits.count else { return nil }
        var lines = markdown.components(separatedBy: "\n")
        for edit in target.edits {
            guard edit.lines.upperBound < lines.count, Array(lines[edit.lines]) == edit.original else { return nil }
        }
        var lastLine = 0, lastColumn = 0
        // From the last edit up, so the lines of the earlier ones stay where they were.
        for (edit, link) in zip(target.edits, links).reversed() {
            let replaced: String
            if let columns = edit.columns {
                let characters = Array(lines[edit.lines.lowerBound])
                replaced = String(characters[0..<columns.lowerBound]) + link + String(characters[columns.upperBound...])
            } else {
                replaced = edit.prefix + link
            }
            lines.replaceSubrange(edit.lines, with: [replaced])
        }
        // The end of the last link: lines before it moved up by what the edits before it took away.
        if let last = target.edits.last, let link = links.last {
            let removed = target.edits.dropLast().reduce(0) { $0 + $1.lines.count - 1 }
            lastLine = last.lines.lowerBound - removed
            lastColumn = (last.columns?.lowerBound ?? last.prefix.count) + link.count
        }
        let end = lines[0..<lastLine].reduce(0) { $0 + $1.count + 1 } + lastColumn
        return (lines.joined(separator: "\n"), end)
    }

    /// The toast's Undo where the text was changed since: each link to one of `ids` gives back what it stood for, the
    /// whole line or lines as they were where the line is still only its mark and the link, else the text in its place.
    static func reverting(_ target: Target, ids: [UUID], in markdown: String) -> String {
        var lines = markdown.components(separatedBy: "\n")
        for (edit, id) in zip(target.edits, ids).reversed() {
            guard let index = lines.indices.first(where: { EntryLinks.text(lines[$0], linksTo: id) }),
                  let link = EntryLinks.links(in: lines[index]).first(where: { $0.id == id }) else { continue }
            let line = lines[index] as NSString
            let linkText = line.substring(with: link.range)
            if edit.columns == nil, lines[index] == edit.prefix + linkText {
                lines.replaceSubrange(index...index, with: edit.original)
            } else {
                lines[index] = line.replacingCharacters(in: link.range, with: edit.piece)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The bowl of a to-do made from `source`: its bowl, none (the Inbox) when it has none or may only be seen.
    @MainActor
    static func bowl(of source: Note) -> [String] {
        guard let first = source.projectIDs.first, !BowlSharing.shared.isReadOnly(UUID(uuidString: first)) else { return [] }
        return [first]
    }
}

@MainActor
extension Todos {
    /// A to-do made from a line of `source` (`LineTodos`): in the bowl of the note (the Inbox when it is in none or
    /// in one that may only be seen), pointing back to it (`todoSourceID`), with the given `id` (the line's link).
    @discardableResult
    static func make(_ made: LineTodos.Made, id: UUID, from source: Note, in context: ModelContext, now: Date = Date()) -> Note {
        let note = Note()
        note.id = id
        note.source = .note
        note.title = made.title
        note.titleIsCustom = true
        note.text = made.text
        note.todoState = made.done ? .done : .open
        note.todoDoneAt = made.done ? now : nil
        note.todoSourceID = source.id.uuidString
        note.todoDueDay = made.dueDay
        if let remind = made.remind, let reminder = TodoReminder(remind), reminder.day == made.dueDay {
            note.setMark(.remind, reminder.raw)
        }
        note.projectIDs = LineTodos.bowl(of: source)
        if !note.projectIDs.isEmpty { note.filedAt = now }
        note.createdAt = now
        note.updatedAt = now
        context.insert(note)
        return note
    }
}
