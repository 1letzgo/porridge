import SwiftData
import XCTest
@testable import Porridge

/// The one rule of an entry's kind (`EntryKind`, owner, 2026-11-30: "To-do gewinnt") and everything that takes it:
/// a bowl's content and filter (`ProjectContent`, `ProjectFilter`), the Mac's filter (`KindFilter`), the search's
/// kinds (`SearchKind`), smart filters (`SmartFilterKind`), the color (`Note.kindColor`) and the head's kind word
/// (`EntryMeta.kindWord`). What an entry can do still follows what it holds (`EntryKind.content(of:)`).
@MainActor
final class EntryKindTests: XCTestCase {
    private typealias F = EntryFixtures

    /// One case of the table: how it is made, then what each derivation says.
    private struct Case {
        let name: String
        let make: (ModelContext) -> Note
        let kind: EntryKind
        let content: EntryKind
        let search: Set<SearchKind>
        let color: EntryKindColor
        let word: String
    }

    private static func todo(_ note: Note, done: Bool = false) -> Note {
        note.todoState = done ? .done : .open
        return note
    }

    private let cases: [Case] = [
        Case(name: "note", make: { F.note(in: $0) }, kind: .note, content: .note, search: [.notes], color: .sky, word: "Note"),
        Case(name: "open to-do", make: { F.todo(in: $0) }, kind: .todo, content: .todo, search: [.todos], color: .task, word: "To-do"),
        Case(name: "done to-do", make: { todo(F.note(in: $0), done: true) }, kind: .todo, content: .todo, search: [.notes], color: .task, word: "To-do"),
        Case(name: "meeting", make: { F.meeting(in: $0) }, kind: .meeting, content: .meeting, search: [.meetings], color: .navy, word: "Meeting"),
        Case(name: "link", make: { F.link(in: $0) }, kind: .link, content: .link, search: [.links], color: .link, word: "Link"),
        Case(name: "image", make: { F.image(in: $0) }, kind: .image, content: .image, search: [.images], color: .navy, word: "Image"),
        Case(name: "pdf", make: { F.pdf(in: $0) }, kind: .document, content: .document, search: [.files], color: .navy, word: "PDF"),
        Case(name: "recorded link", make: { n in let note = F.meeting(in: n); note.url = "https://example.com"; return note },
             kind: .link, content: .link, search: [.links], color: .link, word: "Link"),
        Case(name: "to-do with a recording", make: { todo(F.meeting(in: $0)) },
             kind: .todo, content: .meeting, search: [.todos, .meetings], color: .task, word: "To-do"),
        Case(name: "done to-do with a recording", make: { todo(F.meeting(in: $0), done: true) },
             kind: .todo, content: .meeting, search: [.notes, .meetings], color: .task, word: "To-do"),
        Case(name: "link as a to-do", make: { todo(F.link(in: $0)) },
             kind: .todo, content: .link, search: [.todos, .links], color: .task, word: "To-do"),
        Case(name: "image as a to-do", make: { todo(F.image(in: $0)) },
             kind: .todo, content: .image, search: [.todos, .images], color: .task, word: "To-do"),
        Case(name: "file as a to-do", make: { todo(F.pdf(in: $0)) },
             kind: .todo, content: .document, search: [.todos, .files], color: .task, word: "To-do"),
        Case(name: "stored, no image and no known file", make: { n in
            let note = F.note("Thing", in: n)
            note.source = .share
            // Stored without a list of files it can read: no image, so a file.
            note.attachmentsData = Data("[]".utf8)
            return note
        }, kind: .document, content: .document, search: [.files], color: .navy, word: "File"),
    ]

    func testEveryDerivationTakesTheOneRule() throws {
        let context = try TestStore.context()
        let bowl = F.bowl("Work", in: context)
        for item in cases {
            let note = item.make(context)
            F.file(note, into: bowl)
            let name = item.name
            XCTAssertEqual(EntryKind(note), item.kind, name)
            XCTAssertEqual(EntryKind.content(of: note), item.content, name)
            XCTAssertEqual(note.kindColor, item.color, name)
            XCTAssertEqual(EntryMeta.kindWord(for: note), item.word, name)

            // A bowl: in exactly one group, the one of its kind.
            let content = ProjectContent(of: bowl, notes: [note])
            let groups = ProjectFilter.allCases.filter { $0 != .all && content.count($0) == 1 }
            XCTAssertEqual(groups.map(\.kind), [item.kind], name)
            XCTAssertEqual(content.count(.all), 1, name)
            XCTAssertEqual(ProjectContent.byProject([note])[Projects.key(bowl)]?.count(.all), 1, name)

            // The Mac's filter: one group in a bowl, the search's kinds in the search.
            XCTAssertEqual(KindFilter.allCases.filter { $0.matches(note) }.map(\.kind), [item.kind], name)
            XCTAssertEqual(Set(KindFilter.allCases.filter { $0.matchesInSearch(note) }.map(\.kind)), Set(item.search.map(\.kind)), name)

            // The search: its kind and what it holds.
            XCTAssertEqual(Set(SearchKind.allCases.filter { $0.matches(note) }), item.search, name)

            // Smart filters as the search; To-dos every to-do.
            XCTAssertEqual(SmartFilterKind.openTodos.matches(note), item.search.contains(.todos), name)
            XCTAssertEqual(SmartFilterKind.todos.matches(note), note.isTodo, name)
            XCTAssertEqual(SmartFilterKind.meetings.matches(note), item.search.contains(.meetings), name)
            XCTAssertEqual(SmartFilterKind.notes.matches(note), item.search.contains(.notes), name)
            XCTAssertEqual(SmartFilterKind.links.matches(note), item.search.contains(.links), name)
            XCTAssertEqual(SmartFilterKind.images.matches(note), item.search.contains(.images), name)
            XCTAssertEqual(SmartFilterKind.files.matches(note), item.search.contains(.files), name)
        }
    }

    /// A to-do keeps what it holds: a recording's menus, a link's, a file's sharing; the type row names what it holds.
    func testATodoKeepsWhatItsContentCanDo() throws {
        let context = try TestStore.context()
        let meeting = Self.todo(F.meeting(in: context))
        let more = EntryMenus.more(for: meeting, context: EntryContext(), platform: .iPhone).flatMap { $0 }
        XCTAssertTrue(more.contains(.continueRecording))
        XCTAssertTrue(more.contains(.markDone))
        XCTAssertEqual(EntryMenus.share(for: meeting), .exportSheet)
        XCTAssertEqual(EntryDetails.typeName(for: meeting), "Meeting")
        XCTAssertTrue(EntryMenus.ai(for: meeting, context: EntryContext()).flatMap { $0 }.contains(.suggestTodos))

        let link = Self.todo(F.link(in: context))
        XCTAssertTrue(EntryMenus.more(for: link, context: EntryContext(), platform: .iPhone).flatMap { $0 }.contains(.openInBrowser))
        XCTAssertEqual(EntryMenus.share(for: link), .url)
        XCTAssertFalse(EntryMenus.ai(for: link, context: EntryContext()).flatMap { $0 }.contains(.suggestTodos), "a link never produces tasks")

        let pdf = Self.todo(F.pdf(in: context))
        XCTAssertEqual(EntryMenus.share(for: pdf), .file)
        XCTAssertEqual(EntryDetails.typeName(for: pdf), "PDF")
    }

    /// A link is never made a to-do by the app: only the user can (`Note.canBeTodo` is false for saved things).
    func testALinkIsNoTodoOfItsOwn() throws {
        let context = try TestStore.context()
        let link = F.link(in: context)
        XCTAssertFalse(link.canBeTodo)
        XCTAssertEqual(EntryKind(link), .link)
    }
}
