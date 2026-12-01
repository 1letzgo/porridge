import Foundation

/// The pages of the list column, as both interfaces name them: the iPhone and iPad (`ListPage`, `Place`) and the Mac
/// (`SidebarPage`) each say which kind a page is, and read its head here, in one place: the title, the symbol in the
/// colored square before it (and of its tab or sidebar row) and that square's color. A new page adds a case here and
/// its line in each interface's mapping (`ListPage.kind`, `SidebarPage.kind`); what the page shows stays the
/// interface's own.
enum PageKind: Equatable, CaseIterable {
    case today, inbox, todos, logbook, bowls, project, smartFilter, search, chat, archive, trash, weeklyReview
    case settings, voices, acknowledgements, calendarAccount

    /// The color of the square before a page's title; the interfaces map it to their brand colors.
    enum Tint: Equatable {
        case navy, sky, task, bowl, danger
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
        // The to-do's own symbol (`Note.kindSymbol`).
        case .todos: "checklist"
        case .logbook: "book.closed.fill"
        case .bowls: Places.bowlsSymbol
        // A single bowl keeps the folder.
        case .project: "folder.fill"
        case .smartFilter: "line.3.horizontal.decrease"
        case .search: "magnifyingglass"
        case .chat: Places.chatSymbol
        case .archive: "archivebox.fill"
        case .trash: "trash.fill"
        case .weeklyReview: "calendar.badge.checkmark"
        case .settings: "gearshape.fill"
        case .voices: "person.2.fill"
        case .acknowledgements: "heart.text.square.fill"
        case .calendarAccount: "calendar"
        }
    }

    /// The square's color: the place's (Today, Search and Chat navy, the Inbox sky, To-dos green, Bowls violet), a
    /// bowl violet, Recently Deleted red, the other pages navy or sky.
    var tint: Tint {
        switch self {
        case .today, .search, .chat, .smartFilter, .archive, .weeklyReview: .navy
        case .inbox, .settings, .voices, .acknowledgements, .calendarAccount: .sky
        case .todos, .logbook: .task
        case .bowls, .project: .bowl
        case .trash: .danger
        }
    }

    /// The title of a page that has a fixed one; a page named after what it shows (the day, a bowl, a smart filter, a
    /// chat) falls back to it when that is missing.
    var title: String {
        switch self {
        case .today: "Today"
        case .inbox: "Inbox"
        case .todos: "To-dos"
        case .logbook: "Logbook"
        case .bowls: "Bowls"
        case .project: "Bowl"
        case .smartFilter: "Smart Filter"
        case .search: "Search"
        case .chat: "Chat"
        case .archive: "Archive"
        case .trash: "Recently Deleted"
        case .weeklyReview: "Weekly Review"
        case .settings: "Settings"
        case .voices: "Known Voices"
        case .acknowledgements: "Acknowledgements"
        case .calendarAccount: "Reminders & Calendar"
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
