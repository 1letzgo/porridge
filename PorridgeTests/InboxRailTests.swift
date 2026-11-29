import SwiftData
import XCTest
@testable import Porridge

/// The Mac's Inbox rail (woday stage 6, `InboxRail`, `RailScope`, `SideRoom`): what each scope shows, the Filter, a
/// bowl that went, what the capture line makes, and the window's width rules. Shared code, tested here because the
/// Mac has no test target.
@MainActor
final class InboxRailTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Monday, 30 November 2026, 10:00.
    private var now: Date { berlin.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10))! }

    private func entry(_ title: String, todo: Bool = false, done: Bool = false, due: String? = nil, bowl: NoteFolder? = nil,
                       created: Date? = nil, link: Bool = false) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        if todo { note.todoState = done ? .done : .open }
        note.todoDueDay = due
        if let bowl { note.projectIDs = [Projects.key(bowl)] }
        if link { note.url = "https://example.com/" + title }
        let date = created ?? now.addingTimeInterval(-3600)
        note.createdAt = date
        note.updatedAt = date
        return note
    }

    // MARK: Scope

    func testScopeIsKeptAsJSON() throws {
        let id = UUID()
        for scope in [RailScope.inbox, .todos, .noDueDate, .capturedToday, .bowl(id), .smartFilter(id)] {
            let data = try JSONEncoder().encode(scope)
            XCTAssertEqual(try JSONDecoder().decode(RailScope.self, from: data), scope)
        }
    }

    func testABowlThatWentFallsBackToTheInbox() {
        let kitchen = NoteFolder(name: "Kitchen")
        let old = NoteFolder(name: "Old")
        old.archivedAt = now
        let filter = SmartFilter(name: "Meetings", criteria: SmartFilterCriteria(kind: .meetings))
        XCTAssertEqual(InboxRail.resolved(.bowl(kitchen.id), bowls: [kitchen], filters: []), .bowl(kitchen.id))
        XCTAssertEqual(InboxRail.resolved(.bowl(UUID()), bowls: [kitchen], filters: []), .inbox, "deleted")
        XCTAssertEqual(InboxRail.resolved(.bowl(old.id), bowls: [kitchen, old], filters: []), .inbox, "archived")
        XCTAssertEqual(InboxRail.resolved(.smartFilter(filter.id), bowls: [], filters: [filter]), .smartFilter(filter.id))
        XCTAssertEqual(InboxRail.resolved(.smartFilter(UUID()), bowls: [], filters: [filter]), .inbox)
        XCTAssertEqual(InboxRail.title(.bowl(UUID()), bowls: [kitchen], filters: []), "Inbox")
        XCTAssertEqual(InboxRail.title(.bowl(kitchen.id), bowls: [kitchen], filters: []), "Kitchen")
        XCTAssertEqual(InboxRail.title(.noDueDate, bowls: [], filters: []), "No Due Date")
    }

    // MARK: What it shows

    func testEachScopeShowsItsEntries() {
        let kitchen = NoteFolder(name: "Kitchen")
        let inboxNote = entry("Ideas", created: now.addingTimeInterval(-60))
        let inboxTodo = entry("Call plumber", todo: true, due: "2026-12-02", created: now.addingTimeInterval(-120))
        let undated = entry("Plan holidays", todo: true, bowl: kitchen, created: now.addingTimeInterval(-86400 * 3))
        let late = entry("Renew insurance", todo: true, due: "2026-11-28", bowl: kitchen, created: now.addingTimeInterval(-86400 * 5))
        let done = entry("Book venue", todo: true, done: true, created: now.addingTimeInterval(-30))
        let filed = entry("Tiles", bowl: kitchen, created: now.addingTimeInterval(-86400 * 2))
        let deleted = entry("Gone")
        deleted.deletedAt = now
        let all = [inboxNote, inboxTodo, undated, late, done, filed, deleted]
        func titles(_ scope: RailScope, kind: SmartFilterKind? = nil) -> [String] {
            InboxRail.notes(scope, in: all, bowls: [kitchen], filters: [], kind: kind, now: now, calendar: berlin).map(\.title)
        }
        XCTAssertEqual(titles(.inbox), ["Book venue", "Ideas", "Call plumber"], "in no bowl, newest first, never deleted")
        XCTAssertEqual(titles(.todos), ["Renew insurance", "Call plumber", "Plan holidays"], "open ones by due day, undated last")
        XCTAssertEqual(titles(.noDueDate), ["Plan holidays"])
        XCTAssertEqual(titles(.capturedToday), ["Ideas", "Call plumber"], "made today, not a done to-do")
        XCTAssertEqual(Set(titles(.bowl(kitchen.id))), ["Plan holidays", "Renew insurance", "Tiles"])
        XCTAssertEqual(titles(.inbox, kind: .todos), ["Book venue", "Call plumber"], "the Filter narrows to a kind")
        XCTAssertEqual(titles(.inbox, kind: .notes), ["Ideas"])
        XCTAssertEqual(titles(.bowl(UUID())), titles(.inbox), "a bowl that went shows the Inbox")
    }

    func testEmptyTitles() {
        XCTAssertEqual(InboxRail.emptyTitle(.inbox, kind: nil), "Inbox Empty")
        XCTAssertEqual(InboxRail.emptyTitle(.noDueDate, kind: nil), "Every To-do Has a Day")
        XCTAssertEqual(InboxRail.emptyTitle(.inbox, kind: .links), "No Links Here")
    }

    // MARK: "New in Inbox…"

    func testReturnMakesANoteCommandReturnAToDo() {
        XCTAssertEqual(InboxRail.capture("  Buy stamps ", asTodo: false, scope: .inbox), .note("Buy stamps"))
        XCTAssertEqual(InboxRail.capture("Call Mom tomorrow", asTodo: true, scope: .inbox), .todo("Call Mom tomorrow"))
        XCTAssertNil(InboxRail.capture("   ", asTodo: true, scope: .inbox))
        // In To-dos and No Due Date Return makes a to-do too.
        XCTAssertEqual(InboxRail.capture("Plan the week", asTodo: false, scope: .todos), .todo("Plan the week"))
        XCTAssertEqual(InboxRail.capture("Plan the week", asTodo: false, scope: .noDueDate), .todo("Plan the week"))
    }

    func testAWebAddressIsALinkNeverAToDo() {
        XCTAssertEqual(InboxRail.capture("https://example.com/story", asTodo: true, scope: .todos), .link("https://example.com/story"))
        XCTAssertEqual(InboxRail.capture("www.example.com", asTodo: false, scope: .inbox), .link("https://www.example.com"))
        // A sentence with a site in it stays text; a bare word with a dot is no address.
        XCTAssertEqual(InboxRail.capture("read www.example.com later", asTodo: false, scope: .inbox), .note("read www.example.com later"))
        XCTAssertEqual(InboxRail.capture("e.g.", asTodo: false, scope: .inbox), .note("e.g."))
    }

    func testWhereNewThingsGo() {
        let kitchen = NoteFolder(name: "Kitchen")
        let shared = NoteFolder(name: "Shared")
        XCTAssertNil(InboxRail.destination(.inbox, bowls: [kitchen]))
        XCTAssertNil(InboxRail.destination(.capturedToday, bowls: [kitchen]))
        XCTAssertEqual(InboxRail.destination(.bowl(kitchen.id), bowls: [kitchen]), Projects.key(kitchen))
        XCTAssertNil(InboxRail.destination(.bowl(shared.id), bowls: [shared], isReadOnly: { $0 == shared.id }), "view only: the Inbox")
        XCTAssertEqual(InboxRail.placeholder(.inbox, bowls: []), "New in Inbox…")
        XCTAssertEqual(InboxRail.placeholder(.todos, bowls: []), "New To-do in Inbox…")
        XCTAssertEqual(InboxRail.placeholder(.bowl(kitchen.id), bowls: [kitchen]), "New in Kitchen…")
        XCTAssertEqual(InboxRail.placeholder(.bowl(shared.id), bowls: [shared], isReadOnly: { _ in true }), "New in Inbox…")
    }

    func testMakingTheEntry() throws {
        let context = try TestStore.context()
        let note = try XCTUnwrap(InboxRail.make(.note("Buy stamps"), bowl: nil, in: context, now: now))
        XCTAssertEqual(note.title, "Buy stamps")
        XCTAssertFalse(note.isTodo)
        XCTAssertTrue(note.isInInbox)
        let bowl = NoteFolder(name: "Kitchen")
        context.insert(bowl)
        let todo = try XCTUnwrap(InboxRail.make(.todo("Order tiles"), bowl: Projects.key(bowl), in: context, now: now))
        XCTAssertTrue(todo.isTodo)
        XCTAssertFalse(todo.isDone)
        XCTAssertEqual(todo.projectIDs, [Projects.key(bowl)])
        XCTAssertNil(todo.todoDue)
        XCTAssertNil(InboxRail.make(.link("https://example.com"), bowl: nil, in: context), "a link comes through the link import")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 2)
    }

    // MARK: The window's width (`SideRoom`)

    func testBelowSharedWidthTheLastOpenedStays() {
        let both = SideRoom.State(sidebarOpen: true, inspectorOpen: true)
        XCTAssertEqual(SideRoom.settle(both, width: 1280, railMode: true, lastOpened: .sidebar), both, "room for all")
        XCTAssertEqual(SideRoom.settle(both, width: 1129, railMode: true, lastOpened: .inspector),
                       SideRoom.State(sidebarOpen: false, inspectorOpen: true))
        XCTAssertEqual(SideRoom.settle(both, width: 1129, railMode: false, lastOpened: .sidebar),
                       SideRoom.State(sidebarOpen: true, inspectorOpen: false))
    }

    func testTheRailFoldsBelow880AndComesBack() {
        let rail = SideRoom.State(sidebarOpen: false, inspectorOpen: true)
        XCTAssertEqual(SideRoom.settle(rail, width: 880, railMode: true, lastOpened: .inspector), rail, "880 still holds it")
        let parked = SideRoom.settle(rail, width: 879, railMode: true, lastOpened: .inspector)
        XCTAssertEqual(parked, SideRoom.State(sidebarOpen: false, inspectorOpen: false, railParked: true))
        XCTAssertEqual(SideRoom.settle(parked, width: 900, railMode: true, lastOpened: .inspector), rail, "back once there is room")
        // Details and Record do not fold by this rule.
        XCTAssertEqual(SideRoom.settle(rail, width: 870, railMode: false, lastOpened: .inspector), rail)
        // Opened meanwhile, the sidebar keeps its place: the rail waits for room for both.
        var withSidebar = parked
        withSidebar.sidebarOpen = true
        XCTAssertEqual(SideRoom.settle(withSidebar, width: 1000, railMode: true, lastOpened: .sidebar), withSidebar)
        XCTAssertEqual(SideRoom.settle(withSidebar, width: 1130, railMode: true, lastOpened: .sidebar),
                       SideRoom.State(sidebarOpen: true, inspectorOpen: true))
        // Another mode chosen while folded: nothing comes back by itself.
        XCTAssertFalse(SideRoom.settle(parked, width: 1000, railMode: false, lastOpened: .inspector).inspectorOpen)
    }
}
