import UIKit
import XCTest
@testable import Porridge

/// The places: the counts on Today's and the Inbox's tab (and the Mac's sidebar rows), where Today's former "Up Next"
/// to-dos are now, the tab order, the links and shortcuts that open a place, and where a page belongs.
@MainActor
final class PlacesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func day(_ offset: Int) -> String {
        Todos.dueKey(Calendar.current.date(byAdding: .day, value: offset, to: now)!)
    }

    private func todo(_ title: String, due: String?, done: Bool = false, deleted: Bool = false) -> Note {
        let note = Note()
        note.title = title
        note.todoState = done ? .done : .open
        note.todoDueDay = due
        note.projectIDs = ["bowl"]
        if deleted { note.deletedAt = now }
        return note
    }

    func testTodayCountsOpenTodosDueTodayOrBefore() {
        let notes = [
            todo("late", due: day(-3)),
            todo("today", due: day(0)),
            todo("tomorrow", due: day(1)),
            todo("undated", due: nil),
            todo("done", due: day(0), done: true),
            todo("deleted", due: day(0), deleted: true),
        ]
        XCTAssertEqual(Places.todayCount(notes, now: now), 2)
    }

    func testInboxCountsEverythingInNoBowl() {
        let waiting = Note()
        let filed = Note()
        filed.projectIDs = ["bowl"]
        let deleted = Note()
        deleted.deletedAt = now
        XCTAssertEqual(Places.inboxCount([waiting, filed, deleted]), 1)
    }

    /// Today has no "Up Next" (owner decision of 2026-11-27): today shows only what is due today or before; the open
    /// to-dos of the next days are on the To-dos page under "Upcoming" and on their own day when Today is paged.
    func testLaterTodosAreUnderUpcomingAndOnTheirDay() {
        let notes = [
            todo("in eight", due: day(8)),
            todo("in two", due: day(2)),
            todo("today", due: day(0)),
            todo("tomorrow", due: day(1)),
            todo("done", due: day(3), done: true),
        ]
        XCTAssertEqual(TodayTodos.open(notes, now: now).map(\.title), ["today"])
        let upcoming = Todos.dueGroups(notes.filter { !$0.isDone }, now: now).first { $0.title == "Upcoming" }
        XCTAssertEqual(upcoming?.notes.map(\.title), ["tomorrow", "in two", "in eight"])
        let inTwo = Calendar.current.date(byAdding: .day, value: 2, to: now)!
        XCTAssertEqual(TodayTodos.open(notes, on: inTwo, now: now).map(\.title), ["in two"])
    }

    func testNewThisWeekCountsEntriesOfTheWeek() {
        let fresh = Note()
        fresh.createdAt = now
        let old = Note()
        old.createdAt = now.addingTimeInterval(-30 * 86_400)
        let gone = Note()
        gone.createdAt = now
        gone.deletedAt = now
        XCTAssertEqual(Places.newThisWeek([fresh, old, gone], now: now), 1)
    }

    /// `porridge://today`, `porridge://bowls`, `porridge://todos` and `porridge://inbox` open their place.
    func testPlaceLinks() {
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://today")!), .openToday)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://bowls")!), .openBowls)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://todos")!), .openTodos)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://inbox")!), .openInbox)
        XCTAssertEqual(QuickAction.openToday.url.absoluteString, "porridge://today")
        XCTAssertEqual(QuickAction.openBowls.url.absoluteString, "porridge://bowls")
    }

    /// Each page opened from elsewhere lands on its place's stack: the bowls' pages and Settings on Bowls. To-dos and
    /// the chat are places of their own (owner revision 13), on a phone shown by the Inbox and the Search tab.
    func testPagesBelongToTheirPlace() {
        XCTAssertEqual(ListPage.project(UUID()).place, .bowls)
        XCTAssertEqual(ListPage.smartFilter(UUID()).place, .bowls)
        XCTAssertEqual(ListPage.archive.place, .bowls)
        XCTAssertEqual(ListPage.trash.place, .bowls)
        // Settings and its pages are on Search's stack (d2ea670).
        XCTAssertEqual(ListPage.settings.place, .search)
        XCTAssertEqual(ListPage.voices.place, .search)
        XCTAssertEqual(ListPage.acknowledgements.place, .search)
        XCTAssertEqual(ListPage.chat.place, .chat)
        XCTAssertEqual(ListPage.todos.place, .todos)
        XCTAssertEqual(Place(root: .inbox), .inbox)
        XCTAssertEqual(Place(root: .todos), .todos)
        XCTAssertEqual(Place(root: .chat), .chat)
        XCTAssertEqual(Place.allCases.map(\.root), [.today, .inbox, .todos, .bowls, .search, .chat])
    }

    /// Places per platform (owner revision 13): the iPad's sidebar (and its ⌘1–⌘6) lists the six places in this order;
    /// a phone shows five of them as tabs, one page each (owner revision of 2026-11-27: no switches), and Chat as a page
    /// of Search's stack. One state, two drawings: a window made narrow on Chat shows Search with the chat page on it.
    func testSixPlacesInFiveTabs() {
        XCTAssertEqual(Place.allCases, [.today, .inbox, .todos, .bowls, .search, .chat])
        XCTAssertEqual(Place.allCases.map(\.tabTitle), ["Today", "Inbox", "To-dos", "Bowls", "Search", "Chat"])
        XCTAssertEqual(Place.allCases.map(\.tab), [.today, .inbox, .todos, .bowls, .search, .search])
        // The tabs' order (owner, 2026-11-27): Today · Bowls · To-dos · Inbox · Search; the sidebar keeps `allCases`.
        XCTAssertEqual(Place.tabs, [.today, .bowls, .todos, .inbox, .search])
        XCTAssertEqual(Place.tabs.map(\.tabTitle), ["Today", "Bowls", "To-dos", "Inbox", "Search"])
        XCTAssertFalse(Place.tabs.contains(.chat), "Chat is a tab")
        for place in Place.tabs { XCTAssertEqual(place.tab, place, "\(place) is not a tab of its own") }
        XCTAssertEqual(Place.todos.tabSymbol, "checklist", "To-dos wears the to-do's symbol")
        XCTAssertEqual(Place.chat.tabSymbol, Places.chatSymbol)
    }

    /// An entry link waits until the entry can be opened (cold start: before the list has loaded it).
    func testEntryLinkWaitsUntilTaken() {
        let id = UUID()
        XCTAssertTrue(EntryLinkRouter.handle(URL(string: "porridge://entry/\(id.uuidString)")!))
        XCTAssertEqual(EntryLinkRouter.waiting, id)
        XCTAssertEqual(EntryLinkRouter.waiting, id, "looking does not take it")
        XCTAssertEqual(EntryLinkRouter.take(), id)
        XCTAssertNil(EntryLinkRouter.waiting)
    }

    /// The tab bar (owner revision of 2026-11-27): Today · Bowls · To-dos · Inbox · Search, "+" right of them and no
    /// tab; the chat is a page pushed onto Search's stack, the open to-dos a tab of their own.
    func testTheTabBarIsFivePlacesWithPlusBeside() {
        XCTAssertEqual(ListPage.chat.place.tab, .search, "the chat is not on Search's stack on a phone")
        XCTAssertEqual(ListPage.todos.place.tab, .todos)
        XCTAssertEqual(ListPage.search.place, .search)
        XCTAssertEqual(ListPage.settings.place, .search, "Settings is not on Search's stack")
        XCTAssertEqual(Place(root: .chat), .chat, "Chat is no place of its own on an iPad")
        XCTAssertEqual(Place(root: .todos), .todos)
    }

    /// "+" (owner revision of 2026-11-27, owner 2026-11-27: no taller than the bar): a round button of its own right
    /// of the bar, as tall as the bar with the same middle (same top and bottom edge), whole on screen; the five tabs keep room for their names, and a badge
    /// "120" on the Inbox ends before the symbol of its right neighbour Search (which has no badge), before its name
    /// too, and inside the capsule.
    func testThePlusStandsBesideTheBarAndTheTabsKeepTheirRoom() {
        let font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        let longestTitle = Place.tabs.map { ($0.tabTitle as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        for width in [CGFloat(375), 390, 393, 402, 440] {
            let layout = TabBarLayout(width: width)
            XCTAssertEqual(layout.diameter, TabBarLayout.height, "at \(width) pt the circle is not as tall as the bar")
            XCTAssertGreaterThanOrEqual(layout.diameter, 44, "at \(width) pt the circle is too small to tap")
            XCTAssertEqual(layout.circleTopFromBottom, TabBarLayout.bottomGap + TabBarLayout.height, accuracy: 0.01,
                           "at \(width) pt the circle's top is not the bar's")
            XCTAssertEqual(layout.circleTopFromBottom - layout.diameter / 2, TabBarLayout.barCenterFromBottom, accuracy: 0.01,
                           "at \(width) pt the circle's middle is not the bar's")
            XCTAssertEqual(layout.groupWidth, layout.barWidth + TabBarLayout.addGap + layout.diameter, accuracy: 0.01)
            XCTAssertLessThanOrEqual(layout.groupWidth + 2 * layout.margin, width + 0.5, "at \(width) pt the bar leaves the screen")
            XCTAssertEqual(layout.tabCenter(4) + layout.tabWidth / 2 + TabBarLayout.padding, layout.barWidth, accuracy: 0.01,
                           "at \(width) pt the tabs do not fill the bar")
            XCTAssertGreaterThanOrEqual(layout.tabWidth, 53.5, "at \(width) pt the tabs are too narrow")
            XCTAssertLessThanOrEqual(longestTitle + 8, layout.tabWidth, "at \(width) pt a tab's name does not fit")
            XCTAssertEqual(Place.tabs[TabBarLayout.inboxIndex + 1], .search, "Search is not right of the Inbox")
            let badgeEnd = layout.inboxBadgeEnd(width: TabBarLayout.threeDigitBadge)
            XCTAssertLessThanOrEqual(badgeEnd, layout.inboxNeighbourSymbolStart,
                                     "at \(width) pt a badge 120 reaches the symbol of Search")
            // Search's name: the badge ends before it, or stands wholly above it.
            let searchTitle = (Place.search.tabTitle as NSString).size(withAttributes: [.font: font]).width
            XCTAssertTrue(badgeEnd <= layout.inboxNeighbourTitleStart(width: searchTitle) || TabBarLayout.badgeBottom < TabBarLayout.titleTop,
                          "at \(width) pt a badge 120 reaches Search's name")
            XCTAssertLessThanOrEqual(badgeEnd, layout.barInnerEnd, "at \(width) pt a badge 120 leaves the capsule")
            // The pages keep the bar and the circle free: the last rows stay reachable above them.
            XCTAssertGreaterThanOrEqual(layout.contentInset, layout.circleTopFromBottom)
            XCTAssertEqual(layout.contentInset, TabBarLayout.bottomGap + TabBarLayout.height + TabBarLayout.contentGap,
                           accuracy: 0.01, "at \(width) pt the pages keep more room than the bar needs")
        }
    }

    /// Bowls has no switch any more (owner revision 13); Archive and Recently Deleted are pages pushed onto the Bowls
    /// stack, the Weekly Review a page of Today's.
    func testThePagesOfBowlsAndTodayHaveTheirStacks() {
        XCTAssertEqual(ListPage.archive.place, .bowls)
        XCTAssertEqual(ListPage.trash.place, .bowls)
        XCTAssertEqual(ListPage.weeklyReview.place, .today)
        XCTAssertNil(Place(root: .archive), "Archive is no place of its own")
        XCTAssertNil(Place(root: .trash), "Recently Deleted is no place of its own")
        XCTAssertNil(Place(root: .weeklyReview), "the Weekly Review is no place of its own")
    }

    /// The chat page's back pill inside the chat: from a chat picked in All Chats back to the list, from any other chat
    /// and from All Chats to the chat's start; New Chat starts an empty chat about the bowl it was opened from.
    @MainActor
    func testTheChatSideGoesBack() {
        let navigation = ChatNavigation()
        let id = UUID()
        navigation.showsList = true
        navigation.openFromList(id)
        XCTAssertEqual(navigation.openID, id)
        XCTAssertFalse(navigation.showsList)
        navigation.back()
        XCTAssertTrue(navigation.showsList, "back from a chat picked in All Chats is not the list")
        navigation.back()
        XCTAssertFalse(navigation.showsList)
        XCTAssertNil(navigation.openID, "back from All Chats is not the chat's start")
        navigation.open(from: "bowl-a", threads: [])
        navigation.openID = id
        navigation.back()
        XCTAssertNil(navigation.openID, "back from a chat is not the chat's start")
        XCTAssertFalse(navigation.showsList)
        XCTAssertEqual(navigation.newScope, "bowl-a", "the new chat is not about the bowl")
    }

    func testTheChatLinkOpensTheChat() {
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://chat")!), .openChat)
        XCTAssertEqual(QuickAction.openChat.url.absoluteString, "porridge://chat")
        // Search, whose stack the chat page is on.
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://search")!), .search(""))
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://search?q=Q4")!), .search("Q4"))
    }

    // MARK: What's New

    func testWhatsNewShowsOnceAfterAnEarlierVersionAndNeverAfterOnboarding() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WhatsNewTests"))
        defaults.removePersistentDomain(forName: "WhatsNewTests")
        defer { defaults.removePersistentDomain(forName: "WhatsNewTests") }
        XCTAssertFalse(WhatsNew.shows(in: defaults), "a new install sees the onboarding, not the card")
        defaults.set(true, forKey: AppSettings.onboardingDoneKey)
        XCTAssertTrue(WhatsNew.shows(in: defaults), "someone who used an earlier version sees it")
        WhatsNew.dismiss(in: defaults)
        XCTAssertFalse(WhatsNew.shows(in: defaults), "once put away it stays away")
    }

    func testWhatsNewNamesEveryChangeOnBothPlatforms() {
        for mac in [false, true] {
            let titles = WhatsNew.items(mac: mac).map(\.title)
            XCTAssertEqual(titles.count, 7)
            XCTAssertTrue(titles.contains("Three Places"))
            XCTAssertTrue(titles.contains("Details"))
            XCTAssertTrue(titles.contains("Search or Ask"))
            XCTAssertTrue(titles.contains("Triage"))
            XCTAssertTrue(titles.contains("Today Shows What Is Open"))
        }
        XCTAssertEqual(WhatsNew.places(mac: false).count, 6)
        XCTAssertEqual(WhatsNew.places(mac: true).count, 6)
        let phone = WhatsNew.items(mac: false).map(\.text).joined(separator: " ")
        XCTAssertTrue(phone.contains("Chat in Search’s bar"), "the chat button in Search is named")
        XCTAssertTrue(phone.contains("“+” beside them"), "the + beside the tab bar is named")
        XCTAssertTrue(phone.contains("gear for Settings"), "the gear in Search is named")
        XCTAssertTrue(phone.contains("To-dos tab"), "the To-dos tab is named")
        XCTAssertFalse(phone.contains("side of") || phone.contains("Switch"), "a switch's side is still named")
        XCTAssertFalse(phone.contains("in the middle"), "+ is still in the middle")
        let mac = WhatsNew.items(mac: true).map(\.text).joined(separator: " ")
        XCTAssertTrue(mac.contains("Today, Inbox, To-dos and Bowls lead the sidebar (⌘1–4)"), "the Mac's sidebar keys are named")
        XCTAssertFalse(phone.contains("Chat tab"), "Chat has no tab of its own any more")
        // The onboarding's last page: the tab bar from left to right.
        XCTAssertEqual(WhatsNew.places(mac: false).map(\.title), ["Today", "Bowls", "To-dos", "Inbox", "Search and Chat", "Add"])
        XCTAssertTrue(phone.contains("Today, Bowls, To-dos, Inbox and Search are the tabs"), "the tabs are not named in their order")
        XCTAssertEqual(WhatsNew.places(mac: true).map(\.title), ["Today", "Inbox", "To-dos", "Bowls", "Chat", "Search or Ask (⌘K)"])
        XCTAssertTrue(phone.contains("Swipe"), "the Inbox swipes are named")
        XCTAssertTrue(phone.contains("Move · Done · More"), "the selection bar is named")
        XCTAssertFalse(phone.contains("Later"), "there is no Later any more")
        XCTAssertFalse(phone.contains("Bucket") || phone.contains("Project"), "the container is a Bowl")
    }
}
