import AppKit
import SwiftData

/// One line of Search or Ask: a command, a bowl or smart filter to go to, an entry, a recent chat or search, or "Show
/// All Results". Asking is no line (owner, 2026-12-01): ⌘↩ asks, the answer is a card above the lines
/// (`AnswerCardView`).
struct CommandItem {
    enum Kind: Int {
        case command, bowl, smartFilter, entry, chat, recentSearch, showAll

        /// The word (or the keys) on the right of the row.
        var label: String {
            switch self {
            case .command: String(localized: "Command")
            case .bowl: String(localized: "Bowl")
            case .smartFilter: String(localized: "Recipe", comment: "One saved filter of Recipes; Recipe stays English, like Bowl")
            case .entry: String(localized: "Entry")
            case .chat: String(localized: "Chat")
            case .recentSearch: String(localized: "Search")
            case .showAll: "⇧↩"
            }
        }
    }

    var kind: Kind
    var title: String
    var subtitle: String?
    var symbol: String
    var tint: NSColor
    /// More words the item is found by ("new create" for New Note).
    var keywords: String = ""
    /// Shown with an empty field.
    var isSuggested = false
    /// A command that only goes somewhere (Go to Today, Settings): Return may run it like a bowl.
    var onlyGoes = false
    /// The place a "Go to …" command leads to, by its own name: "Inbox" fits "Go to Inbox" exactly (`selectBest`).
    var placeName: String?
    var run: @MainActor () -> Void
}

/// A part of the results under its heading.
struct CommandSection {
    var title: String?
    var items: [CommandItem]
}

/// What Search or Ask offers for a window, in the order of `SearchAsk` (owner, 2026-12-01: no "Ask Porridge" row; ⌘↩
/// asks and the answer stands as a card above these): the commands that fit (every place (To-dos one of them), Triage, Import,
/// Export, the open bowl's actions, moving the selection), the bowls and smart filters (`SearchAsk.goTo`), the entries
/// by date (`SearchAsk.entries`; with the card's "N Sources" exactly the answer's sources), and "Show All Results" (⇧↩,
/// the search page). The empty field shows "Recent" (the searches of this Mac and the chats in one list, the latest
/// first, `SearchAsk.recent`), the usual commands and the latest entries.
@MainActor
enum CommandBarItems {
    static let commandLimit = 6
    static let goToLimit = 5
    static let entryLimit = 8

    static func sections(for query: String, controller: MainWindowController) -> [CommandSection] {
        let library = Library.shared
        let commands = commands(for: controller)
        // "N Sources" on the answer card: exactly its entries, nothing else.
        if controller.state.answerSourcesOnly, let answer = controller.answerThread(controller.state.answerID) {
            let descriptor = FetchDescriptor<ChatEntry>(sortBy: [SortDescriptor(\.createdAt)])
            let id = answer.id
            let last = ((try? library.context.fetch(descriptor)) ?? []).last { $0.threadID == id && $0.role == .assistant }
            let sources = SearchAsk.sourceEntries(library.notes, sources: last?.sources ?? [])
            return [CommandSection(title: String(localized: "Sources"), items: sources.map { entryItem($0, query: nil, controller: controller) })]
        }
        guard let question = SearchAsk.question(query) else {
            var sections: [CommandSection] = []
            let threads = library.threads
            let recent = SearchAsk.recent(searches: SearchAsk.RecentSearches.dated(), chats: threads.map { ($0.id, $0.updatedAt) })
            let items = recent.compactMap { item -> CommandItem? in
                switch item {
                case .chat(let id): return threads.first { $0.id == id }.map { chatItem($0, controller: controller) }
                case .search(let line):
                    return CommandItem(kind: .recentSearch, title: line, symbol: "clock.arrow.circlepath", tint: .secondaryLabelColor) { [weak controller] in
                        controller?.fillSearch(line)
                    }
                }
            }
            var recentItems = items
            // All Chats (the chats in the list column, the Search place's conversation state), as iOS's "Recent" › All Chats.
            if !threads.isEmpty {
                recentItems.append(CommandItem(kind: .chat, title: String(localized: "All Chats"), symbol: "bubble.left.and.bubble.right", tint: .brandNavy) { [weak controller] in
                    guard let controller else { return }
                    controller.state.chatID = nil
                    controller.state.page = .chat
                })
            }
            if !recentItems.isEmpty { sections.append(CommandSection(title: String(localized: "Recent"), items: recentItems)) }
            sections.append(CommandSection(title: String(localized: "Commands"), items: commands.filter(\.isSuggested)))
            let latest = library.notes.filter { !$0.isDeleted }.prefix(5).map { entryItem($0, query: nil, controller: controller) }
            if !latest.isEmpty { sections.append(CommandSection(title: String(localized: "Latest Entries"), items: Array(latest))) }
            return sections
        }
        var sections: [CommandSection] = []
        // Only what fits by name or at the start of its words: letters scattered through a command are no match.
        var scored: [(order: Int, item: CommandItem, score: Int)] = []
        for (index, item) in commands.enumerated() {
            if let score = SearchAsk.score(question, title: item.title, keywords: item.keywords) { scored.append((index, item, score)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        let matching = scored.prefix(commandLimit).map(\.item)
        if !matching.isEmpty { sections.append(CommandSection(title: String(localized: "Commands"), items: Array(matching))) }
        let targets = SearchAsk.goTo(
            question, in: SearchAsk.targets(bowls: library.projects, filters: SmartFilterStore.shared.filters, notes: library.notes, places: false),
            limit: goToLimit
        )
        if !targets.isEmpty {
            sections.append(CommandSection(title: String(localized: "Bowls & Recipes"), items: targets.map { goToItem($0, query: question, controller: controller) }))
        }
        let entries = SearchAsk.entries(library.notes, query: question, indexMatches: NoteIndex.shared.noteIDs(matching: question))
        if !entries.isEmpty {
            sections.append(CommandSection(title: String(localized: "Entries"), items: entries.prefix(entryLimit).map { entryItem($0, query: question, controller: controller) }))
        }
        sections.append(CommandSection(title: nil, items: [showAllItem(question, controller: controller)]))
        return sections
    }

    /// The flat rows: the commands, bowls and entries, without headings (the debug driver).
    static func items(for query: String, controller: MainWindowController) -> [CommandItem] {
        sections(for: query, controller: controller).flatMap(\.items)
    }

    private static func showAllItem(_ query: String, controller: MainWindowController) -> CommandItem {
        CommandItem(kind: .showAll, title: String(localized: "Show All Results for “\(query)”"), symbol: "magnifyingglass", tint: .brandNavy) { [weak controller] in
            controller?.showAllResults(query)
        }
    }

    private static func goToItem(_ target: SearchAsk.Target, query: String, controller: MainWindowController) -> CommandItem {
        let kind: CommandItem.Kind = target.kind == .smartFilter ? .smartFilter : .bowl
        return CommandItem(
            kind: kind, title: target.title, subtitle: target.subtitle, symbol: target.symbol,
            tint: kind == .bowl ? .brandProject : .brandNavy
        ) { [weak controller] in
            guard let controller else { return }
            SearchAsk.RecentSearches.add(query)
            switch target.destination {
            case .bowl(let id): controller.state.page = .project(id)
            case .smartFilter(let id): controller.state.page = .smartFilter(id)
            default: break
            }
        }
    }

    private static func chatItem(_ thread: ChatThread, controller: MainWindowController) -> CommandItem {
        let id = thread.id
        let subtitle = SearchAsk.chatName(thread.projectID, bowls: Library.shared.projects) + " · "
            + thread.updatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return CommandItem(
            kind: .chat, title: thread.title.isEmpty ? String(localized: "New Chat") : thread.title, subtitle: subtitle,
            symbol: "bubble.left.and.bubble.right.fill", tint: .brandNavy
        ) { [weak controller] in
            guard let controller else { return }
            controller.state.page = .chat
            controller.state.chatID = id
        }
    }

    private static func commands(for controller: MainWindowController) -> [CommandItem] {
        func go(_ title: String, _ place: String, _ symbol: String, _ tint: NSColor, _ keywords: String, suggested: Bool = false, _ page: SidebarPage) -> CommandItem {
            CommandItem(kind: .command, title: title, symbol: symbol, tint: tint, keywords: keywords, isSuggested: suggested, onlyGoes: true, placeName: place) { [weak controller] in
                if page == .today { controller?.state.returnToToday() } else { controller?.state.page = page }
            }
        }
        var items: [CommandItem] = [
            CommandItem(kind: .command, title: String(localized: "New Note"), symbol: "square.and.pencil", tint: .brandSky, keywords: SearchAsk.keywords(.init("create, add, write", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), isSuggested: true) { [weak controller] in
                controller?.newNote(nil)
            },
            CommandItem(kind: .command, title: String(localized: "New To-do"), symbol: "checklist", tint: .brandTask, keywords: SearchAsk.keywords(.init("create, add, task", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.newTodo(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Record Meeting"), symbol: "mic.fill", tint: .brandNavy, keywords: SearchAsk.keywords(.init("start, recording, calendar, appointment", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), isSuggested: true) { [weak controller] in
                controller?.recordMeeting(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Record Meeting Now"), subtitle: String(localized: "Without choosing an appointment"), symbol: "record.circle", tint: .brandNavy, keywords: SearchAsk.keywords(.init("start, recording", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) {
                GlobalShortcuts.recordMeetingNow()
            },
            CommandItem(
                kind: .command, title: DictationController.shared.isRecording ? String(localized: "Stop Dictation") : String(localized: "Start Dictation"),
                symbol: "mic", tint: .brandSky, keywords: SearchAsk.keywords(.init("dictate, speak, voice", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))
            ) {
                DictationController.shared.toggleFromMenu()
            },
            CommandItem(kind: .command, title: String(localized: "Add Link"), symbol: "link", tint: .brandLink, keywords: SearchAsk.keywords(.init("url, web, page", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.addLink(nil)
            },
            CommandItem(kind: .command, title: String(localized: "New Bowl"), symbol: "folder.badge.plus", tint: .brandProject, keywords: SearchAsk.keywords(.init("create, bowl", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.newBucket(nil)
            },
            CommandItem(kind: .command, title: String(localized: "New Chat"), symbol: "bubble.left.and.bubble.right", tint: .brandNavy, keywords: SearchAsk.keywords(.init("ask, question, chat", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.newChat(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Import Photo"), symbol: "photo.on.rectangle", tint: .brandNavy, keywords: SearchAsk.keywords(.init("import, add, photo, photos, picture, image, library", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.importPhoto(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Import File"), symbol: "doc", tint: .brandNavy, keywords: SearchAsk.keywords(.init("import, add, file, document, pdf, scan, finder", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.importFile(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Import Audio"), symbol: "waveform", tint: .brandNavy, keywords: SearchAsk.keywords(.init("import, recording, transcribe", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.importAudio(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Export Everything"), symbol: "square.and.arrow.up", tint: .brandNavy, keywords: SearchAsk.keywords(.init("backup, markdown", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.exportEverything(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Triage Inbox"), symbol: "keyboard", tint: .brandSky, keywords: SearchAsk.keywords(.init("inbox, file, sort", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), onlyGoes: true) { [weak controller] in
                controller?.triageInbox(nil)
            },
            CommandItem(kind: .command, title: String(localized: "Settings"), symbol: "gearshape", tint: .systemGray, keywords: SearchAsk.keywords(.init("open, preferences, options, models", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), isSuggested: true, onlyGoes: true) {
                NSApp.activateUnlessTesting()
                SettingsWindowController.shared.show(tab: nil)
            },
            go(String(localized: "Go to Today"), String(localized: "Today"), "calendar", .brandNavy, SearchAsk.keywords(.init("show, day, appointments", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .today),
            go(String(localized: "Go to Inbox"), String(localized: "Inbox"), "tray.fill", .brandSky, SearchAsk.keywords(.init("show, new", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .inbox),
            go(String(localized: "Go to Recipes"), String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl"), PageKind.smart.symbol, .brandNavy, SearchAsk.keywords(.init("show, recipes, recipe, smart, filters, saved, searches", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .smart),
            go(String(localized: "Go to Bowls"), String(localized: "Bowls"), Places.bowlsSymbol, .brandProject, SearchAsk.keywords(.init("show, all, bowls", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .bowls),
            go(String(localized: "Go to Chat"), String(localized: "Chat"), "bubble.left.and.bubble.right.fill", .brandNavy, SearchAsk.keywords(.init("show, chats, all, ask", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .chat),
            go(String(localized: "Go to Archive"), String(localized: "Archive", comment: "Noun: the place of the archived bowls"), "archivebox.fill", .brandNavy, SearchAsk.keywords(.init("show, archived", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .archive),
            go(String(localized: "Go to Recently Deleted"), String(localized: "Recently Deleted"), "trash.fill", .systemRed, SearchAsk.keywords(.init("show, trash, bin", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too")), .trash),
        ]
        // A note or to-do from each note template.
        for template in NoteTemplateStore.shared.templates {
            items.append(CommandItem(
                kind: .command, title: String(localized: "New from Template: \(template.name)"), subtitle: template.kind.title,
                symbol: "doc.on.doc", tint: template.isTodo ? .brandTask : .brandSky, keywords: SearchAsk.keywords(.init("create, add, template", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))
            ) { [weak controller] in
                controller?.newFromTemplate(template)
            })
        }
        // The open bowl's actions: the rows of its ⋯ menu.
        if let id = controller.state.page.projectID, let project = Library.shared.project(id) {
            let menu = NSMenu()
            BucketActions.addItems(for: project, to: menu, state: controller.state, window: controller.window, opens: false)
            items.append(CommandItem(kind: .command, title: String(localized: "New Note in \(project.name)"), symbol: "square.and.pencil", tint: .brandSky, keywords: SearchAsk.keywords(.init("create, add, bowl", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) { [weak controller] in
                controller?.newNote(nil)
            })
            for case let item as ActionMenuItem in menu.items where item.isEnabled {
                items.append(CommandItem(kind: .command, title: item.commandTitle ?? item.title, subtitle: project.name, symbol: "folder", tint: .brandProject, keywords: "bowl \(project.name)") {
                    item.perform()
                })
            }
        }
        // The selected entries into a bowl or back to the Inbox.
        // Entries in a bowl shared with me to view only stay where they are.
        let selected = controller.selectedNotes.filter { $0.modelContext != nil && !$0.isDeleted && !BowlSharing.shared.isReadOnly($0) }
        if !selected.isEmpty {
            let what = selected.count == 1 ? String(localized: "“\(selected[0].displayTitle)”", comment: "A name or text in quotation marks") : String(localized: "\(selected.count) entries")
            let context = Library.shared.context
            if !selected.allSatisfy(\.isInInbox) {
                items.append(CommandItem(kind: .command, title: String(localized: "Move to Inbox"), subtitle: what, symbol: "tray", tint: .brandSky, keywords: SearchAsk.keywords(.init("bowl, file", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) {
                    Undoable.move(selected, toBowl: nil, named: nil, in: context)
                })
            }
            for project in Library.shared.activeProjects where !BowlSharing.shared.isReadOnly(project.id) {
                let key = Projects.key(project)
                guard !selected.allSatisfy({ $0.projectIDs == [key] }) else { continue }
                items.append(CommandItem(kind: .command, title: String(localized: "Move to \(project.name)"), subtitle: what, symbol: "folder", tint: .brandProject, keywords: SearchAsk.keywords(.init("bowl, file", comment: "Search words, separated by commas, by which people find this place or command; the English ones work in every language too"))) {
                    Undoable.move(selected, toBowl: key, named: project.name, in: context)
                })
            }
        }
        return items
    }

    private static func entryItem(_ note: Note, query: String?, controller: MainWindowController) -> CommandItem {
        let bowl = note.projectIDs.first.flatMap { Library.shared.project(key: $0)?.name } ?? String(localized: "Inbox")
        let date = note.updatedAt.formatted(date: .abbreviated, time: .omitted)
        let id = note.id
        return CommandItem(kind: .entry, title: note.displayTitle, subtitle: "\(note.kindName) · \(bowl) · \(date)", symbol: note.kindSymbol, tint: .brandNavy) { [weak controller] in
            guard let controller, let note = Library.shared.note(id) else { return }
            if let query { SearchAsk.RecentSearches.add(query) }
            controller.open(found: note)
        }
    }
}

/// Search or Ask: the results in the list column of the sidebar's Search place under its field ("embedded": the field
/// is the column's, its keys are handed over by `SearchColumnViewController`; owner, 2026-12-04: "Auch auf dem mac
/// wollen wir chat und search in der sidebar als gemeinsame view haben. entferne die suche aus der topbar"), or a
/// floating panel with its own field (the global shortcut). Arrows move through the list, ↩ runs the selected row,
/// ⌘↩ asks, ⇧↩ shows all results; Escape closes the floating panel, clicking elsewhere too.
@MainActor
final class CommandBarController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private(set) static var current: CommandBarController?

    private enum Row {
        case header(String)
        case item(CommandItem)
    }

    private let panel: CommandBarPanel
    private let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    /// The answer above the results (⌘↩), and the card above the table in one column.
    private let card = AnswerCardView()
    private let stackColumn = NSStackView()
    private var observer: Observing?
    private var heightConstraint: NSLayoutConstraint?
    private weak var controller: MainWindowController?
    /// The Search place's field the results stand under; nil for the floating panel.
    private weak var anchor: NSSearchField?
    /// Embedded: the Search place's view the card and the results fill.
    private weak var host: NSView?
    /// Embedded and in front: it follows the chats and the model (hidden, it waits until it shows again).
    var isActive = true {
        didSet { if isActive, !oldValue { refresh() } }
    }
    private var rows: [Row] = []
    private var query = ""

    private static let width: CGFloat = 600
    private static let rowHeight: CGFloat = 40
    private static let headerHeight: CGFloat = 26
    private static let maxHeight: CGFloat = 460

    var isEmbedded: Bool { host != nil }

    /// The floating panel over the window, with its own field.
    static func show(for controller: MainWindowController) {
        current?.close()
        let bar = CommandBarController(controller: controller, anchor: nil)
        current = bar
        bar.present()
    }

    /// The results in the Search place's column (`host`), under its field; kept as long as the column.
    static func embedded(in host: NSView, field: NSSearchField, controller: MainWindowController) -> CommandBarController {
        let bar = CommandBarController(controller: controller, anchor: field, host: host)
        bar.present()
        return bar
    }

    private init(controller: MainWindowController, anchor: NSSearchField?, host: NSView? = nil) {
        self.controller = controller
        self.anchor = anchor
        self.host = host
        panel = CommandBarPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300), styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.takesKeyboard = anchor == nil
        super.init()
        query = anchor?.stringValue ?? ""
        build()
    }

    private func build() {
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.delegate = self
        panel.becomesKeyOnlyIfNeeded = true
        panel.setAccessibilityLabel(String(localized: "Search or Ask"))

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        panel.contentView = background

        let column = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.floatsGroupRows = false
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.refusesFirstResponder = true
        table.setAccessibilityLabel(String(localized: "Results"))
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stackColumn.orientation = .vertical
        stackColumn.alignment = .leading
        stackColumn.spacing = 6
        stackColumn.translatesAutoresizingMaskIntoConstraints = false
        stackColumn.addArrangedSubview(card)
        stackColumn.addArrangedSubview(scroll)
        card.widthAnchor.constraint(equalTo: stackColumn.widthAnchor).isActive = true
        scroll.widthAnchor.constraint(equalTo: stackColumn.widthAnchor).isActive = true
        wireCard()

        if let host {
            // The column's room: the card on top, the results below it to the column's bottom.
            host.addSubview(stackColumn)
            NSLayoutConstraint.activate([
                stackColumn.topAnchor.constraint(equalTo: host.topAnchor, constant: Space.xs),
                stackColumn.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 6),
                stackColumn.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -6),
                stackColumn.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
            return
        }
        background.addSubview(stackColumn)
        let height = scroll.heightAnchor.constraint(equalToConstant: Self.rowHeight * 6)
        heightConstraint = height

        field.placeholderString = String(localized: "Search or Ask")
        field.font = .systemFont(ofSize: 20)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.sendsActionOnEndEditing = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setAccessibilityLabel(String(localized: "Search or Ask"))

        let icon = NSImageView(image: .symbol("magnifyingglass", size: 18, weight: .medium))
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false

        background.addSubview(icon)
        background.addSubview(field)
        background.addSubview(line)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: Space.l),
            icon.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -Space.l),
            field.topAnchor.constraint(equalTo: background.topAnchor, constant: 14),
            line.topAnchor.constraint(equalTo: field.bottomAnchor, constant: Space.m),
            line.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stackColumn.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 6),
            stackColumn.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 6),
            stackColumn.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),
            stackColumn.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -6),
            height,
        ])
    }

    /// The card's buttons, and following what changes it: the model answering, its changes, the chat's entries.
    private func wireCard() {
        card.onClose = { [weak self] in
            guard let state = self?.controller?.state else { return }
            state.answerID = nil
            state.answerFollowsUp = false
            state.answerSourcesOnly = false
            state.chatScope = nil
            self?.refresh()
        }
        card.onFollowUp = { [weak self] in
            guard let state = self?.controller?.state else { return }
            state.answerFollowsUp.toggle()
            self?.refresh()
        }
        card.onSources = { [weak self] in
            guard let state = self?.controller?.state else { return }
            state.answerSourcesOnly.toggle()
            self?.refresh()
        }
        card.onOpenChat = { [weak self] in
            guard let self, let controller = self.controller else { return }
            self.dismissField()
            controller.openAnswerChat()
        }
        card.onOpenSource = { [weak self] id in
            guard let self, let controller = self.controller, let note = Library.shared.note(id) else { return }
            self.dismissField()
            controller.open(found: note)
        }
        card.onConfirm = { id, entry in
            ChatService.shared.confirm(id.map { [$0] }, in: entry, context: Library.shared.context)
        }
        card.onCancel = { id, entry in
            ChatService.shared.cancel(id.map { [$0] }, in: entry)
        }
        observer = Observing { [weak self] in
            let service = ChatService.shared
            _ = (service.thinking, service.status, service.actions, Library.shared.threads.count)
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isActive else { return }
                self.refresh()
            }
        }
    }

    /// The card (shown while the window has an answer), the field's words for Follow-up, the rows, the size. The
    /// Search place's field gets its words from its column (`SearchColumnViewController`).
    func refresh() {
        guard let controller else { return }
        let state = controller.state
        if !isEmbedded {
            field.placeholderString = state.answerFollowsUp ? String(localized: "Ask a follow-up") : String(localized: "Search or Ask")
        }
        if let thread = controller.answerThread(state.answerID) {
            let id = thread.id
            let descriptor = FetchDescriptor<ChatEntry>(predicate: #Predicate { $0.threadID == id }, sortBy: [SortDescriptor(\.createdAt)])
            let entries = (try? Library.shared.context.fetch(descriptor)) ?? []
            let answer = entries.last.flatMap { $0.role == .assistant ? $0.id : nil }
            card.show(
                entries: entries, scope: SearchAsk.chatName(thread.projectID, bowls: Library.shared.projects),
                thinking: ChatService.shared.thinking == id, status: ChatService.shared.status,
                actions: answer.map { ChatService.shared.actions(for: $0) } ?? [],
                followsUp: state.answerFollowsUp, sourcesOnly: state.answerSourcesOnly,
                note: { Library.shared.note($0) }
            )
            card.isHidden = false
        } else {
            card.isHidden = true
        }
        reload()
        position()
    }

    /// Done with the field (a source or Open Chat chosen): the floating bar closes; the Search place stays.
    private func dismissField() {
        guard !isEmbedded else { return }
        let window = controller?.window
        close()
        window?.makeKeyAndOrderFront(nil)
    }

    private func present() {
        guard !isEmbedded else { return refresh() }
        guard let window = controller?.window else { return }
        window.makeKeyAndOrderFront(nil)
        refresh()
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    /// Floating: centred near the top of the window. Embedded: the column lays it out.
    private func position() {
        guard !isEmbedded, let window = controller?.window, let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        let frame = window.frame
        let width = min(Self.width, frame.width - 40)
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.maxY - 110 - height, width: width, height: height), display: true)
    }

    func close() {
        guard !isEmbedded else { return }
        observer?.cancel()
        observer = nil
        panel.delegate = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if Self.current === self { Self.current = nil }
    }

    /// The Search place's field's text changed.
    func update(query new: String) {
        guard new != query else { return }
        query = new
        reload()
    }

    private func reload() {
        guard let controller else { return }
        let text = isEmbedded ? query : field.stringValue
        rows = CommandBarItems.sections(for: text, controller: controller).flatMap { section -> [Row] in
            (section.title.map { [Row.header($0)] } ?? []) + section.items.map { .item($0) }
        }
        table.reloadData()
        selectBest()
        guard !isEmbedded else { return }
        let content = rows.reduce(CGFloat(0)) { $0 + height(of: $1) }
        let height = min(max(content, Self.rowHeight), Self.maxHeight)
        if heightConstraint?.constant != height { heightConstraint?.constant = height }
    }

    /// The best row (`SearchAsk.best`): the closest fit by name, a bowl or an entry before a command that does
    /// something, which is never chosen over an entry or bowl that fits as well; "Show All Results" when nothing
    /// fits well enough. Asking is ⌘↩, never Return. With an empty field: the first row.
    private func selectBest() {
        let selectable = rows.indices.filter { if case .item = rows[$0] { true } else { false } }
        guard let first = selectable.first else { return }
        let text = SearchAsk.question(isEmbedded ? query : field.stringValue)
        var best = first
        if let text {
            let candidates: [(row: Int, fit: SearchAsk.Fit, pick: SearchAsk.Pick)] = selectable.compactMap { index in
                guard case .item(let item) = rows[index] else { return nil }
                let pick: SearchAsk.Pick
                switch item.kind {
                case .bowl, .smartFilter: pick = .bowl
                case .entry: pick = .entry
                case .command: pick = item.onlyGoes ? .place : .action
                case .showAll, .chat, .recentSearch: return nil
                }
                // A command is named by its title without "Go to" ("Inbox" fits "Go to Inbox" exactly).
                return (index, SearchAsk.fit(text, name: item.placeName ?? item.title), pick)
            }
            if let chosen = SearchAsk.best(candidates.map { ($0.fit, $0.pick) }) {
                best = candidates[chosen].row
            } else if let all = selectable.first(where: { if case .item(let item) = rows[$0] { item.kind == .showAll } else { false } }) {
                best = all
            }
        } else {
            best = selectable.first { index in
                if case .item(let item) = rows[index] { return item.kind != .showAll }
                return false
            } ?? first
        }
        table.selectRowIndexes([best], byExtendingSelection: false)
        table.scrollRowToVisible(0)
    }

    private func height(of row: Row) -> CGFloat {
        if case .header = row { return Self.headerHeight }
        return Self.rowHeight
    }

    private func item(at row: Int) -> CommandItem? {
        guard rows.indices.contains(row), case .item(let item) = rows[row] else { return nil }
        return item
    }

    private func run(_ item: CommandItem) {
        // In the Search place the field and its results stay (an entry opens beside them).
        if !isEmbedded {
            let window = controller?.window
            close()
            window?.makeKeyAndOrderFront(nil)
        }
        item.run()
    }

    func runSelected() {
        guard let item = item(at: table.selectedRow) else { return }
        run(item)
    }

    /// ⌘↩: what is typed goes to Porridge; the answer comes on the card above the results, the bar stays. On
    /// Follow-up the field held the question only: it is emptied for the next one.
    func ask() {
        guard let controller else { return }
        let text = isEmbedded ? query : field.stringValue
        let followsUp = controller.state.answerFollowsUp
        controller.askInBar(text)
        if followsUp {
            if isEmbedded { controller.state.searchText = "" } else { field.stringValue = "" }
            query = ""
        }
        refresh()
    }

    /// ⇧↩: the search page with every result.
    func showAll() {
        guard let item = rows.compactMap({ if case .item(let item) = $0, item.kind == .showAll { item } else { nil } }).first else { return }
        run(item)
    }

    /// The titles of the rows, headings in brackets (the debug driver).
    var dump: [String] {
        rows.enumerated().map { index, row in
            switch row {
            case .header(let title): "[\(title)]"
            case .item(let item): (index == table.selectedRow ? "> " : "  ") + item.title + (item.subtitle.map { " — \($0)" } ?? "") + " · " + item.kind.label
            }
        }
    }

    @objc private func clicked() {
        guard item(at: table.clickedRow) != nil else { return }
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        runSelected()
    }

    // MARK: Keys

    /// The keys of a field (its own or the Search place's): true when handled.
    func handle(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            move(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            move(by: -1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.command) {
                ask()
            } else if flags.contains(.shift) {
                showAll()
            } else {
                runSelected()
            }
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        reload()
        position()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        handle(selector)
    }

    private func move(by offset: Int) {
        guard !rows.isEmpty else { return }
        var row = table.selectedRow
        repeat {
            row += offset
        } while rows.indices.contains(row) && item(at: row) == nil
        guard rows.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func windowDidResignKey(_ notification: Notification) {
        if !isEmbedded { close() }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        height(of: rows[row])
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        item(at: row) != nil
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let label = NSTextField.label(title, font: MacType.font(.subheadline, weight: .semibold), color: .secondaryLabelColor)
            let view = NSView()
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
                label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Space.xs),
            ])
            return view
        case .item(let item):
            let cell = (tableView.makeView(withIdentifier: CommandBarCell.identifier, owner: nil) as? CommandBarCell) ?? CommandBarCell()
            cell.show(item)
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if case .header = rows[row] { return PlainGroupRowView() }
        return ResultRowView()
    }
}

/// A result row whose selection is a soft accent wash under the normal text: readable in light and dark, whether the
/// panel is key or not (the table never takes the keyboard), and the same in the debug driver's pictures.
private final class ResultRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    /// The cells keep their own colours on the wash.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A heading row without the group row's floating bar.
private final class PlainGroupRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
}

/// A borderless panel; the floating one takes the keyboard, the anchored one leaves it with the toolbar's field.
private final class CommandBarPanel: NSPanel {
    var takesKeyboard = true
    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }
}

private final class CommandBarCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CommandBarCell")

    private let icon = NSImageView()
    private let title = NSTextField.label(font: .systemFont(ofSize: 14))
    private let subtitle = NSTextField.label(font: MacType.font(.subheadline), color: .secondaryLabelColor)
    private let kind = NSTextField.label(font: MacType.font(.subheadline), color: .tertiaryLabelColor)

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingTail
        subtitle.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        kind.setContentCompressionResistancePriority(.required, for: .horizontal)
        let texts = NSStackView.vertical([title, subtitle], spacing: 1)
        let row = NSStackView.horizontal([icon, texts, NSView(), kind], spacing: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ item: CommandItem) {
        icon.image = .symbol(item.symbol, size: 14, weight: .medium)
        icon.contentTintColor = item.tint.readable
        title.stringValue = item.title
        title.font = .systemFont(ofSize: 14)
        subtitle.stringValue = item.subtitle ?? ""
        subtitle.isHidden = item.subtitle == nil
        kind.stringValue = item.kind.label
        setAccessibilityLabel([item.title, item.subtitle, item.kind.label].compactMap { $0 }.joined(separator: ", "))
    }
}
