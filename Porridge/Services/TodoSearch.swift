import Foundation

/// The search of the To-dos page (owner, 2026-11-28, "todo auch mit mehr Funktionen"): narrows the open to-dos to those
/// whose title and subtasks hold every word typed, case and diacritics aside ("pruf ol" finds "Prüfe Ölstand").
/// Only the page's own field: Search & Ask stays as it is.
enum TodoSearch {
    /// The words typed, folded; empty when nothing but spaces was typed.
    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Case, diacritics and width do not count.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// What of a to-do is searched: its title (as the list shows it) and the text of its subtasks.
    static func haystack(_ note: Note) -> String {
        fold(([note.displayTitle] + Todos.subtasks(in: note.text).map(\.text)).joined(separator: "\n"))
    }

    /// Every word occurs in the title or a subtask (not necessarily in the same one). No words: every to-do.
    static func matches(_ note: Note, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let text = haystack(note)
        return words.allSatisfy { text.contains($0) }
    }

    static func filter(_ notes: [Note], query: String) -> [Note] {
        let words = words(query)
        guard !words.isEmpty else { return notes }
        return notes.filter { matches($0, words: words) }
    }

    /// The groups of the page (`Todos.dueGroups`) with only the to-dos that match; groups left empty fall away.
    static func filter(groups: [(title: String, notes: [Note])], query: String) -> [(title: String, notes: [Note])] {
        let words = words(query)
        guard !words.isEmpty else { return groups }
        return groups.map { ($0.title, $0.notes.filter { matches($0, words: words) }) }.filter { !$0.1.isEmpty }
    }
}
