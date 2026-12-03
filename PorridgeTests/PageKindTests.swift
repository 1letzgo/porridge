import XCTest
@testable import Porridge

/// The heads of the list pages, read from one place (`PageKind`) by the iPhone's pages and tabs and the Mac's header
/// and sidebar: the values each place had of its own before.
@MainActor
final class PageKindTests: XCTestCase {
    func testHeadsKeepTheirTitlesSymbolsAndColors() {
        let expected: [(PageKind, String, String, PageKind.Tint)] = [
            (.today, "Today", "calendar", .navy),
            (.inbox, "Inbox", "tray.fill", .sky),
            (.smart, "Smart", "line.3.horizontal.decrease.circle", .navy),
            (.bowls, "Bowls", Places.bowlsSymbol, .bowl),
            (.project, "Bowl", "folder.fill", .bowl),
            (.smartFilter, "Smart Filter", "line.3.horizontal.decrease", .navy),
            (.search, "Search", "magnifyingglass", .navy),
            (.chat, "Chat", Places.chatSymbol, .navy),
            (.archive, "Archive", "archivebox.fill", .navy),
            (.trash, "Recently Deleted", "trash.fill", .danger),
            (.settings, "Settings", "gearshape.fill", .sky),
            (.voices, "Known Voices", "person.2.fill", .sky),
            (.acknowledgements, "Acknowledgements", "heart.text.square.fill", .sky),
            (.calendarAccount, "Reminders", "checklist", .sky),
            (.calendars, "Calendar", "calendar", .sky),
        ]
        XCTAssertEqual(expected.count, PageKind.allCases.count)
        for (kind, title, symbol, tint) in expected {
            XCTAssertEqual(kind.head(), PageKind.Head(title: title, symbol: symbol, tint: tint), "\(kind)")
        }
    }

    func testNamedPagesAndAMissingBowl() {
        XCTAssertEqual(PageKind.project.head(name: "Garden"), .init(title: "Garden", symbol: "folder.fill", tint: .bowl))
        XCTAssertEqual(PageKind.project.head(name: nil, missingBowlTint: .sky).tint, .sky, "the iPhone: a gone bowl is sky")
        XCTAssertEqual(PageKind.project.head(name: "Garden", missingBowlTint: .sky).tint, .bowl)
        XCTAssertEqual(PageKind.today.head(name: "Tue 1").title, "Tue 1")
        XCTAssertEqual(PageKind.chat.head(name: "All Chats").title, "All Chats")
    }

    func testPlacesReadTheirRootPage() {
        XCTAssertEqual(Place.allCases.map(\.tabTitle), ["Today", "Inbox", "Smart", "Bowls", "Search"])
        XCTAssertEqual(Place.allCases.map(\.tabSymbol), ["calendar", "tray.fill", "line.3.horizontal.decrease.circle", Places.bowlsSymbol, "magnifyingglass"])
        XCTAssertEqual(Place.allCases.map(\.root.kind), [.today, .inbox, .smart, .bowls, .search])
        let pages: [ListPage] = [.today, .inbox, .smart, .bowls, .search, .project(UUID()), .smartFilter(UUID()), .archive,
                                 .trash, .settings, .voices, .acknowledgements, .calendarAccount, .calendars(SyncAccount.appleID)]
        // Chat is no page on the iPhone and the iPad any more (owner, 2026-12-01: Search's conversation); its kind is the Mac's.
        XCTAssertEqual(Set(pages.map { "\($0.kind)" }).count, PageKind.allCases.count - 1, "every page kind but the Mac's Chat is reached")
    }
}
