import AppKit

/// The Inbox rail (woday stage 6, owner decision E6 as recommended): the inspector's third mode, beside Details and
/// Record. A head "Inbox ⌄" whose menu chooses what it shows (Inbox, To-dos, No Due Date, Captured Today, the pinned
/// bowls, Bowls ▸, Smart Filters ▸; `RailScope`, kept with the window), a Filter of kinds, the capture line "New in
/// Inbox…" (Return a note, ⌘Return a to-do, `InboxRail.capture`), then the entries as rows of the list
/// (`NoteCellView`). Rows drag as the list's do (`.porridgeNote`): an open to-do onto a day of Today's strip, a block
/// of the agenda or the sidebar's Today gets that day (`DayDrop`); notes and links are refused there ("Only to-dos get
/// a day") and never become to-dos. A click opens the entry in the detail, as a click in the list does; the table
/// clicked last keeps its light (`WindowState.railSelection`).
final class RailViewController: NSViewController, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
    private let state: WindowState
    private let library = Library.shared
    let table = NoteTableView()
    private let scroll = NSScrollView()
    private let headButton = NSButton()
    private let filterButton = NSButton()
    let field = RailCaptureField()
    private let empty = EmptyMessageView()
    private var dataSource: NoteListDataSource!
    private var libraryToken: UUID?
    private var observers: [Observing] = []
    private var isSyncingSelection = false
    private var isApplying = 0
    /// What the rows were drawn for (a change of scope draws them again: the Inbox shows "✦ Bowl").
    private var shownScope: RailScope?
    private var needsReload = true

    /// The inspector shows the rail: it builds its list only then.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                reload()
                remeasureRows()
            }
        }
    }
    /// A drag of rows of the rail is over (dropped anywhere, or cancelled).
    var onDragEnded: (() -> Void)?

    init(state: WindowState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        MainActor.assumeIsolated {
            library.stopObserving(libraryToken)
            observers.cancelAll()
        }
    }

    override func loadView() {
        headButton.isBordered = false
        headButton.imagePosition = .imageTrailing
        headButton.image = .symbol("chevron.down", size: 11, weight: .semibold)
        headButton.contentTintColor = .secondaryLabelColor
        headButton.lineBreakMode = .byTruncatingTail
        headButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headButton.target = self
        headButton.action = #selector(showScopeMenu(_:))
        headButton.toolTip = String(localized: "Choose what the rail shows")
        headButton.translatesAutoresizingMaskIntoConstraints = false

        filterButton.isBordered = false
        filterButton.bezelStyle = .inline
        filterButton.target = self
        filterButton.action = #selector(showFilterMenu(_:))
        filterButton.setAccessibilityLabel(String(localized: "Filter"))
        filterButton.toolTip = String(localized: "Filter")
        filterButton.translatesAutoresizingMaskIntoConstraints = false
        filterButton.setContentHuggingPriority(.required, for: .horizontal)
        filterButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        field.delegate = self
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.toolTip = String(localized: "Return adds a note, ⌘Return a to-do")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.onSubmit = { [weak self] asTodo in self?.submit(asTodo: asTodo) }

        let column = NSTableColumn(identifier: .init("main"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.usesAutomaticRowHeights = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.delegate = self
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.doubleAction = #selector(openInNewWindow(_:))
        table.target = self
        table.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        table.onIntake = { [weak self] pasteboard in
            guard let self else { return false }
            return Intake.accept(pasteboard, project: InboxRail.destination(self.state.railScope, bowls: self.library.projects,
                                                                            isReadOnly: BowlSharing.shared.isReadOnly), state: self.state)
        }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.setAccessibilityLabel(String(localized: "Inbox Rail"))

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        [headButton, filterButton, field, scroll, empty].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            headButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 6),
            headButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            headButton.trailingAnchor.constraint(lessThanOrEqualTo: filterButton.leadingAnchor, constant: -6),
            filterButton.centerYAnchor.constraint(equalTo: headButton.centerYAnchor),
            filterButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.m),
            field.topAnchor.constraint(equalTo: headButton.bottomAnchor, constant: Space.s),
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.m),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.m),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            empty.topAnchor.constraint(equalTo: field.bottomAnchor),
            empty.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            empty.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        // Tab: the field, then the rows.
        field.nextKeyView = table
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        dataSource = NoteListDataSource(tableView: table) { [weak self] table, _, _, item in
            self?.cell(for: item, in: table) ?? NSView()
        }
        dataSource.onDragEnded = { [weak self] in
            DayDropHint.hide()
            self?.onDragEnded?()
        }
        libraryToken = library.observe { [weak self] in self?.reload() }
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.railScope, self.state.railKind, SmartFilterStore.shared.filters)
            self.reload()
        })
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.selection, self.state.railSelection)
            self.syncSelection()
        })
    }

    /// Shown again (the inspector opened by dragging its divider): what changed meanwhile comes in.
    override func viewDidLayout() {
        super.viewDidLayout()
        if needsReload, isActive { DispatchQueue.main.async { [weak self] in self?.reload() } }
        // The rail comes back at another width (folded by the window, the divider pulled): the rows measure their
        // wrapping lines again; otherwise a row measured wider kept its height and cut its footer.
        let width = table.bounds.width
        if width > 0, abs(width - measuredWidth) > 0.5 {
            measuredWidth = width
            remeasureRows()
        }
    }

    /// Every row measured again: once the cells were laid out at the new width (their labels then know how many lines
    /// they take), and again after the inspector's opening animation (a row measured while the rail was folded kept
    /// a height one preview line short and cut its footer).
    private func remeasureRows() {
        for delay in [0.0, 0.3, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.table.numberOfRows > 0 else { return }
                self.table.layoutSubtreeIfNeeded()
                self.table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<self.table.numberOfRows))
            }
        }
    }
    private var measuredWidth: CGFloat = 0

    // MARK: Content

    private var isShowing: Bool { isActive && isViewLoaded && view.window != nil && !view.isHiddenOrHasHiddenAncestor }

    /// The scope as it can be shown (a bowl gone since: the Inbox).
    private var scope: RailScope {
        InboxRail.resolved(state.railScope, bowls: library.projects, filters: SmartFilterStore.shared.filters)
    }

    /// The entries the rail shows, in order.
    var shownNotes: [Note] {
        InboxRail.notes(scope, in: library.notes, bowls: library.projects, filters: SmartFilterStore.shared.filters,
                        kind: state.railKind, now: TodayClock.now)
    }

    func reload() {
        guard isViewLoaded, dataSource != nil else { return }
        guard isShowing else {
            needsReload = true
            return
        }
        needsReload = false
        let scope = scope
        if scope != state.railScope { state.railScope = scope }
        let notes = shownNotes
        var snapshot = NSDiffableDataSourceSnapshot<ListSection, ListItem>()
        let section = ListSection(id: "rail", title: "", tint: .sky)
        let items = notes.map { ListItem.note($0.id) }
        if !items.isEmpty {
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        // Another scope draws its rows another way ("✦ Bowl" in the Inbox, the bowl's name elsewhere).
        let scopeChanged = shownScope != scope
        shownScope = scope
        isApplying += 1
        dataSource.apply(snapshot, animatingDifferences: !scopeChanged && view.window != nil) { [weak self] in
            guard let self else { return }
            self.isApplying -= 1
            self.syncSelection()
            // Rows of another scope are drawn again once the snapshot is in (a reload inside an update that also moves
            // rows draws the wrong row, see `NoteListViewController.redraw`), and measured at this width.
            if scopeChanged, self.table.numberOfRows > 0 {
                self.table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<self.table.numberOfRows), columnIndexes: IndexSet(integer: 0))
                self.remeasureRows()
            }
        }
        updateHead(scope: scope)
        empty.isHidden = !items.isEmpty
        scroll.isHidden = items.isEmpty
        if items.isEmpty {
            empty.show(title: InboxRail.emptyTitle(scope, kind: state.railKind), message: "", symbol: symbol(for: scope))
        }
        if scopeChanged { table.scrollRowToVisible(0) }
        syncSelection()
    }

    private func updateHead(scope: RailScope) {
        let title = InboxRail.title(scope, bowls: library.projects, filters: SmartFilterStore.shared.filters)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        headButton.attributedTitle = NSAttributedString(string: title + " ", attributes: [
            .font: MacType.font(.title2, weight: .heavy), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
        headButton.setAccessibilityLabel(String(localized: "Rail shows \(title)"))
        let filtered = state.railKind != nil
        filterButton.image = .symbol(filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", size: 15, weight: .regular)
        filterButton.contentTintColor = filtered ? .controlAccentColor : .secondaryLabelColor
        filterButton.setAccessibilityValue(state.railKind?.title ?? String(localized: "All Kinds"))
        field.placeholderString = InboxRail.placeholder(scope, bowls: library.projects, isReadOnly: BowlSharing.shared.isReadOnly)
    }

    private func symbol(for scope: RailScope) -> String {
        switch scope {
        case .inbox: "tray"
        case .todos: "checklist"
        case .noDueDate: "calendar.badge.minus"
        case .capturedToday: "calendar"
        case .bowl: "folder"
        case .smartFilter: "line.3.horizontal.decrease"
        }
    }

    private func cell(for item: ListItem, in table: NSTableView) -> NSView {
        guard case .note(let id) = item else { return NSView() }
        let cell = table.makeView(withIdentifier: NoteCellView.identifier, owner: nil) as? NoteCellView ?? NoteCellView()
        cell.agenda = nil
        cell.slot = nil
        cell.isUnderAppointment = false
        if let note = library.note(id) {
            let scope = scope
            let mixesBowls: Bool = switch scope {
            case .inbox, .bowl: false
            case .todos, .noDueDate, .capturedToday, .smartFilter: true
            }
            cell.show(note, buckets: library.activeProjects, showsSuggestions: scope == .inbox, namesBuckets: mixesBowls)
            // To-dos and No Due Date show only what is open: a to-do ticked there leaves, so it comes with Undo.
            let leaves = scope.isTodoScope
            cell.onToggleDone = { [library] note in Todos.tick(note, leavesList: leaves, in: library.context) }
        }
        return cell
    }

    // MARK: Choosing

    private func syncSelection() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        var rows = IndexSet()
        if let chosen = state.railSelection, chosen == state.selection {
            for id in chosen {
                if let row = dataSource.row(forItemIdentifier: .note(id)), row >= 0 { rows.insert(row) }
            }
        }
        if table.selectedRowIndexes != rows {
            table.selectRowIndexes(rows, byExtendingSelection: false)
            if let first = rows.first { table.scrollRowToVisible(first) }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection, isApplying == 0 else { return }
        let ids = table.selectedRowIndexes.compactMap { row -> UUID? in
            if case .note(let id)? = dataSource.itemIdentifier(forRow: row) { return id }
            return nil
        }
        choose(ids)
    }

    /// Opens entries in the detail as a click in the list does; the rail keeps the light.
    func choose(_ ids: [UUID]) {
        state.railSelection = ids.isEmpty ? nil : ids
        if ids != state.selection { state.selection = ids }
    }

    /// ↩ opens the chosen entry in the detail (the keyboard goes there); ⌥⌘↓ opens the scope menu.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if flags == [.command, .option], event.keyCode == 125 {
            showScopeMenu(nil)
            return true
        }
        guard flags.isEmpty, event.keyCode == 36 || event.keyCode == 76, state.openNoteID != nil else { return false }
        (view.window?.windowController as? MainWindowController)?.split.detail.noteDetail?.focusEntry()
        return true
    }

    @objc private func openInNewWindow(_ sender: Any?) {
        guard table.clickedRow >= 0, case .note(let id)? = dataSource.itemIdentifier(forRow: table.clickedRow) else { return }
        NoteWindowController.open(id)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = table.clickedRow
        var rows = table.selectedRowIndexes
        if clicked >= 0, !rows.contains(clicked) { rows = [clicked] }
        let notes = rows.compactMap { row -> Note? in
            if case .note(let id)? = dataSource.itemIdentifier(forRow: row) { return library.note(id) }
            return nil
        }
        guard !notes.isEmpty else { return }
        NoteOperations.addItems(for: notes, to: menu, state: state, window: view.window)
    }

    // MARK: Scope and Filter

    /// "Inbox ⌄": Inbox, To-dos, No Due Date, Captured Today (each with its count), the pinned bowls, Bowls ▸, Smart
    /// Filters ▸; the one shown ticked.
    func scopeMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Rail"))
        let bowls = library.projects
        let filters = SmartFilterStore.shared.filters
        let current = scope
        func add(_ scope: RailScope, _ title: String, symbol: String, to menu: NSMenu, counted: Bool = false) {
            let item = menu.add(title, symbol: symbol) { [weak self] in self?.state.railScope = scope }
            item.state = scope == current ? .on : .off
            if counted {
                let count = InboxRail.notes(scope, in: library.notes, bowls: bowls, filters: filters, now: TodayClock.now).count
                if count > 0 { item.badge = NSMenuItemBadge(count: count) }
            }
        }
        add(.inbox, String(localized: "Inbox"), symbol: "tray", to: menu, counted: true)
        add(.todos, String(localized: "To-dos"), symbol: "checklist", to: menu, counted: true)
        add(.noDueDate, String(localized: "No Due Date"), symbol: "calendar.badge.minus", to: menu, counted: true)
        add(.capturedToday, String(localized: "Captured Today"), symbol: "calendar", to: menu, counted: true)
        let active = library.activeProjects
        let pinned = active.filter(\.isPinned)
        if !pinned.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: String(localized: "pinned.bowls", defaultValue: "Pinned", comment: "Heading over the pinned bowls (plural); not the state of one")))
            for bowl in pinned { add(.bowl(bowl.id), bowl.name, symbol: "folder", to: menu) }
        }
        menu.addItem(.separator())
        let bowlsItem = NSMenuItem(title: String(localized: "Bowls"), action: nil, keyEquivalent: "")
        bowlsItem.image = .symbol("folder", size: 13)
        let bowlsMenu = NSMenu(title: String(localized: "Bowls"))
        for bowl in active { add(.bowl(bowl.id), bowl.name, symbol: "folder", to: bowlsMenu) }
        if active.isEmpty { bowlsMenu.add(String(localized: "No Bowls"), enabled: false) {} }
        bowlsItem.submenu = bowlsMenu
        if case .bowl = current, !pinned.contains(where: { .bowl($0.id) == current }) { bowlsItem.state = .mixed }
        menu.addItem(bowlsItem)
        let filtersItem = NSMenuItem(title: String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl"), action: nil, keyEquivalent: "")
        filtersItem.image = .symbol("line.3.horizontal.decrease", size: 13)
        let filtersMenu = NSMenu(title: String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl"))
        for filter in filters { add(.smartFilter(filter.id), filter.name, symbol: "line.3.horizontal.decrease", to: filtersMenu) }
        if filters.isEmpty { filtersMenu.add(String(localized: "No Recipes"), enabled: false) {} }
        filtersItem.submenu = filtersMenu
        if case .smartFilter = current { filtersItem.state = .mixed }
        menu.addItem(filtersItem)
        return menu
    }

    @objc private func showScopeMenu(_ sender: Any?) {
        scopeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: headButton.bounds.maxY + 4), in: headButton)
    }

    /// Filter: All Kinds, then the kinds (To-dos, Meetings, Notes, Links, Images, Files); the one shown ticked.
    func filterMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Filter"))
        let all = menu.add(String(localized: "All Kinds")) { [weak self] in self?.state.railKind = nil }
        all.state = state.railKind == nil ? .on : .off
        menu.addItem(.separator())
        for kind in InboxRail.kinds {
            let item = menu.add(kind.title, symbol: kind.symbol) { [weak self] in self?.state.railKind = kind }
            item.state = state.railKind == kind ? .on : .off
        }
        return menu
    }

    @objc private func showFilterMenu(_ sender: Any?) {
        filterMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: filterButton.bounds.maxY + 4), in: filterButton)
    }

    // MARK: "New in Inbox"

    /// The keyboard into the capture line.
    func focusField() {
        _ = view
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isShowing else { return }
            self.view.window?.makeFirstResponder(self.field)
        }
    }

    /// Return (a note) or ⌘Return (a to-do) in the capture line: made in the Inbox (or the rail's bowl), saved; a day in
    /// a to-do's title becomes its due day (with its toast); a web address becomes a link. The field empties and keeps
    /// the keyboard for the next one; nothing opens.
    @discardableResult
    func submit(asTodo: Bool) -> Note? {
        let text = field.stringValue
        guard let capture = InboxRail.capture(text, asTodo: asTodo, scope: scope) else {
            NSSound.beep()
            return nil
        }
        field.stringValue = ""
        let bowl = InboxRail.destination(scope, bowls: library.projects, isReadOnly: BowlSharing.shared.isReadOnly)
        if case .link(let address) = capture {
            let note = LinkImport.add(address, context: library.context, processing: library.processing)
            if let bowl, !note.projectIDs.contains(bowl) {
                note.projectIDs = [bowl]
                note.filedAt = Date()
            }
            library.save()
            library.setNeedsReload()
            return note
        }
        guard let note = InboxRail.make(capture, bowl: bowl, in: library.context) else { return nil }
        if note.isTodo { Undoable.dueFromTitle(note, in: library.context) }
        library.setNeedsReload()
        return note
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === field else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let command = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            submit(asTodo: command)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc leaves the field (what was typed is let go).
            field.stringValue = ""
            view.window?.makeFirstResponder(table)
            return true
        default:
            return false
        }
    }

    // MARK: Debug driver

    /// The rail as text: its title, its Filter and each row ("todo Call Mom · due 2026-12-01").
    var debugDump: String {
        let title = InboxRail.title(scope, bowls: library.projects, filters: SmartFilterStore.shared.filters)
        let rows = shownNotes.map { note in
            let kind = note.isTodo ? (note.isDone ? "done" : "todo") : note.isLink ? "link" : note.isRecording ? "meeting" : "note"
            return "\(kind) \(note.displayTitle)" + (note.todoDue.map { " · due \($0)" } ?? "")
        }
        let shownRows = table.numberOfRows
        return "rail \(title)\(state.railKind.map { " [\($0.title)]" } ?? "") active=\(isActive) rows=\(shownRows) placeholder=\"\(field.placeholderString ?? "")\": "
            + (rows.isEmpty ? "empty – \(InboxRail.emptyTitle(scope, kind: state.railKind))" : rows.joined(separator: " | "))
    }

    /// The row of an entry of that title.
    func debugRow(titled title: String) -> Int? {
        guard let note = shownNotes.first(where: { $0.displayTitle == title }) else { return nil }
        let row = dataSource.row(forItemIdentifier: .note(note.id)) ?? -1
        return row >= 0 ? row : nil
    }

    /// What a drag of these rows puts on the pasteboard, as the table's own drag does (`pasteboardWriterForRow`).
    func debugWriteDrag(rows: [Int], to pasteboard: NSPasteboard) -> Bool {
        let items = rows.compactMap { dataSource.tableView(table, pasteboardWriterForRow: $0) as? NSPasteboardItem }
        guard items.count == rows.count, !items.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items)
    }
}

/// The capture line: ⌘Return makes a to-do (the field editor does not send it as a newline).
final class RailCaptureField: NSTextField {
    var onSubmit: ((Bool) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if event.type == .keyDown, flags == .command, event.keyCode == 36 || event.keyCode == 76, currentEditor() != nil {
            onSubmit?(true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
