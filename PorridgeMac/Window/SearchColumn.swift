import AppKit

/// The Search place's field on top of the list column, and its results (owner, 2026-12-04: "Auch auf dem mac wollen
/// wir chat und search in der sidebar als gemeinsame view haben. entferne die suche aus der topbar"; before, the
/// toolbar's field "Search or Ask" with its results hanging below it, and a sidebar row Chat of its own). Search and
/// Chat are one place, the sidebar's row Search, as on the iPhone and the iPad (owner, 2026-12-01, design A):
///
/// - Results (`SidebarPage.search`): the field "Search or Ask", the answer card and the results of Search or Ask under
///   it (`CommandBarController.embedded`): with an empty field "Recent" (searches and chats, All Chats), the usual
///   commands and the latest entries; while typing the commands, bowls and recipes and entries that fit, and "Show
///   All Results" (⇧↩: the list of every entry found, with the kinds, the tags and Save as Recipe, `searchShowsAll`).
///   Typing only searches; ⌘↩ asks, the answer comes on the card. An entry opens in the detail beside the results.
/// - Conversation (`SidebarPage.chat`): All Chats in the list column under the field, the open chat in the detail.
///   With a chat open the field asks in it ("Ask a follow-up", ↩ or ⌘↩; the search text waits and comes back);
///   without one, typing goes back to the results. Escape on the empty field goes back to the results too.
@MainActor
final class SearchColumn: NSObject, NSSearchFieldDelegate {
    private let state: WindowState
    /// The row of the field, on top of the list column while the Search place is in front.
    let fieldBar = NSView()
    let field = NSSearchField()
    /// Where the answer card and the results stand.
    let resultsHost = NSView()
    /// The results of Search or Ask in `resultsHost`, made once the window is there (`attach`).
    private(set) var bar: CommandBarController?
    /// All results (⇧↩) are the notes list's search page: Return and ↓ in the field move into it.
    weak var notes: NoteListViewController?
    /// The question for the open chat while the conversation is in front; the search text waits meanwhile.
    private var question = ""
    private var observers: [Observing] = []
    private var libraryToken: UUID?

    init(state: WindowState) {
        self.state = state
        super.init()
        build()
    }

    private func build() {
        field.placeholderString = String(localized: "Search or Ask")
        field.setAccessibilityLabel(String(localized: "Search or Ask"))
        field.setAccessibilityIdentifier("SearchField")
        field.toolTip = String(localized: "Search or Ask (⌘K)")
        field.sendsSearchStringImmediately = true
        field.delegate = self
        field.target = self
        field.action = #selector(searchChanged(_:))
        field.controlSize = .large
        field.translatesAutoresizingMaskIntoConstraints = false
        fieldBar.translatesAutoresizingMaskIntoConstraints = false
        fieldBar.addSubview(field)
        resultsHost.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: fieldBar.topAnchor, constant: Space.s),
            field.leadingAnchor.constraint(equalTo: fieldBar.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: fieldBar.trailingAnchor, constant: -12),
            field.bottomAnchor.constraint(equalTo: fieldBar.bottomAnchor, constant: -Space.xs),
        ])
    }

    /// The window is there: the results are made, and the field follows the window's state.
    func attach(to controller: MainWindowController) {
        guard bar == nil else { return }
        bar = CommandBarController.embedded(in: resultsHost, field: field, controller: controller)
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.page, self.state.searchText, self.state.searchShowsAll, self.state.answerFollowsUp, self.state.chatID)
            self.sync()
        })
        // New entries and chats show in the results while they are in front.
        libraryToken = Library.shared.observe { [weak self] in
            guard let bar = self?.bar, bar.isActive else { return }
            bar.refresh()
        }
    }

    /// The conversation with a chat open: the field asks in it.
    private var asksInChat: Bool { state.page == .chat && state.chatID != nil }

    /// The field's text and words, and the results, as the state has them.
    private func sync() {
        let text = asksInChat ? question : state.searchText
        if field.stringValue != text { field.stringValue = text }
        let followsUp = asksInChat || (state.page == .search && state.answerFollowsUp)
        field.placeholderString = followsUp ? String(localized: "Ask a follow-up") : String(localized: "Search or Ask")
        bar?.update(query: state.searchText)
        bar?.isActive = state.page == .search && !state.searchShowsAll
    }

    /// Puts the keyboard into the field (⌘K, ⌘F, the Search place's row, Follow-up).
    func focus() {
        guard let window = field.window else { return }
        window.makeFirstResponder(field)
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        let text = sender.stringValue
        if asksInChat {
            question = text
            return
        }
        guard text != state.searchText else { return }
        // All Chats without a chat open: typing searches again.
        if state.page == .chat { state.page = .search }
        state.searchText = text
        if state.searchShowsAll, !state.hasSearch { state.searchShowsAll = false }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let isReturn = [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))].contains(selector)
        let isEscape = selector == #selector(NSResponder.cancelOperation(_:))
        let controller = field.window?.windowController as? MainWindowController
        if state.page == .chat {
            if asksInChat, isReturn {
                // ↩ or ⌘↩: the question goes to the open chat.
                let text = question
                question = ""
                field.stringValue = ""
                controller?.askInOpenChat(text)
                return true
            }
            if isEscape {
                if asksInChat, !question.isEmpty {
                    question = ""
                    field.stringValue = ""
                } else {
                    state.page = .search
                }
                return true
            }
            return false
        }
        if isEscape {
            // Escape empties the field; on the empty field it lets go of the keyboard.
            if field.stringValue.isEmpty {
                field.window?.makeFirstResponder(nil)
            } else {
                state.searchText = ""
                state.searchShowsAll = false
            }
            return true
        }
        if state.searchShowsAll {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if isReturn, flags.contains(.command) {
                // ⌘↩ asks; the answer stands on the card above the results with the commands.
                state.searchShowsAll = false
                bar?.ask()
                return true
            }
            if isReturn || selector == #selector(NSResponder.moveDown(_:)) {
                if isReturn, let line = SearchAsk.question(state.searchText) { SearchAsk.RecentSearches.add(line) }
                notes?.focusList()
                return true
            }
            return false
        }
        return bar?.handle(selector) ?? false
    }

    /// The results to read or press (the debug driver).
    var dump: [String] { bar?.dump ?? [] }
}
