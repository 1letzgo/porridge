import SwiftData
import SwiftUI

/// iPad: an entry pushed over the conversation in the entry column (the place Chat).
struct DetailRoute: Hashable {
    let id: UUID
}

/// A page on the stack.
enum ListRoute: Hashable {
    case page(ListPage)
    case note(UUID)

    var page: ListPage? {
        if case .page(let page) = self { page } else { nil }
    }

    var isPage: Bool { page != nil }
}

/// The places (owner revision 13: places per platform), the one state both layouts are drawn from. An iPad of regular
/// width lists all six in its sidebar, each with a stack of its own: Today · Inbox · To-dos · Bowls · Search · Chat. A
/// phone (and an iPad window of compact width) has four tabs, one page each (owner revision of 2026-11-27: no
/// switches; owner, 2026-11-30: "Inbox soll keine eigene Tabbar View mehr sein, stattdessen zeige es als eigene
/// Kategorie ganz oben in bowls"): Today · Bowls · To-dos · Search, and "+" right of them, which is no tab. The sidebar
/// and its ⌘1–⌘6 keep the order of `allCases`, also with a keyboard on a phone: a key opens its place, never "the n-th
/// tab". On a phone two places are pages pushed onto a tab's stack (`tab`): Chat onto Search's (from the round button on
/// Search), the Inbox onto Bowls' (from its row on top of Bowls). So a window made narrow on Chat or the Inbox shows
/// Search or Bowls with that page on it, and made wide again the sidebar's Chat or Inbox.
enum Place: String, CaseIterable {
    case today, inbox, todos, bowls, search, chat

    /// The phone's tabs, from left to right ("+" right of them is no tab).
    static let tabs: [Place] = [.today, .bowls, .todos, .search]

    /// The phone's tab that shows the place: Chat is a page of Search's stack, the Inbox one of Bowls', every other
    /// place its own tab.
    var tab: Place {
        switch self {
        case .chat: .search
        case .inbox: .bowls
        default: self
        }
    }

    /// On a phone a page pushed onto another tab's stack (`tab`), not a tab of its own.
    var isPageOnPhone: Bool { tab != self }

    /// The page at the start of the place's stack.
    /// The place's color: its sidebar row's symbol, its page's head and its list (`listTint`).
    var tint: Color { Color(root.kind.tint) }

    var root: ListPage {
        switch self {
        case .today: .today
        case .inbox: .inbox
        case .todos: .todos
        case .bowls: .bowls
        case .search: .search
        case .chat: .chat
        }
    }

    /// The place whose own page `page` is, nil for a page pushed onto a place.
    init?(root page: ListPage) {
        guard let place = Place.allCases.first(where: { $0.root == page }) else { return nil }
        self = place
    }
}

/// Phone: where the chat page is (`ChatNavigation`): the conversation open and whether All Chats shows. The back pill
/// leaves the page from where it opened (`NotesView.chatEntry`).
struct ChatSpot: Equatable {
    var openID: UUID?
    var showsList = false

    init() {}

    @MainActor
    init(_ navigation: ChatNavigation) {
        // All Chats is one spot, whichever chat was open before it.
        showsList = navigation.showsList
        openID = showsList ? nil : navigation.openID
    }
}

/// What the list column shows.
enum ListPage: Hashable {
    /// Today: the day's appointments with their entries and the to-dos due (`TodayPage`). A place.
    case today
    /// The inbox: what is new or in no bowl. A place on an iPad; on a phone a page pushed onto Bowls' stack from its
    /// row on top of Bowls.
    case inbox
    /// Every open to-do (`OpenTodosList`). A place.
    case todos
    /// The done to-dos by the day they were done (`TodoLogbook`), pushed onto the To-dos stack from "Logbook" in its bar.
    case logbook
    /// Every bowl, the smart filters and the Archive row (`BowlsPlace`), on a phone with the Inbox's row on top. A place.
    case bowls
    /// Search & Ask: the search through everything, the places, smart filters and bowls to go to, and "Ask
    /// Porridge: …", which hands the question over to the chat. The last tab; its bar has Chat and the gear.
    case search
    /// One project with everything in it.
    case project(UUID)
    /// A saved search (`SmartFilter`): the entries that fit it, wherever they are.
    case smartFilter(UUID)
    /// The chat with the notes: a place on an iPad, on a phone a page pushed onto Search's stack (the round button
    /// on Search), also reached by Ask About This Bowl and the search's "Ask Porridge: …".
    case chat
    /// The archived bowls, pushed onto the Bowls stack from the Archive row.
    case archive
    /// Recently Deleted, pushed onto the Bowls stack from the trash pill of its bar.
    case trash
    /// The weekly review (`WeeklyReviewView`), pushed onto Today's stack from the pill of its bar.
    case weeklyReview
    case settings
    case voices
    case acknowledgements

    /// The stack a page is pushed onto when it is opened from elsewhere.
    var place: Place {
        switch self {
        case .today, .weeklyReview: .today
        case .inbox: .inbox
        case .todos, .logbook: .todos
        case .search, .settings, .voices, .acknowledgements: .search
        case .chat: .chat
        case .bowls, .project, .smartFilter, .archive, .trash: .bowls
        }
    }

    /// What kind of page it is: its title, symbol and color (`PageKind`).
    var kind: PageKind {
        switch self {
        case .today: .today
        case .inbox: .inbox
        case .todos: .todos
        case .logbook: .logbook
        case .bowls: .bowls
        case .search: .search
        case .project: .project
        case .smartFilter: .smartFilter
        case .chat: .chat
        case .archive: .archive
        case .trash: .trash
        case .weeklyReview: .weeklyReview
        case .settings: .settings
        case .voices: .voices
        case .acknowledgements: .acknowledgements
        }
    }

    var isProject: Bool {
        if case .project = self { true } else { false }
    }

    var isSettings: Bool {
        switch self {
        case .settings, .voices, .acknowledgements: true
        default: false
        }
    }
}

extension EnvironmentValues {
    /// What the phone's tab bar (`PlaceTabBar`) and its raised "+" take at the bottom of a page, above the home
    /// indicator; 0 where there is no such bar, while choosing several and with the keyboard up.
    @Entry var tabBarRoom: CGFloat = 0
    /// Goes to another page of the list column; for the subpages of Settings.
    @Entry var openListPage: (ListPage) -> Void = { _ in }
    /// Opens a note by its id; for the way from a to-do back to the note it was made from.
    @Entry var openNote: (UUID) -> Void = { _ in }
    /// ✦ AI › Ask About This Bowl: the chat about a bowl (`Projects.key`), the last one about it taken up again.
    @Entry var askAboutBowl: (String) -> Void = { _ in }
    /// iPad: the entry open in the entry column; its row stands out (`ListRowLink`).
    @Entry var highlightedEntry: UUID?
    /// iPad of regular width: the pages use the system's navigation bar and toolbar items, not the app's own bar
    /// (`ChromeBar`, iPhone and compact width).
    @Entry var usesSystemBars = false
    /// Every note of the list, for views that look up others (the to-dos made from a summary).
    @Entry var allNotes: [Note] = []
    /// The list shows only open to-dos (Today, To-dos): a to-do ticked done leaves it, so the tick offers Undo.
    @Entry var ticksLeaveList = false
}
