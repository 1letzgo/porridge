import SwiftData
import SwiftUI

/// A page on the stack.
enum ListRoute: Hashable {
    case page(ListPage)
    case note(UUID)
    /// An appointment opened from Today or its bowl (`AppointmentPage`), a page like an entry's (owner, 2026-12-01:
    /// "Today appointments auch als View öffnen nicht als popup genauso wie zb todos"); an entry opened from it goes
    /// on top of it.
    case appointment(CalendarAppointment)

    var page: ListPage? {
        if case .page(let page) = self { page } else { nil }
    }

    var isPage: Bool { page != nil }

    var isNote: Bool {
        if case .note = self { true } else { false }
    }

    var isAppointment: Bool {
        if case .appointment = self { true } else { false }
    }
}

/// The places (owner revision 13: places per platform), the one state both layouts are drawn from. An iPad of regular
/// width lists all five in its sidebar, each with a stack of its own: Today · Inbox · Smart · Bowls · Search. A phone
/// (and an iPad window of compact width) has four tabs, one page each (owner revision of 2026-11-27: no switches;
/// owner, 2026-11-30: "Inbox soll keine eigene Tabbar View mehr sein, stattdessen zeige es als eigene Kategorie ganz
/// oben in bowls"): Today · Bowls · Smart · Search, and "+" right of them, which is no tab. Smart took the place of
/// To-dos (owner, 2026-12-02: "Statt To-dos eigenen Tab zu geben, entferne diese. Stattdessen sollen die Smart Filters
/// aus Buckets in eine eigene View 'Smart' wandern und den Platz einnehmen."): the open to-dos are in Today, in their
/// bowls and in smart filters of one's own; there is no list of every to-do any more. The sidebar and its ⌘1–⌘5
/// keep the order of `allCases`, also with a keyboard on a phone: a key opens its place, never "the n-th tab". On a
/// phone the Inbox is a page pushed onto Bowls' stack (`tab`), from its row on top of Bowls; a window made narrow on
/// the Inbox shows Bowls with that page on it, and made wide again the sidebar's Inbox. Chat is no place (owner,
/// 2026-12-01: Chat and Search one page): it is Search in its conversation state (⌘6 opens it).
enum Place: String, CaseIterable {
    case today, inbox, smart, bowls, search

    /// The phone's tabs, from left to right ("+" right of them is no tab).
    static let tabs: [Place] = [.today, .bowls, .smart, .search]

    /// The phone's tab that shows the place: the Inbox is a page of Bowls' stack, every other place its own tab.
    var tab: Place {
        switch self {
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
        case .smart: .smart
        case .bowls: .bowls
        case .search: .search
        }
    }

    /// The place whose own page `page` is, nil for a page pushed onto a place.
    init?(root page: ListPage) {
        guard let place = Place.allCases.first(where: { $0.root == page }) else { return nil }
        self = place
    }
}

/// What the list column shows.
enum ListPage: Hashable {
    /// Today: the day's appointments with their entries and the to-dos due (`TodayPage`). A place.
    case today
    /// The inbox: what is new or in no bowl. A place on an iPad; on a phone a page pushed onto Bowls' stack from its
    /// row on top of Bowls.
    case inbox
    /// The smart filters (`SmartPlace`): each opens its entries. A place, where To-dos was (owner, 2026-12-02).
    case smart
    /// Every bowl and the Archive row (`BowlsPlace`), on a phone with the Inbox's row on top. A place.
    case bowls
    /// Search & Ask, one page with the chat (owner, 2026-12-01): the search through everything, the places, smart
    /// filters and bowls to go to, the answer card above them ("✦ Ask"), the conversation and All Chats. The last tab.
    case search
    /// One project with everything in it.
    case project(UUID)
    /// A saved search (`SmartFilter`): the entries that fit it, wherever they are. Pushed onto Smart's stack.
    case smartFilter(UUID)
    /// The archived bowls, pushed onto the Bowls stack from the Archive row.
    case archive
    /// Recently Deleted, pushed onto the Bowls stack from the trash pill of its bar.
    case trash
    /// Settings, pushed onto Today's stack from the gear of its bar.
    case settings
    case voices
    case acknowledgements
    /// Settings › Calendars & To-dos › To-do Lists › Reminders (`TodoAccountView`).
    case calendarAccount
    /// A CalDAV account's page (`TodoAccountView(account:)`), by the account's id.
    case taskAccount(String)
    /// Settings › Calendars & To-dos › Calendars › an account's calendars (`CalendarListView(account:)`): Apple's
    /// (`SyncAccount.appleID`) or a CalDAV account's, by its id.
    case calendars(String)

    /// The stack a page is pushed onto when it is opened from elsewhere.
    var place: Place {
        switch self {
        case .today, .settings, .voices, .acknowledgements, .calendarAccount, .taskAccount, .calendars: .today
        case .inbox: .inbox
        case .smart, .smartFilter: .smart
        case .search: .search
        case .bowls, .project, .archive, .trash: .bowls
        }
    }

    /// What kind of page it is: its title, symbol and color (`PageKind`).
    var kind: PageKind {
        switch self {
        case .today: .today
        case .inbox: .inbox
        case .smart: .smart
        case .bowls: .bowls
        case .search: .search
        case .project: .project
        case .smartFilter: .smartFilter
        case .archive: .archive
        case .trash: .trash
        case .settings: .settings
        case .voices: .voices
        case .acknowledgements: .acknowledgements
        case .calendarAccount, .taskAccount: .calendarAccount
        case .calendars: .calendars
        }
    }

    var isProject: Bool {
        if case .project = self { true } else { false }
    }

    var isSettings: Bool {
        switch self {
        case .settings, .voices, .acknowledgements, .calendarAccount, .taskAccount, .calendars: true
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
    /// Opens an appointment as a page (`AppointmentPage`): on the stack on a phone, in the entry column on an iPad.
    @Entry var openAppointment: (CalendarAppointment) -> Void = { _ in }
    /// ✦ AI › Ask About This Bowl: the chat about a bowl (`Projects.key`), the last one about it taken up again.
    @Entry var askAboutBowl: (String) -> Void = { _ in }
    /// iPad: the entry open in the entry column; its row stands out (`ListRowLink`).
    @Entry var highlightedEntry: UUID?
    /// iPad: the appointment open in the entry column (`CalendarAppointment.key`, this occurrence); its row stands out
    /// as an entry's does (`AppointmentRow`).
    @Entry var highlightedAppointment: String?
    /// iPad of regular width: the pages use the system's navigation bar and toolbar items, not the app's own bar
    /// (`ChromeBar`, iPhone and compact width).
    @Entry var usesSystemBars = false
    /// Every note of the list, for views that look up others (the to-dos made from a summary).
    @Entry var allNotes: [Note] = []
    /// The list shows only open to-dos (Today): a to-do ticked done leaves it, so the tick offers Undo.
    @Entry var ticksLeaveList = false
}
