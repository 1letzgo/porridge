import Foundation

/// What an entry is: the kinds of the design's table (HTML 3.1), and the one rule every list, filter, count and
/// color takes them from (owner, 2026-11-30: "To-do gewinnt").
///
/// - `EntryKind(note)` is what the entry counts as wherever it is shown or counted: a to-do is a to-do, whatever it
///   holds (a recording, a link, a file, an image). Then a link, an image and a stored file are what they hold, a
///   recording is a meeting (imported audio too), anything else a note. A stored entry that is no image is a file
///   (`.document`). The bowl's content and its filter (`ProjectContent`, `ProjectFilter`), the Mac's filter
///   (`KindFilter`), the color (`Note.kindColor`) and the head's kind word (`EntryMeta.kindWord`) follow it.
/// - `EntryKind.content(of:)` is what the entry holds, its to-do state aside: what it can do (play its recording,
///   open its link, preview or share its file), its menus' groups and the type row's name ("Meeting" beside the
///   to-do switch). A to-do with a recording is `.todo` for the first and `.meeting` for the second; an entry that
///   holds nothing of its own is `.todo` or `.note` there too.
/// - `EntryKind.searchKinds(of:)` are the kinds the search finds it under (iOS `SearchKind`, Mac `KindFilter` in the
///   search, smart filters): its kind, and besides what it holds; a done to-do is found under Notes (the search's
///   to-dos are the open ones).
///
/// A link becomes a to-do only when the user makes it one: saved things never produce tasks (`Note.canBeTodo`).
enum EntryKind: Equatable, Hashable, CaseIterable {
    case note, todo, meeting, link, image, document

    /// What the entry counts as: a to-do first, then what it holds.
    init(_ note: Note) {
        self = note.isTodo ? .todo : EntryKind.held(by: note)
    }

    /// What the entry holds, its to-do state aside; `.todo` or `.note` when it holds nothing of its own.
    static func content(of note: Note) -> EntryKind {
        held(by: note)
    }

    /// The kinds the search finds the entry under: its kind (a done to-do as a note) and what it holds.
    static func searchKinds(of note: Note) -> Set<EntryKind> {
        let kind = EntryKind(note)
        var kinds: Set<EntryKind> = [kind == .todo && note.isDone ? .note : kind]
        let held = content(of: note)
        if held != .todo { kinds.insert(held) }
        return kinds
    }

    private static func held(by note: Note) -> EntryKind {
        if note.isLink { return .link }
        // Read once: telling an image from a file decodes the note's attachments.
        if note.isStored { return note.isImage ? .image : .document }
        if note.isRecording { return .meeting }
        return note.isTodo ? .todo : .note
    }
}

/// The kinds of elements a bowl's list or the search can be narrowed to on the Mac (here so the rule is tested
/// with the others).
enum KindFilter: String, CaseIterable, Codable {
    case todos, meetings, notes, links, images, files

    var title: String {
        switch self {
        case .todos: String(localized: "To-dos")
        case .meetings: String(localized: "Meetings")
        case .notes: String(localized: "Notes")
        case .links: String(localized: "Links")
        case .images: String(localized: "Images")
        case .files: String(localized: "Files")
        }
    }

    /// The kind it narrows to (`EntryKind`).
    var kind: EntryKind {
        switch self {
        case .todos: .todo
        case .meetings: .meeting
        case .notes: .note
        case .links: .link
        case .images: .image
        case .files: .document
        }
    }

    /// The group of a bowl's list the entry is in: its kind (`EntryKind`), a to-do whatever it holds. Every entry
    /// is in exactly one.
    func matches(_ note: Note) -> Bool {
        EntryKind(note) == kind
    }

    /// The search finds the entry under it (`EntryKind.searchKinds`): its kind, a done to-do under Notes (the
    /// search's chip is "Open To-dos"), and besides what it holds.
    func matchesInSearch(_ note: Note) -> Bool {
        EntryKind.searchKinds(of: note).contains(kind)
    }
}
