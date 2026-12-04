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
    /// to-dos of the next days are under "Upcoming" when Search lists to-dos (`Todos.dueGroups`) and on their own day
    /// when Today is paged.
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

    /// `porridge://today`, `porridge://bowls` and `porridge://inbox` open their place; `porridge://todos`, the To-dos
    /// page's link until 2026-12-02 (a widget, a shortcut or a link elsewhere may still hold it), opens Today, where the
    /// open to-dos are.
    func testPlaceLinks() {
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://today")!), .openToday)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://bowls")!), .openBowls)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://todos")!), .openToday)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://TODOS")!), .openToday)
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://inbox")!), .openInbox)
        XCTAssertEqual(QuickAction.openToday.url.absoluteString, "porridge://today")
        XCTAssertEqual(QuickAction.openBowls.url.absoluteString, "porridge://bowls")
    }

    /// Each page opened from elsewhere lands on its place's stack: the bowls' pages on Bowls, a smart filter on Smart
    /// (owner, 2026-12-02), Settings on Today.
    func testPagesBelongToTheirPlace() {
        XCTAssertEqual(ListPage.project(UUID()).place, .bowls)
        XCTAssertEqual(ListPage.smartFilter(UUID()).place, .smart)
        XCTAssertEqual(ListPage.smartFilter(UUID()).place.tab, .smart, "a smart filter opens on Smart's tab")
        XCTAssertEqual(ListPage.archive.place, .bowls)
        XCTAssertEqual(ListPage.trash.place, .bowls)
        // Settings and its pages are on Today's stack, its bar has the gear (owner, 2026-12-01; before, Search's).
        XCTAssertEqual(ListPage.settings.place, .today)
        XCTAssertEqual(ListPage.voices.place, .today)
        XCTAssertEqual(ListPage.acknowledgements.place, .today)
        XCTAssertEqual(ListPage.calendarAccount.place, .today)
        XCTAssertEqual(ListPage.calendars(SyncAccount.appleID).place, .today)
        XCTAssertEqual(ListPage.smart.place, .smart)
        XCTAssertEqual(Place(root: .inbox), .inbox)
        XCTAssertEqual(Place(root: .smart), .smart)
        XCTAssertNil(Place(root: .smartFilter(UUID())), "a smart filter is a page, no place")
        XCTAssertEqual(Place.allCases.map(\.root), [.today, .inbox, .smart, .bowls, .search])
    }

    /// Places per platform (owner revision 13): the iPad's sidebar (and its ⌘1–⌘5) lists the five places in this order
    /// (owner, 2026-12-01: Chat is Search's conversation, no place of its own); a phone shows four of them as tabs, one
    /// page each (owner revision of 2026-11-27: no switches), the Inbox as a page of Bowls' (owner, 2026-11-30: no Inbox
    /// tab, its row on top of Bowls). One state, two drawings: a window made narrow on the Inbox shows Bowls with that
    /// page on it. Smart took To-dos' place (owner, 2026-12-02): third tab, ⌘3.
    func testFivePlacesInFourTabs() {
        XCTAssertEqual(Place.allCases, [.today, .inbox, .smart, .bowls, .search])
        XCTAssertEqual(Place.allCases.map(\.tabTitle), ["Today", "Inbox", "Recipes", "Bowls", "Search"])
        XCTAssertEqual(Place.allCases.map(\.tab), [.today, .bowls, .smart, .bowls, .search])
        XCTAssertEqual(Place.allCases.filter(\.isPageOnPhone), [.inbox])
        // The tabs' order: Today · Bowls · Smart · Search; the sidebar keeps `allCases`.
        XCTAssertEqual(Place.tabs, [.today, .bowls, .smart, .search])
        XCTAssertEqual(Place.tabs.map(\.tabTitle), ["Today", "Bowls", "Recipes", "Search"])
        XCTAssertFalse(Place.tabs.contains(.inbox), "the Inbox is a tab")
        for place in Place.tabs { XCTAssertEqual(place.tab, place, "\(place) is not a tab of its own") }
        XCTAssertEqual(Place.smart.tabSymbol, "line.3.horizontal.decrease.circle", "Smart wears the smart filters' symbol")
        XCTAssertEqual(Place.allCases.firstIndex(of: .smart), 2, "⌘3 opens Smart")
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

    /// The tab bar (owner revision of 2026-11-27; owner, 2026-11-30: no Inbox tab; owner, 2026-12-02: Smart where
    /// To-dos was): Today · Bowls · Smart · Search, "+" right of them and no tab; the chat is Search itself, the Inbox a
    /// page pushed onto Bowls', the smart filters a tab of their own.
    func testTheTabBarIsFourPlacesWithPlusBeside() {
        XCTAssertEqual(ListPage.inbox.place.tab, .bowls, "the Inbox is not on Bowls' stack on a phone")
        XCTAssertEqual(Place(root: .inbox), .inbox, "the Inbox is no place of its own on an iPad")
        XCTAssertEqual(ListPage.smart.place.tab, .smart)
        XCTAssertEqual(ListPage.search.place, .search)
        XCTAssertEqual(ListPage.settings.place, .today, "Settings is not on Today's stack")
        XCTAssertEqual(Place(root: .smart), .smart)
    }

    /// "+" (owner revision of 2026-11-27, owner 2026-11-27: no taller than the bar): a round button of its own right
    /// of the bar, as tall as the bar with the same middle (same top and bottom edge), whole on screen; the four tabs keep room for their names, and a badge
    /// "120" on Bowls (the Inbox's count) ends before the symbol of its right neighbour Smart (which has no badge),
    /// before its name too, and inside the capsule.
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
            XCTAssertEqual(layout.tabCenter(Place.tabs.count - 1) + layout.tabWidth / 2 + TabBarLayout.padding, layout.barWidth, accuracy: 0.01,
                           "at \(width) pt the tabs do not fill the bar")
            XCTAssertGreaterThanOrEqual(layout.tabWidth, 53.5, "at \(width) pt the tabs are too narrow")
            XCTAssertLessThanOrEqual(longestTitle + 8, layout.tabWidth, "at \(width) pt a tab's name does not fit")
            XCTAssertEqual(Place.tabs[TabBarLayout.bowlsIndex + 1], .smart, "Smart is not right of Bowls")
            let badgeEnd = layout.bowlsBadgeEnd(width: TabBarLayout.threeDigitBadge)
            XCTAssertLessThanOrEqual(badgeEnd, layout.bowlsNeighbourSymbolStart,
                                     "at \(width) pt a badge 120 reaches the symbol of Smart")
            // Smart's name: the badge ends before it, or stands wholly above it.
            let neighbourTitle = (Place.smart.tabTitle as NSString).size(withAttributes: [.font: font]).width
            XCTAssertTrue(badgeEnd <= layout.bowlsNeighbourTitleStart(width: neighbourTitle) || TabBarLayout.badgeBottom < TabBarLayout.titleTop,
                          "at \(width) pt a badge 120 reaches Smart's name")
            XCTAssertLessThanOrEqual(badgeEnd, layout.barInnerEnd, "at \(width) pt a badge 120 leaves the capsule")
            // The pages keep the bar and the circle free: the last rows stay reachable above them.
            XCTAssertGreaterThanOrEqual(layout.contentInset, layout.circleTopFromBottom)
            XCTAssertEqual(layout.contentInset, TabBarLayout.bottomGap + TabBarLayout.height + TabBarLayout.contentGap,
                           accuracy: 0.01, "at \(width) pt the pages keep more room than the bar needs")
        }
    }

    /// Bowls has no switch any more (owner revision 13); Archive and Recently Deleted are pages pushed onto the Bowls
    /// stack, Settings a page of Today's.
    func testThePagesOfBowlsAndTodayHaveTheirStacks() {
        XCTAssertEqual(ListPage.archive.place, .bowls)
        XCTAssertEqual(ListPage.trash.place, .bowls)
        XCTAssertEqual(ListPage.settings.place, .today)
        XCTAssertNil(Place(root: .archive), "Archive is no place of its own")
        XCTAssertNil(Place(root: .trash), "Recently Deleted is no place of its own")
        XCTAssertNil(Place(root: .settings), "Settings is no place of its own")
    }

    /// The back pill on Search (owner, 2026-12-01: Chat and Search one page): from a chat picked in All Chats back to
    /// the list, from All Chats and from the conversation to the results; the chat stays on the card.
    @MainActor
    func testTheChatSideGoesBack() {
        let navigation = ChatNavigation()
        let id = UUID()
        navigation.showsList = true
        navigation.openFromList(id)
        XCTAssertEqual(navigation.openID, id)
        XCTAssertFalse(navigation.showsList)
        XCTAssertTrue(navigation.showsConversation)
        navigation.back()
        XCTAssertTrue(navigation.showsList, "back from a chat picked in All Chats is not the list")
        navigation.back()
        XCTAssertFalse(navigation.showsList)
        XCTAssertFalse(navigation.canGoBack, "back from All Chats is not the results")
        XCTAssertEqual(navigation.openID, id, "the chat left the card")
        navigation.open(from: "bowl-a", threads: [])
        XCTAssertNil(navigation.openID, "a bowl without a chat does not start at a new chat")
        XCTAssertTrue(navigation.showsConversation)
        navigation.openID = id
        navigation.back()
        XCTAssertFalse(navigation.showsConversation, "back from a chat is not the results")
        XCTAssertEqual(navigation.openID, id)
    }

    func testTheChatLinkOpensTheChat() {
        XCTAssertEqual(QuickAction(url: URL(string: "porridge://chat")!), .openChat)
        XCTAssertEqual(QuickAction.openChat.url.absoluteString, "porridge://chat")
        // Search, which the chat is part of.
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
            XCTAssertEqual(titles.count, 9)
            XCTAssertTrue(titles.contains("To-dos with Reminders"), "the to-do sync is named")
            XCTAssertTrue(titles.contains("Recordings Stay Here"), "recordings no longer synced and deleted after the transcript is named")
            XCTAssertTrue(titles.contains("Four Places"))
            XCTAssertTrue(titles.contains("Details"))
            XCTAssertTrue(titles.contains("Search or Ask"))
            XCTAssertTrue(titles.contains("Triage"))
            XCTAssertTrue(titles.contains("Today Shows What Is Open"))
        }
        XCTAssertEqual(WhatsNew.places(mac: false).count, 5, "the Inbox is no tab of its own (owner, 2026-11-30)")
        XCTAssertEqual(WhatsNew.places(mac: true).count, 5, "Search and Chat share the sidebar's row (owner, 2026-12-04)")
        let phone = WhatsNew.items(mac: false).map(\.text).joined(separator: " ")
        // Chat is Search's conversation (owner, 2026-12-01): no button in Search's bar, "✦ Ask" in the field asks.
        XCTAssertTrue(phone.contains("Ask puts it to Porridge"), "asking in Search is named")
        XCTAssertFalse(phone.contains("Chat in Search’s bar") || phone.contains("Chat and the gear"), "a Chat button in Search's bar is still named")
        XCTAssertTrue(WhatsNew.places(mac: false)[3].text.contains("“✦ Ask” in its field"), "the onboarding's Search does not name ✦ Ask")
        XCTAssertTrue(phone.contains("“+” beside them"), "the + beside the tab bar is named")
        XCTAssertTrue(phone.contains("gear for Settings is in Today’s bar"), "the gear in Today is not named")
        XCTAssertFalse(phone.contains("To-dos tab") || phone.contains("To-dos page"), "the To-dos tab is still named")
        XCTAssertFalse(phone.contains("side of") || phone.contains("Switch"), "a switch's side is still named")
        XCTAssertFalse(phone.contains("in the middle"), "+ is still in the middle")
        let mac = WhatsNew.items(mac: true).map(\.text).joined(separator: " ")
        XCTAssertFalse(phone.contains("Weekly Review") || mac.contains("Weekly Review"), "the Weekly Review is still named")
        XCTAssertTrue(mac.contains("Today, Inbox, Recipes and Bowls lead the sidebar (⌘1–4)"), "the Mac's sidebar keys are named")
        XCTAssertFalse(phone.contains("Chat tab"), "Chat has no tab of its own any more")
        // The onboarding's last page: the tab bar from left to right.
        XCTAssertEqual(WhatsNew.places(mac: false).map(\.title), ["Today", "Bowls", "Recipes", "Search and Chat", "Add"])
        XCTAssertTrue(WhatsNew.places(mac: false)[1].text.hasPrefix("The Inbox on top"), "Bowls does not name the Inbox on top")
        XCTAssertTrue(phone.contains("Today, Bowls, Recipes and Search are the tabs"), "the tabs are not named in their order")
        XCTAssertTrue(phone.contains("The Inbox is the first row of Bowls"), "where the Inbox went is not named")
        XCTAssertEqual(WhatsNew.places(mac: true).map(\.title), ["Today", "Inbox", "Recipes", "Bowls", "Search and Chat"])
        XCTAssertTrue(mac.contains("Search and Chat share a row (⌘5)"), "the Mac's shared Search row is not named")
        XCTAssertFalse(WhatsNew.places(mac: false)[1].text.lowercased().contains("recipe"), "Bowls still names the recipes")
        XCTAssertTrue(phone.contains("Swipe"), "the Inbox swipes are named")
        XCTAssertTrue(phone.contains("Move · Done · More"), "the selection bar is named")
        XCTAssertFalse(phone.contains("Later"), "there is no Later any more")
        XCTAssertFalse(phone.contains("Bucket") || phone.contains("Project"), "the container is a Bowl")
    }
}
