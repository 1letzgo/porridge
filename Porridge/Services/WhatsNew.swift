import Foundation

/// The one-time "What's New" card at the top of Today (iPhone and Mac) after the update to the three places: what
/// moved and where it went. Shown once to someone who used the app before; a new install learns the same in the
/// onboarding and never sees the card. Kept on this device only (UserDefaults), never synced.
enum WhatsNew {
    /// Set once the card was dismissed (or the onboarding was finished with the three places in it).
    static let seenKey = "whatsNewSeen"

    struct Item: Hashable, Sendable {
        var symbol: String
        var title: String
        var text: String
    }

    static let title = String(localized: "What’s New in Porridge")

    /// What changed, in the order of the card. `mac`: the Mac's words (sidebar, ⌘K, keys).
    static func items(mac: Bool) -> [Item] {
        [
            Item(
                symbol: "square.grid.2x2", title: String(localized: "Four Places", comment: "What’s New: the four places that lead the app (iPhone: the tabs Today, Bowls, Recipes, Search; Mac: the sidebar)"),
                text: mac
                    ? String(localized: "Today, Inbox, Recipes and Bowls lead the sidebar (⌘1–4); Chat has its own row (⌘5).")
                    : String(localized: "Today, Bowls, Recipes and Search are the tabs, with the big “+” beside them to add anything. The Inbox is the first row of Bowls; the gear for Settings is in Today’s bar.")
            ),
            Item(
                symbol: "info.circle", title: String(localized: "Details"),
                text: mac
                    ? String(localized: "Bowl, due date, tags, appointment and speakers are in the inspector (⌥⌘I).")
                    : String(localized: "Bowl, due date, tags, appointment and speakers are in Details: tap the line under an entry’s title.")
            ),
            Item(
                symbol: "magnifyingglass", title: String(localized: "Search or Ask"),
                text: mac
                    ? String(localized: "One field (⌘K) searches, goes to a bowl or runs a command; ⌘↩ asks Porridge, the answer stands above the results.")
                    : String(localized: "One field searches and goes to a bowl or place; Ask puts it to Porridge, the answer stands above the results.")
            ),
            Item(
                symbol: "bolt.fill", title: String(localized: "Triage"),
                text: mac
                    ? String(localized: "Go through the Inbox one entry at a time: F files, J skips, ⌫ deletes.")
                    : String(localized: "The bolt in the Inbox goes through new entries one at a time: File, Skip, Delete.")
            ),
            Item(
                symbol: "hand.draw", title: mac ? String(localized: "Filing") : String(localized: "Inbox Swipes"),
                text: mac
                    ? String(localized: "“✦ Bowl” after an Inbox entry files it into the suggested bowl in one click.")
                    : String(localized: "Swipe right to file into the suggested bowl, left to delete.")
            ),
            Item(
                symbol: "checkmark.circle", title: String(localized: "Choosing Several"),
                text: mac
                    ? String(localized: "Select several entries and the inspector changes what they have in common.")
                    : String(localized: "Select turns the tab bar into Move · Done · More.")
            ),
            Item(
                symbol: "calendar", title: String(localized: "Today Shows What Is Open"),
                text: mac
                    ? String(localized: "A ticked to-do leaves Today (with Undo) and stays in its bowl. A bowl’s To-dos lists its to-dos by day; a recipe can gather them from every bowl.")
                    : String(localized: "A ticked to-do leaves Today (with Undo) and stays in its bowl. A bowl’s To-dos lists its to-dos by day; a recipe can gather them from every bowl.")
            ),
            Item(
                symbol: "arrow.triangle.2.circlepath", title: String(localized: "To-dos with Reminders"),
                text: mac
                    ? String(localized: "Settings › Calendars & To-dos: choose a list of Reminders or of a CalDAV server (Nextcloud, Fastmail…) for a bowl or the Inbox, and its to-dos stay in step both ways. A CalDAV account’s calendars show in Today too, and any calendar can be hidden there.")
                    : String(localized: "Settings › Calendars & To-dos: choose a list of Reminders or of a CalDAV server (Nextcloud, Fastmail…) for a bowl or the Inbox, and its to-dos stay in step both ways. A CalDAV account’s calendars show in Today too, and any calendar can be hidden there.")
            ),
            // Owner, 2026-12-02: recordings are no longer synced and are deleted after the transcript (`AudioRetention`).
            Item(
                symbol: "waveform", title: String(localized: "Recordings Stay Here"),
                text: String(localized: "Recordings are no longer synced with iCloud and are deleted once they are transcribed; transcript, speakers and summary stay on all your devices. Older recordings in iCloud go only when you say so. Settings › Recording › Keep Audio keeps them on this device.")
            ),
        ]
    }

    /// The last page of the onboarding: the places and what each is for. iPhone: the tab bar from left to right
    /// (Today, Bowls with the Inbox on top, Smart, Search with "✦ Ask" in its field, then "+"; owner, 2026-11-30: no Inbox
    /// tab; owner, 2026-12-02: Smart where To-dos was); Mac: the sidebar (Smart and Chat have their own rows) and the field.
    static func places(mac: Bool) -> [Item] {
        let today = Item(symbol: "calendar", title: String(localized: "Today"), text: String(localized: "Appointments and the to-dos that are due."))
        let inbox = Item(symbol: "tray.fill", title: String(localized: "Inbox"), text: String(localized: "Everything new lands here first and stays until it is filed into a bowl."))
        let smart = Item(symbol: PageKind.smart.symbol, title: String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl"), text: String(localized: "Recipes gather entries from every bowl, such as open to-dos or a year’s invoices."))
        if mac {
            let bowls = Item(symbol: Places.bowlsSymbol, title: String(localized: "Bowls"),
                             text: String(localized: "One bowl per topic; Archive and Recently Deleted have their own rows."))
            return [
                today, inbox, smart, bowls,
                Item(symbol: "bubble.left.and.bubble.right.fill", title: String(localized: "Chat"), text: String(localized: "Ask about your notes; answers name their sources.")),
                Item(symbol: "magnifyingglass", title: String(localized: "Search or Ask (⌘K)"), text: String(localized: "Find any entry, go to a bowl, or ask Porridge.")),
            ]
        }
        // The Inbox is the first row of Bowls (owner, 2026-11-30).
        let bowls = Item(symbol: Places.bowlsSymbol, title: String(localized: "Bowls"),
                         text: String(localized: "The Inbox on top: everything new lands there until it is filed. Then one bowl per topic and the Archive."))
        return [
            today, bowls, smart,
            Item(symbol: "magnifyingglass", title: String(localized: "Search and Chat"),
                 text: String(localized: "Find any entry or go to a bowl; “✦ Ask” in its field asks about your notes, with sources.")),
            Item(symbol: "plus.circle.fill", title: String(localized: "Add"), text: String(localized: "The big “+” right of the tabs adds a note, to-do, meeting, link or file where you are.")),
        ]
    }

    /// Whether the card shows: the onboarding was done (an earlier version ran here) and the card not dismissed.
    static func shows(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: AppSettings.onboardingDoneKey) && !defaults.bool(forKey: seenKey)
    }

    static func dismiss(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }
}
