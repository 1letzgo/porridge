import Foundation

/// The pages of the list column, as both interfaces name them: the iPhone and iPad (`ListPage`, `Place`) and the Mac
/// (`SidebarPage`) each say which kind a page is, and read its head here, in one place: the title, the symbol in the
/// colored square before it (and of its tab or sidebar row) and that square's color. A new page adds a case here and
/// its line in each interface's mapping (`ListPage.kind`, `SidebarPage.kind`); what the page shows stays the
/// interface's own.
enum PageKind: Equatable, CaseIterable {
    case today, inbox, smart, bowls, project, smartFilter, search, chat, archive, trash
    case settings, voices, acknowledgements, calendarAccount, calendars

    /// The color of the square before a page's title; the interfaces map it to their brand colors.
    enum Tint: Equatable {
        case navy, sky, bowl, danger
    }

    /// What the head of a page shows.
    struct Head: Equatable {
        var title: String
        var symbol: String
        var tint: Tint
    }

    /// The symbol in the colored square before the title.
    var symbol: String {
        switch self {
        case .today: "calendar"
        case .inbox: "tray.fill"
        // The smart filters' symbol (a filter's row and page) in a circle, so the tab reads as a place of its own.
        case .smart: "line.3.horizontal.decrease.circle"
        case .bowls: Places.bowlsSymbol
        // A single bowl keeps the folder.
        case .project: "folder.fill"
        case .smartFilter: "line.3.horizontal.decrease"
        case .search: "magnifyingglass"
        case .chat: Places.chatSymbol
        case .archive: "archivebox.fill"
        case .trash: "trash.fill"
        case .settings: "gearshape.fill"
        case .voices: "person.2.fill"
        case .acknowledgements: "heart.text.square.fill"
        case .calendarAccount: "checklist"
        case .calendars: "calendar"
        }
    }

    /// The square's color: the place's (Today, Smart, Search and Chat navy, the Inbox sky, Bowls violet), a bowl
    /// violet, Recently Deleted red, the other pages navy or sky.
    var tint: Tint {
        switch self {
        case .today, .smart, .search, .chat, .smartFilter, .archive: .navy
        case .inbox, .settings, .voices, .acknowledgements, .calendarAccount, .calendars: .sky
        case .bowls, .project: .bowl
        case .trash: .danger
        }
    }

    /// The title of a page that has a fixed one; a page named after what it shows (the day, a bowl, a smart filter, a
    /// chat) falls back to it when that is missing.
    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .inbox: String(localized: "Inbox")
        case .smart: String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl")
        case .bowls: String(localized: "Bowls")
        case .project: String(localized: "Bowl")
        case .smartFilter: String(localized: "Recipe", comment: "One saved filter of Recipes; Recipe stays English, like Bowl")
        case .search: String(localized: "Search", comment: "Page title")
        case .chat: String(localized: "Chat")
        case .archive: String(localized: "Archive", comment: "Noun: the place of the archived bowls")
        case .trash: String(localized: "Recently Deleted")
        case .settings: String(localized: "Settings")
        case .voices: String(localized: "Known Voices")
        case .acknowledgements: String(localized: "Acknowledgements")
        case .calendarAccount: String(localized: "Reminders", comment: "Apple's Reminders app")
        // Apple's calendars, by the name of its app as "Reminders" is; a CalDAV account's page takes its name.
        case .calendars: String(localized: "Calendar")
        }
    }

    /// The head of the page. `name`: what it shows is called (the day, the bowl, the smart filter, the chat's
    /// state); nil for the fixed title. `missingBowlTint`: the color of a bowl's page whose bowl is gone (the iPhone
    /// shows it sky, the Mac violet; decision open).
    func head(name: String? = nil, missingBowlTint: Tint = .bowl) -> Head {
        let tint = self == .project && name == nil ? missingBowlTint : tint
        return Head(title: name ?? title, symbol: symbol, tint: tint)
    }
}
