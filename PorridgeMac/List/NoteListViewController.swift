import AppKit
import SwiftData

/// The middle column: the notes of the page chosen in the sidebar, in sections, newest first. Notes can be
/// dragged onto bowls in the sidebar; files, pictures and links dropped here come into the page.
final class NoteListViewController: NSViewController, NSTableViewDelegate, NSMenuDelegate {
    private let state: WindowState
    private let library = Library.shared
    let table = NoteTableView()
    private let scroll = NSScrollView()
    private let header = ListHeaderView()
    private let empty = EmptyMessageView()
    /// On top of the Inbox: entries that belong together, suggested as a new bowl.
    private let bundleBanner = InboxBundleBanner()
    private var dataSource: NoteListDataSource!
    /// Direction 3, Today in a wide list column: today's card over the whole width above, the appointments' timeline
    /// on the left (the list's own table), To-dos, Done Today and Captured Today on the right.
    private let cardPane = ListPane()
    private let sidePane = ListPane()
    /// Today shows in two columns now (`columnsWidth`).
    private var isSplit = false
    /// Whether the column was wide enough for two columns at its last layout.
    private var laidOutWide: Bool?
    private var cardHeight: NSLayoutConstraint!
    private var narrowLayout: [NSLayoutConstraint] = []
    private var splitLayout: [NSLayoutConstraint] = []
    /// From this width of the list column Today stands in two columns (the draft: a grid of 1.15 : 0.85 with a gap of
    /// 22 in at most 680 pt; below, one column as before). At 620 pt the to-dos keep about 260 pt.
    static let columnsWidth: CGFloat = 620
    private var sectionsByID: [String: ListSection] = [:]
    /// The entries moved in a little under the appointment they are linked to (`NoteListContent.Built.indented`).
    private var indented: Set<UUID> = []
    private var libraryToken: UUID?
    private var observers: [Observing] = []
    private var shownPage: SidebarPage?
    private var isSyncingSelection = false
    /// Snapshots still being applied.
    private var isApplying = 0
    /// Today's timeline: the time column of its rows, the folded appointments (`Built`).
    private var slots: [ListItem: TimelineSlot] = [:]
    /// The To-dos agenda: how its rows' footers read (`Built.agenda`).
    private var agendaSlots: [ListItem: AgendaSlot] = [:]
    /// The agenda's blocks that take a dragged to-do, by section id (woday stage 5).
    private var dayTargets: [String: DayDrop.Target] = [:]
    /// A to-do is dragged: the agenda's empty days of the week stand as places.
    private var showsEmptyDays = false
    /// What of Today is opened (the card's "And 4 More", Captured's "Show All"), for the day
    /// it was opened on.
    private var todayOpened = NoteListContent.TodayOpened()
    private var openedDay: Date?
    /// The calendar day Today last saw as today (`TodayDay.isNewDay`).
    private var seenToday: Date?
    /// The presses on Today seen last (`WindowState.todayReturns`).
    private var seenReturns = 0
    /// Today's card as built (its head and buttons).
    private var todayCard: TodayPlan.Card?
    /// Turns appointments running or over every minute while Today shows today.
    private var minuteTimer: Timer?
    private var shownMinute = 0
    private var settingsObserver: NSObjectProtocol?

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
            minuteTimer?.invalidate()
            if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        }
    }

    override func loadView() {
        for (table, scroll) in [(table, scroll), (sidePane.table, sidePane.scroll), (cardPane.table, cardPane.scroll)] {
            setUp(table, in: scroll)
        }
        table.setAccessibilityLabel(String(localized: "Notes"))

        let root = NSView()
        root.addSubview(header)
        root.addSubview(bundleBanner)
        root.addSubview(cardPane.scroll)
        root.addSubview(scroll)
        root.addSubview(sidePane.scroll)
        root.addSubview(empty)
        cardPane.scroll.isHidden = true
        sidePane.scroll.isHidden = true
        cardHeight = cardPane.scroll.heightAnchor.constraint(equalToConstant: 0)
        narrowLayout = [scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor)]
        splitLayout = [scroll.trailingAnchor.constraint(equalTo: sidePane.scroll.leadingAnchor)]
        header.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bundleBanner.topAnchor.constraint(equalTo: header.bottomAnchor),
            bundleBanner.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bundleBanner.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cardPane.scroll.topAnchor.constraint(equalTo: bundleBanner.bottomAnchor),
            cardPane.scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cardPane.scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cardHeight,
            scroll.topAnchor.constraint(equalTo: cardPane.scroll.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            // The right column: 0.85 of 2 parts, as in the draft.
            sidePane.scroll.topAnchor.constraint(equalTo: cardPane.scroll.bottomAnchor),
            sidePane.scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sidePane.scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidePane.scroll.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.425),
            // The room of the empty message: from the head's title row (not below the segment, the filters or the
            // hint) to the bottom, the same on every page; it stays below those bars (`keepBelow`) and lets clicks
            // through to them.
            empty.topAnchor.constraint(equalTo: header.titleRowBottomAnchor),
            empty.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            empty.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        NSLayoutConstraint.activate(narrowLayout)
        empty.keepBelow(bundleBanner.bottomAnchor)
        view = root
    }

    /// A table of the list (the list's own, and Today's card and to-dos column in two columns) with its scroll view.
    private func setUp(_ table: NoteTableView, in scroll: NSScrollView) {
        let column = NSTableColumn(identifier: .init("main"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.usesAutomaticRowHeights = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.floatsGroupRows = true
        table.delegate = self
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        // To-dos dropped on a block of the agenda get its day (woday stage 5); files from outside still land on the
        // column around the table (`ImportDropView`).
        table.registerForDraggedTypes([.porridgeNote])
        table.onDragEnded = { [weak self] in self?.endDayDrag() }
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.doubleAction = #selector(openInNewWindow(_:))
        table.onIntake = { [weak self] pasteboard in
            guard let self else { return false }
            return Intake.accept(pasteboard, project: self.state.projectForNew, state: self.state)
        }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
    }

    private func makeDataSource(for table: NoteTableView) -> NoteListDataSource {
        let dataSource = NoteListDataSource(tableView: table) { [weak self] table, _, row, item in
            self?.cell(for: item, in: table) ?? NSView()
        }
        dataSource.sectionHeaderViewProvider = { [weak self] table, row, section in
            let cell = table.makeView(withIdentifier: SectionHeaderCell.identifier, owner: nil) as? SectionHeaderCell ?? SectionHeaderCell()
            let shown = self?.sectionsByID[section.id] ?? section
            cell.show(shown)
            return cell
        }
        dataSource.rowViewProvider = { table, row, item in
            item.base is ListSection ? GroupRowView() : NSTableRowView()
        }
        return dataSource
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        dataSource = makeDataSource(for: table)
        sidePane.dataSource = makeDataSource(for: sidePane.table)
        cardPane.dataSource = makeDataSource(for: cardPane.table)
        dataSource.onValidateDrop = { [weak self] info, row, operation in
            self?.validateDayDrop(info, row: row, operation: operation) ?? []
        }
        dataSource.onAcceptDrop = { [weak self] info, row in
            self?.acceptDayDrop(info, row: row) ?? false
        }
        dataSource.onDragBegan = { [weak self] rows in self?.beginDayDrag(rows) }
        dataSource.onDragEnded = { [weak self] in self?.endDayDrag() }
        header.onFilter = { [weak self] kind in self?.state.kindFilter = kind }
        header.onTag = { [weak self] tag in
            guard let self else { return }
            if !self.state.searchTags.contains(where: { $0.lowercased() == tag.lowercased() }) { self.state.searchTags.append(tag) }
        }
        header.onRemoveTag = { [weak self] tag in self?.state.searchTags.removeAll { $0.lowercased() == tag.lowercased() } }
        header.onHint = { [weak self] hint in
            DailyHintFeed.open(hint, in: self?.view.window?.windowController as? MainWindowController)
        }
        header.onTriage = { [weak self] in self?.toggleTriage() }
        header.onToday = { [weak self] in self?.state.todayDay = nil }
        header.onPickDay = { [weak self] day in self?.state.todayDay = TodayDay.isToday(day) ? nil : day }
        header.stripMarks = { [weak self] days in
            guard let self else { return [] }
            let calendar = TodayCalendar.shared
            let appointments = calendar.status == .granted ? calendar.windowAppointments() : []
            return DayStrip.marks(for: days, notes: self.library.notes, appointments: appointments, now: TodayClock.now)
        }
        table.onKey = { [weak self] event in
            guard let self else { return false }
            return self.handleTriageKey(event) || self.handleTodayKey(event, in: self.table)
        }
        for pane in [sidePane, cardPane] {
            pane.table.onKey = { [weak self, weak pane] event in
                guard let self, let pane else { return false }
                return self.handleTodayKey(event, in: pane.table)
            }
        }
        header.onEmptyTrash = { [weak self] in
            guard let self, let window = self.view.window else { return }
            NoteOperations.confirmEmptyTrash(in: window, state: self.state)
        }

        libraryToken = library.observe { [weak self] in self?.reload() }
        // Today's appointments and the links to them (from other devices too).
        observers.append(Observing { [weak self] in
            guard let self, [.today, .bowls, .archive].contains(self.state.page) || self.state.page.projectID != nil else { return }
            // The day paged to is read through `appointments(on:)`, which follows the calendar's changes.
            _ = (TodayCalendar.shared.appointments(on: self.state.todayShownDay), TodayCalendar.shared.status, AppointmentLinks.shared.ledger, self.state.todayDay)
            _ = TodayCalendar.shared.clockVersion
            self.reload()
        })
        // Appointments turn running or over with the minute (Today showing today only).
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.minutePassed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
        // Today's cards were hidden or their settings changed (`TodaySettings`, this Mac only).
        let center = NotificationCenter.default.addObserver(forName: TodaySettings.changedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.page == .today else { return }
                self.reload()
            }
        }
        settingsObserver = center
        // A new day: Today goes back to it. Only when the calendar day really changed: the day chosen is not read here
        // before that, so choosing one (the strip, ‹ ›, View › Next Week) does not run this again and undo it (it did,
        // within seconds).
        observers.append(Observing { [weak self] in
            guard let self else { return }
            let today = TodayCalendar.shared.today
            let isNew = TodayDay.isNewDay(today, after: self.seenToday)
            self.seenToday = today
            guard isNew, self.state.todayDay != nil else { return }
            self.state.todayDay = nil
        })
        // The bowls' calendar window is read in the background (`TodayCalendar.loadWindow`): the strip's dots follow
        // once it came in.
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = TodayCalendar.shared.windowToken
            self.header.reloadStripMarks()
        })
        // A press on Today (its row of the sidebar, ⌘1, Go to Today): the strip back on today's week, the list at its
        // top. Only `todayReturns` is read here, so nothing else runs this.
        seenReturns = state.todayReturns
        observers.append(Observing { [weak self] in
            guard let self else { return }
            let returns = self.state.todayReturns
            guard returns != self.seenReturns else { return }
            self.seenReturns = returns
            self.header.showShownWeek()
            for table in self.allTables where table.numberOfRows > 0 { table.scrollRowToVisible(0) }
        })
        observers.append(Observing { [weak self] in
            guard let self else { return }
            // Read what the list depends on, so a change of it rebuilds the list.
            _ = (self.state.page, self.state.kindFilter, self.state.searchText, self.state.searchTags, self.state.isTriaging)
            // A smart filter changed (here or on another device), and the index while it loads.
            if self.state.page.smartFilterID != nil || self.state.page == .smart { _ = (SmartFilterStore.shared.filters, NoteIndex.shared.version) }
            self.reload()
        })
        observers.append(Observing { [weak self] in
            guard let self else { return }
            // The rail choosing (woday stage 6) takes the light off this list's rows.
            _ = (self.state.selection, self.state.railSelection)
            self.syncSelection()
        })
    }

    // MARK: Content

    private func reload() {
        if state.page == .today {
            let calendar = TodayCalendar.shared
            // Opening Today asks for the calendars, once (Today is the first place now, so this is mostly at the first
            // launch). Never with test data (`PORRIDGE_TEST_DATA`): a test run asks nobody.
            if calendar.status == .notDetermined, DataLocation.testFolder == nil { Task { await calendar.requestAccess() } }
            // Meetings recorded for an appointment are linked to it, also those from before: once each time Today is
            // opened, as on the iPhone, not at every reload of Today.
            if shownPage != .today {
                Task { @MainActor [library] in AppointmentLinks.shared.linkRecentMeetings(library.notes, in: library.context) }
            }
        }
        // The card and Captured close again on another day.
        if openedDay != state.todayShownDay {
            openedDay = state.todayShownDay
            todayOpened = NoteListContent.TodayOpened()
        }
        let built = NoteListContent.build(for: state, library: library, opened: todayOpened, emptyDays: showsEmptyDays)
        let pageChanged = shownPage != state.page
        shownMinute = Self.minute(TodayClock.now)
        shownPage = state.page
        // Two columns: Today in a wide list column with appointments and to-dos both there (`columnsWidth`).
        let split = wantsColumns(built)
        let modeChanged = split != isSplit
        isSplit = split
        var snapshots = Array(repeating: NSDiffableDataSourceSnapshot<ListSection, ListItem>(), count: 3)
        sectionsByID = [:]
        for (section, items) in built.sections {
            // A section of the same id keeps its place; its title may have changed.
            let pane = split ? Self.pane(ofSection: section.id) : 0
            snapshots[pane].appendSections([section])
            snapshots[pane].appendItems(items, toSection: section)
            sectionsByID[section.id] = section
        }
        // An entry that went under an appointment or out from under it keeps its cell: it is drawn again.
        let movedIn = indented.symmetricDifference(built.indented)
        indented = built.indented
        // A row whose time column changed (a to-do that got a time, one that went under an appointment) is drawn
        // again too.
        let oldSlots = slots
        slots = built.slots
        // A to-do that moved to another block of the agenda says its due day in the footer or leaves it to the head.
        let oldAgenda = agendaSlots
        agendaSlots = built.agenda
        dayTargets = built.dayTargets
        todayCard = built.card
        let sources: [NoteListDataSource] = [dataSource, sidePane.dataSource, cardPane.dataSource]
        for (index, source) in sources.enumerated() {
            let snapshot = snapshots[index]
            let redrawn = Set(source.snapshot().itemIdentifiers).intersection(snapshot.itemIdentifiers).filter { item in
                switch item {
                case .note(let id): movedIn.contains(id) || oldSlots[item] != slots[item] || oldAgenda[item] != agendaSlots[item]
                // Its line says how many entries are linked to it, which may have changed.
                case .appointment, .todayCardHead, .todayCardActions: true
                // The fixed rows (Open To-dos "5 open · 1 overdue", a smart filter's count) say what is in them: the same
                // item keeps its cell, so it is drawn again.
                case .link: true
                default: false
                }
            }
            // While rows move the table keeps its selection by row number and reports that after the animation:
            // it is not the user's choice, so the open note stays the one of the state.
            isApplying += 1
            // The rows drawn again are drawn once the snapshot is in, at the rows they then have, not as reloads within
            // it: a row that moved to another section and was reloaded in the same update got the cell of the row at
            // its old place (Today, after the morning card became the evening one: "Call Mom" without its time where
            // "Pick up passport photos" stood at 17:00, a second now line, the card's buttons gone), until the page
            // changed.
            source.apply(snapshot, animatingDifferences: !pageChanged && !modeChanged && view.window != nil) { [weak self] in
                guard let self else { return }
                self.isApplying -= 1
                if !pageChanged { self.redraw(redrawn, in: self.allTables[index]) }
                self.syncSelection()
                if index == 2 { self.fitCardPane() }
            }
        }
        header.show(page: state.page, library: library, state: state, kindCounts: built.kindCounts, appointmentCount: built.appointmentCount,
                    hidesOverdueHint: built.hidesOverdueHint)
        bundleBanner.host = self
        bundleBanner.refresh(isInbox: state.page == .inbox && state.searchText.isEmpty)
        let isEmpty = built.sections.isEmpty
        empty.isHidden = !isEmpty || state.page == .chat
        scroll.isHidden = isEmpty
        sidePane.scroll.isHidden = isEmpty || !split
        cardPane.scroll.isHidden = isEmpty || !split
        if modeChanged {
            NSLayoutConstraint.deactivate(split ? narrowLayout : splitLayout)
            NSLayoutConstraint.activate(split ? splitLayout : narrowLayout)
            if !split { cardHeight.constant = 0 }
        }
        if isEmpty { empty.show(title: built.emptyTitle, message: built.emptyMessage, symbol: built.emptySymbol) }
        syncSelection()
        if pageChanged || modeChanged {
            for table in allTables where table.numberOfRows > 0 { table.scrollRowToVisible(0) }
        }
    }

    /// Today in two columns: a wide list column, with the timeline and the to-dos both there.
    private func wantsColumns(_ built: NoteListContent.Built) -> Bool {
        guard state.page == .today, view.bounds.width >= Self.columnsWidth else { return false }
        let ids = built.sections.map { Self.pane(ofSection: $0.0.id) }
        return ids.contains(0) && ids.contains(1)
    }

    /// Where a section of Today stands in two columns: 0 the left (the timeline), 1 the right (to-dos, Done Today,
    /// Captured Today), 2 above both (today's card, the line about the calendars).
    private static func pane(ofSection id: String) -> Int {
        if id == "today-calendar" || id.hasPrefix("today-card-") { return 2 }
        return id == "today-timeline" ? 0 : 1
    }

    /// The list's tables: its own, and in two columns the to-dos column and the card above.
    private var allTables: [NoteTableView] { [table, sidePane.table, cardPane.table] }

    private func source(for table: NSTableView) -> NoteListDataSource {
        if table === sidePane.table { return sidePane.dataSource }
        if table === cardPane.table { return cardPane.dataSource }
        return dataSource
    }

    /// The table a command or the context menu is about: the one clicked, else the one with the keyboard.
    private var activeTable: NoteTableView {
        allTables.first { $0.clickedRow >= 0 } ?? allTables.first { view.window?.firstResponder === $0 } ?? table
    }

    /// The card above the columns as tall as its rows, at most half the column (then it scrolls).
    private func fitCardPane() {
        guard isSplit else { return }
        let card = cardPane.table
        guard card.numberOfRows > 0 else {
            if cardHeight.constant != 0 { cardHeight.constant = 0 }
            return
        }
        let most = max(view.bounds.height * 0.5, 160)
        // Measured at the most room first: rows out of sight are not measured.
        if cardHeight.constant < most {
            cardHeight.constant = most
            view.layoutSubtreeIfNeeded()
        }
        card.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<card.numberOfRows))
        card.layoutSubtreeIfNeeded()
        let needed = card.rect(ofRow: card.numberOfRows - 1).maxY + Space.s
        let height = min(needed, most).rounded()
        if abs(cardHeight.constant - height) > 0.5 { cardHeight.constant = height }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard state.page == .today else { return }
        let wide = view.bounds.width >= Self.columnsWidth
        if wide != laidOutWide {
            let first = laidOutWide == nil
            laidOutWide = wide
            // Not within this layout pass.
            if !first || wide { DispatchQueue.main.async { [weak self] in self?.reload() } }
        }
        let cardWidth = cardPane.table.bounds.width
        if isSplit, cardWidth != cardPane.laidOutWidth {
            cardPane.laidOutWidth = cardWidth
            DispatchQueue.main.async { [weak self] in self?.fitCardPane() }
        }
    }

    /// Draws these rows again where they are now (their cells made anew), and measures them again.
    private func redraw(_ items: Set<ListItem>, in table: NSTableView) {
        let dataSource = source(for: table)
        let rows = IndexSet(items.compactMap { item -> Int? in
            guard let row = dataSource.row(forItemIdentifier: item), row >= 0, row < table.numberOfRows else { return nil }
            return row
        })
        guard !rows.isEmpty else { return }
        table.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
        table.noteHeightOfRows(withIndexesChanged: rows)
    }

    private func cell(for item: ListItem, in table: NSTableView) -> NSView {
        switch item {
        case .note(let id):
            let cell = table.makeView(withIdentifier: NoteCellView.identifier, owner: nil) as? NoteCellView ?? NoteCellView()
            // Under the appointment it is linked to (Today, a bowl): one line, its symbol in the flucht of the
            // appointment's title; set before `show`, which draws it.
            cell.isUnderAppointment = indented.contains(id)
            if let note = library.note(id) {
                // A row of a bowl's To-dos agenda; set before `show`, which draws the footer.
                cell.agenda = agendaSlots[item]
                // A smart filter names each row's bowl.
                cell.show(note, buckets: library.activeProjects, showsSuggestions: state.page == .inbox, namesBuckets: state.page.smartFilterID != nil)
                // Today shows only what is open: a to-do ticked there leaves the list, so it comes with Undo.
                let leaves = state.page == .today
                cell.onToggleDone = { [library] note in Todos.tick(note, leavesList: leaves, in: library.context) }
            }

            cell.slot = state.page == .today ? slots[item] : nil
            return cell
        case .project(let id):
            let cell = table.makeView(withIdentifier: BucketCellView.identifier, owner: nil) as? BucketCellView ?? BucketCellView()
            if let project = library.project(id) {
                cell.show(project, notes: library.notes, appointments: AppointmentLinks.shared.appointmentCounts()[Projects.key(project)] ?? 0)
            }
            return cell
        case .link(let link):
            let cell = table.makeView(withIdentifier: LinkCellView.identifier, owner: nil) as? LinkCellView ?? LinkCellView()
            cell.show(link, library: library)
            return cell
        case .appointment(let key):
            let cell = table.makeView(withIdentifier: AppointmentCellView.identifier, owner: nil) as? AppointmentCellView ?? AppointmentCellView()
            if let appointment = TodayCalendar.shared.appointment(key: key, on: state.todayShownDay) {
                // In a bowl the row is the series' next occurrence: with its day, without the bowl's name, and with
                // how many of its entries are under it.
                let inBowl = state.page.projectID != nil
                let linked = inBowl ? indentedUnder(item) : nil
                cell.show(appointment, notes: library.notes, showsDay: inBowl, showsBowl: !inBowl, linked: linked,
                          slot: state.page == .today ? slots[item] : nil)
                cell.menuProvider = { [weak self] appointment in
                    AppointmentActions.menu(for: appointment, in: self?.view.window?.windowController as? MainWindowController)
                }
                cell.onRecord = { [weak self] appointment in
                    guard let controller = self?.view.window?.windowController as? MainWindowController else { return }
                    Capture.startRecording(for: appointment, state: controller.state, in: controller)
                }
            }
            return cell
        case .timelineGap:
            return table.makeView(withIdentifier: TimelineGapCellView.identifier, owner: nil) as? TimelineGapCellView ?? TimelineGapCellView()
        case .daySlot:
            return table.makeView(withIdentifier: DaySlotCellView.identifier, owner: nil) as? DaySlotCellView ?? DaySlotCellView()
        case .todayCardHead:
            let cell = table.makeView(withIdentifier: TodayCardHeadCellView.identifier, owner: nil) as? TodayCardHeadCellView ?? TodayCardHeadCellView()
            if let card = todayCard {
                cell.show(card)
                cell.onHide = { [weak self] in self?.hideTodayCard() }
            }
            return cell
        case .todayCardActions:
            let cell = table.makeView(withIdentifier: TodayCardActionsCellView.identifier, owner: nil) as? TodayCardActionsCellView ?? TodayCardActionsCellView()
            if let card = todayCard {
                cell.show(card)
                cell.onMain = { [weak self] in self?.moveTodayCard() }
                cell.otherMenu = { [weak self] in self?.todayCardDayMenu(card, anchor: cell) ?? NSMenu() }
            }
            return cell
        }
    }

    // MARK: Dropping a to-do on a day of the agenda (woday stage 5)

    /// A drag from this list began: with an open to-do in it, the agenda shows its empty days as places.
    private func beginDayDrag(_ rows: IndexSet) {
        guard !dayTargets.isEmpty, !showsEmptyDays else { return }
        let todos = rows.contains { row in
            guard case .note(let id)? = dataSource.itemIdentifier(forRow: row), let note = library.note(id) else { return false }
            return note.isTodo && !note.isDone
        }
        guard todos else { return }
        showsEmptyDays = true
        // After the drag has taken its picture of the rows.
        DispatchQueue.main.async { [weak self] in self?.reload() }
    }

    /// A drag that began elsewhere (the Inbox rail) is over: the agenda's empty days go again.
    func dragFromElsewhereEnded() {
        endDayDrag()
    }

    private func endDayDrag() {
        DayDropHint.hide()
        guard showsEmptyDays else { return }
        showsEmptyDays = false
        reload()
    }

    /// The block of the agenda a row is in (a row's gap above it: the block of the row before).
    private func daySection(row: Int, operation: NSTableView.DropOperation) -> ListSection? {
        let rows = table.numberOfRows
        guard rows > 0 else { return nil }
        let index = min(max(operation == .above ? row - 1 : row, 0), rows - 1)
        return section(atRow: index)
    }

    /// The section a row belongs to; a section's head row: the section under it.
    private func section(atRow row: Int) -> ListSection? {
        let snapshot = dataSource.snapshot()
        if let item = dataSource.itemIdentifier(forRow: row) { return snapshot.sectionIdentifier(containingItem: item) }
        if row + 1 < table.numberOfRows, let next = dataSource.itemIdentifier(forRow: row + 1) {
            return snapshot.sectionIdentifier(containingItem: next)
        }
        return nil
    }

    /// The first row of a block (its head is not a place to drop on).
    private func firstRow(of section: ListSection) -> Int? {
        guard let first = dataSource.snapshot().itemIdentifiers(inSection: section).first else { return nil }
        guard let row = dataSource.row(forItemIdentifier: first), row >= 0 else { return nil }
        return row
    }

    /// Notes dragged over the agenda: a block takes to-dos (`DayDrop`), its row under the pointer lights up; a note or
    /// a link is refused with "Only to-dos get a day". Elsewhere the list takes no notes (as before).
    private func validateDayDrop(_ info: NSDraggingInfo, row: Int, operation: NSTableView.DropOperation) -> NSDragOperation {
        let pasteboard = info.draggingPasteboard
        guard !dayTargets.isEmpty, pasteboard.availableType(from: [.porridgeNote]) != nil else { return [] }
        // A drag from elsewhere (another window): the empty days come too.
        if !showsEmptyDays, let ids = NotePasteboard.noteIDs(from: pasteboard),
           ids.contains(where: { library.note($0).map { $0.isTodo && !$0.isDone } ?? false }) {
            showsEmptyDays = true
            DispatchQueue.main.async { [weak self] in self?.reload() }
        }
        guard let section = daySection(row: row, operation: operation), let target = dayTargets[section.id] else {
            DayDropHint.hide()
            return []
        }
        let result = DayDropHint.evaluate(pasteboard, on: target, at: info.draggingLocation, in: view.window)
        guard !result.isEmpty else { return [] }
        let proposed = row < table.numberOfRows && operation == .on && dataSource.itemIdentifier(forRow: row) != nil
            && self.section(atRow: row) == section ? row : firstRow(of: section)
        if let proposed { table.setDropRow(proposed, dropOperation: .on) }
        return result
    }

    private func acceptDayDrop(_ info: NSDraggingInfo, row: Int) -> Bool {
        guard let section = daySection(row: row, operation: .on), let target = dayTargets[section.id] else { return false }
        let done = DayDropHint.perform(info.draggingPasteboard, on: target)
        endDayDrag()
        return done
    }

    /// The row of an agenda block ("Today", "No Date", a day "yyyy-MM-dd", "Later"), for the debug driver's drop.
    func debugRow(ofBlock name: String) -> Int? {
        for section in dataSource.snapshot().sectionIdentifiers {
            guard let target = dayTargets[section.id] else { continue }
            let matches = switch target {
            case .day(let key): key == name || section.id.hasSuffix("-agenda-" + name.lowercased())
            case .later: name.lowercased() == "later"
            case .noDate: ["nodate", "no date"].contains(name.lowercased())
            }
            if matches { return firstRow(of: section) }
        }
        return nil
    }

    /// As a drag of a to-do begins (the debug driver's `drag-begin`): the agenda's empty days stand.
    func debugBeginDayDrag() {
        showsEmptyDays = true
        reload()
    }

    /// The week strip in the head, for the debug driver.
    var dayStrip: DayStripView { header.dayStrip }
    /// The list's head (the debug driver opens Today's day picker through it).
    var headerView: ListHeaderView { header }

    // MARK: Today's card

    /// The card's to-dos to a day, all at once, with one undo toast ("Moved 2 to-dos to today"); nil: the main
    /// button's day (today, or tomorrow in the evening).
    func moveTodayCard(to key: String? = nil) {
        guard state.page == .today, let card = todayCard else { return NSSound.beep() }
        let now = TodayClock.now
        Undoable.moveDue(key ?? card.mainKey(now: now), card.notes, in: library.context, now: now)
    }

    /// "Hide": the card is put away until tomorrow, on this Mac.
    func hideTodayCard() {
        guard let card = todayCard else { return }
        TodaySettings.hide(card.kind, on: Todos.dueKey(TodayClock.now))
    }

    /// The days of "Pick a Day" ("Other Day"): Tomorrow, This Weekend, Next Week, Pick Date (a calendar by `anchor`).
    private func todayCardDayMenu(_ card: TodayPlan.Card, anchor: NSView?) -> NSMenu {
        let menu = NSMenu(title: card.otherTitle)
        for choice in card.otherChoices {
            menu.add(choice.title, symbol: choice.systemImage) { [weak self] in
                self?.moveTodayCard(to: Todos.dueKey(for: choice, now: TodayClock.now))
            }
        }
        let window = view.window
        menu.add(String(localized: "Pick Date"), symbol: "calendar") { [weak self] in
            DueDatePicker.present(for: card.notes, anchor: anchor, window: window) { key in self?.moveTodayCard(to: key) }
        }
        return menu
    }

    private static func minute(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 60) }

    /// Every few seconds: once the minute changed, Today (showing today) is built again, so appointments turn
    /// running or over.
    private func minutePassed() {
        guard state.page == .today, TodayDay.isToday(state.todayShownDay), Self.minute(TodayClock.now) != shownMinute else { return }
        reload()
    }

    /// How many entries are moved in under the appointment's row (a bowl's rows: those right after it).
    private func indentedUnder(_ item: ListItem) -> Int {
        let items = dataSource.snapshot().itemIdentifiers
        guard let index = items.firstIndex(of: item) else { return 0 }
        return items[(index + 1)...].prefix { next in
            if case .note(let id) = next { indented.contains(id) } else { false }
        }.count
    }

    private func syncSelection() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        // Chosen in the Inbox rail: the rail's row is lit, not this list's (the table clicked last wins).
        let chosenInRail = state.railSelection != nil && state.railSelection == state.selection
        // Each table lights the chosen entries it holds (in two columns an entry is in one of them).
        for table in allTables {
            let dataSource = source(for: table)
            var rows = IndexSet()
            for id in state.selection where !chosenInRail {
                if let row = dataSource.row(forItemIdentifier: .note(id)), row >= 0 { rows.insert(row) }
            }
            if table.selectedRowIndexes != rows {
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if let first = rows.first { table.scrollRowToVisible(first) }
            }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection, isApplying == 0, let table = notification.object as? NSTableView else { return }
        let dataSource = source(for: table)
        var ids: [UUID] = []
        for row in table.selectedRowIndexes {
            switch dataSource.itemIdentifier(forRow: row) {
            case .note(let id)?: ids.append(id)
            case .project(let id)?:
                // A bowl of the Bowls place or the archive opens.
                state.page = .project(id)
                return
            case .appointment?, .link?, .todayCardHead?, .todayCardActions?, .daySlot?, .timelineGap?, nil: break
            }
        }
        // Chosen here: the rail lets go of its rows.
        if state.railSelection != nil { state.railSelection = nil }
        // A new note that was not written in yet stays open until another one is chosen.
        if ids != state.selection { state.selection = ids }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        switch source(for: tableView).itemIdentifier(forRow: row) {
        case .note?, .project?: true
        // An appointment opens in the detail column on a click (`rowClicked`), its menu is at the end of its row; a
        // fixed row acts on a click.
        case .appointment?, .link?, .todayCardHead?, .todayCardActions?, .daySlot?, .timelineGap?, nil: false
        }
    }

    /// The notes the context menu or a command is about: the clicked row (with the selection when it is in it).
    var targetedNotes: [Note] { targetedNotes(in: activeTable) }

    private func targetedNotes(in table: NSTableView) -> [Note] {
        let dataSource = source(for: table)
        let clicked = table.clickedRow
        var rows = table.selectedRowIndexes
        if clicked >= 0, !rows.contains(clicked) { rows = [clicked] }
        return rows.compactMap { row in
            if case .note(let id)? = dataSource.itemIdentifier(forRow: row) { return library.note(id) }
            return nil
        }
    }

    func focusList() {
        view.window?.makeFirstResponder(table)
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let table = allTables.first { $0.menu === menu } ?? self.table
        let dataSource = source(for: table)
        let clicked = table.clickedRow
        if clicked >= 0, case .project(let id)? = dataSource.itemIdentifier(forRow: clicked), let project = library.project(id) {
            BucketActions.addItems(for: project, to: menu, state: state, window: view.window)
            return
        }
        if clicked >= 0, case .link(.smartFilter(let id))? = dataSource.itemIdentifier(forRow: clicked), let filter = SmartFilterStore.shared.filter(id) {
            let window = view.window
            let state = state
            menu.add(String(localized: "action.open", defaultValue: "Open", comment: "Verb: open the entry, file, bowl or recipe; not the state of a to-do"), symbol: "line.3.horizontal.decrease") { state.page = .smartFilter(id) }
            menu.add(String(localized: "Edit"), symbol: "slider.horizontal.3") { SmartFilterSheet.edit(filter, in: window) }
            menu.add(String(localized: "Rename"), symbol: "pencil") { SmartFilterSheet.rename(filter, in: window) }
            menu.addSeparator()
            menu.add(String(localized: "Delete Recipe"), symbol: "trash", isDestructive: true) { SmartFilterSheet.confirmDelete(filter, state: state, in: window) }
            return
        }
        // The head of today's card: Move All to Today (Tomorrow), Pick a Day ▸, Hide Until Tomorrow.
        if clicked >= 0, case .todayCardHead? = dataSource.itemIdentifier(forRow: clicked), let card = todayCard {
            let main = card.kind == .leftover ? String(localized: "Move All to Today") : String(localized: "Move All to Tomorrow")
            menu.add(main, symbol: "arrow.right") { [weak self] in self?.moveTodayCard() }
            let days = NSMenuItem(title: card.otherTitle, action: nil, keyEquivalent: "")
            days.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
            days.submenu = todayCardDayMenu(card, anchor: nil)
            menu.addItem(days)
            menu.addSeparator()
            menu.add(String(localized: "Hide Until Tomorrow"), symbol: "eye.slash") { [weak self] in self?.hideTodayCard() }
            return
        }
        if clicked >= 0, case .appointment(let key)? = dataSource.itemIdentifier(forRow: clicked),
           let appointment = TodayCalendar.shared.appointment(key: key, on: state.todayShownDay) {
            let built = AppointmentActions.menu(for: appointment, in: view.window?.windowController as? MainWindowController)
            for item in built.items {
                built.removeItem(item)
                menu.addItem(item)
            }
            return
        }
        let notes = targetedNotes(in: table)
        guard !notes.isEmpty else { return }
        NoteOperations.addItems(for: notes, to: menu, state: state, window: view.window)
    }

    // MARK: Triage

    /// Triage on or off; on, the list takes the keys and the first entry is chosen when none is.
    func toggleTriage() {
        guard state.page == .inbox else { return }
        state.isTriaging.toggle()
        guard state.isTriaging else { return }
        focusList()
        // Triage always works on an Inbox entry: a selection from elsewhere (an entry of a bowl, say)
        // gives way to the first one of the Inbox, so F / ⌫ act on what the bar shows.
        let ids = triageIDs
        if let current = state.selection.first, state.selection.count == 1, ids.contains(current) { return }
        if let first = ids.first { state.selection = [first] } else { state.selection = [] }
    }

    /// The entries of the Inbox in the order of the list.
    private var triageIDs: [UUID] {
        let snapshot = dataSource.snapshot()
        guard let section = snapshot.sectionIdentifiers.first(where: { $0.id == "inbox" }) else { return [] }
        return snapshot.itemIdentifiers(inSection: section).compactMap { item in
            if case .note(let id) = item { return id }
            return nil
        }
    }

    /// J/K, F, D, ⌫ and Esc while the Inbox is in triage. Returns whether the key was taken.
    private func handleTriageKey(_ event: NSEvent) -> Bool {
        guard state.isTriaging, state.page == .inbox else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard flags.isEmpty else { return false }
        if event.keyCode == 53 {
            state.isTriaging = false
            return true
        }
        // ⌫ / ⌦: the entry to Recently Deleted (with the one undo toast), then the next one.
        if event.keyCode == 51 || event.keyCode == 117 {
            triageDelete()
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j": step(1)
        case "k": step(-1)
        case "f": triageFile()
        case "d": triageDone()
        default: return false
        }
        return true
    }

    /// ← and → page Today a day back and on, ⌥← and ⌥→ a week, T goes back to today, ⌥⌘↩ is the main button of today's
    /// card (while the list has the keyboard).
    private func handleTodayKey(_ event: NSEvent, in current: NoteTableView) -> Bool {
        guard state.page == .today else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        // Two columns: Tab and ⇧Tab go to the next table (card, timeline, to-dos), ↑ ↓ move within one.
        if isSplit, event.keyCode == 48, flags.subtracting(.shift).isEmpty {
            let tables = allTables.filter { $0.numberOfRows > 0 && !($0.enclosingScrollView?.isHidden ?? true) }
                .sorted { a, b in a === cardPane.table ? true : b === cardPane.table ? false : a === self.table }
            guard let index = tables.firstIndex(where: { $0 === current }), tables.count > 1 else { return false }
            let next = tables[(index + (flags.contains(.shift) ? tables.count - 1 : 1)) % tables.count]
            view.window?.makeFirstResponder(next)
            return true
        }
        if flags == [.option, .command], event.keyCode == 36 || event.keyCode == 76 {
            moveTodayCard()
            return true
        }
        if flags == .option, event.keyCode == 123 || event.keyCode == 124 {
            state.stepToday(by: event.keyCode == 123 ? -7 : 7)
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 123: state.stepToday(by: -1)
        case 124: state.stepToday(by: 1)
        default:
            guard event.charactersIgnoringModifiers?.lowercased() == "t" else { return false }
            state.todayDay = nil
        }
        return true
    }

    private var triageNote: Note? {
        guard let id = state.selection.first, state.selection.count == 1, triageIDs.contains(id) else { return nil }
        return library.note(id)
    }

    private func step(_ delta: Int) {
        let ids = triageIDs
        guard !ids.isEmpty else { return NSSound.beep() }
        let index = state.selection.first.flatMap { ids.firstIndex(of: $0) }
        let next = index.map { min(max($0 + delta, 0), ids.count - 1) } ?? (delta > 0 ? 0 : ids.count - 1)
        state.selection = [ids[next]]
        if let row = dataSource.row(forItemIdentifier: .note(ids[next])), row >= 0 { table.scrollRowToVisible(row) }
    }

    /// The entry that is chosen once `id` has left the list: the one after it, or before it at the end.
    private func neighbor(of id: UUID) -> UUID? {
        let ids = triageIDs
        guard let index = ids.firstIndex(of: id) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }

    /// Where a menu for the chosen entry opens: under its title.
    private func popUp(_ menu: NSMenu, for note: Note) {
        guard let row = dataSource.row(forItemIdentifier: .note(note.id)), row >= 0 else { return }
        let rect = table.rect(ofRow: row)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX + 44, y: rect.minY + 30), in: table)
    }

    /// F: into the suggested bowl ("✦ Bowl" of the row) at once, else the bowls as in the context menu; the next
    /// entry is chosen once it was filed.
    private func triageFile() {
        guard let note = triageNote, !BowlSharing.shared.isReadOnly(note) else { return NSSound.beep() }
        let next = neighbor(of: note.id)
        if InboxTriage.file(note, bowls: library.activeProjects, in: library.context) {
            state.selection = next.map { [$0] } ?? []
            return
        }
        popUp(NoteOperations.bucketMenu(for: [note], window: view.window), for: note)
        DispatchQueue.main.async { [weak self] in
            guard let self, !note.isInInbox, self.state.selection == [note.id] else { return }
            self.state.selection = next.map { [$0] } ?? []
        }
    }

    /// ⌫: to Recently Deleted, then the next entry.
    private func triageDelete() {
        guard let note = triageNote, !BowlSharing.shared.isReadOnly(note) else { return NSSound.beep() }
        let next = neighbor(of: note.id)
        Undoable.trash([note], in: library.context)
        state.selection = next.map { [$0] } ?? []
    }

    /// D: a to-do done (it stays in the Inbox, ticked), then on to the next. Other entries have nothing to be done.
    private func triageDone() {
        guard let note = triageNote, note.isTodo, !note.isDone, !BowlSharing.shared.isReadOnly(note) else { return NSSound.beep() }
        Undoable.done([note], in: library.context)
        step(1)
    }

    /// A click on a fixed row (Open To-dos, a smart filter, Archive, Recently Deleted, New Bowl).
    @objc private func rowClicked(_ sender: Any?) {
        let table = sender as? NSTableView ?? self.table
        let dataSource = source(for: table)
        let row = table.clickedRow
        guard row >= 0 else { return }
        switch dataSource.itemIdentifier(forRow: row) {
        case .link(let link)?:
            open(link)
        case .appointment(let key)?:
            // An appointment opens in the detail column, as an entry does (read only; `AppointmentDetailViewController`).
            guard let appointment = TodayCalendar.shared.appointment(key: key, on: state.todayShownDay) else { return }
            state.selection = []
            state.openAppointment = appointment
        default:
            break
        }
    }

    func open(_ link: ListLink) {
        let controller = view.window?.windowController as? MainWindowController
        switch link {
        case .archive: state.page = .archive
        case .trash: state.page = .trash
        case .smartFilter(let id): state.page = .smartFilter(id)
        // A round of a repeating to-do: the to-do opens (it is open again, for its next round).
        case .logbookRound(let id, _): state.selection = [id]
        case .todayCardMore:
            todayOpened.wholeCard = true
            reload()
        case .showAllCaptured:
            todayOpened.allCaptured = true
            reload()
        case .newBowl: controller?.newBucket(nil)
        }
    }

    @objc private func openInNewWindow(_ sender: Any?) {
        let table = sender as? NSTableView ?? self.table
        let dataSource = source(for: table)
        guard table.clickedRow >= 0, case .note(let id)? = dataSource.itemIdentifier(forRow: table.clickedRow) else { return }
        NoteWindowController.open(id)
    }
}

/// A table of Today in two columns beside the list's own (direction 3): the card above, the to-dos column.
final class ListPane {
    let table = NoteTableView()
    let scroll = NSScrollView()
    var dataSource: NoteListDataSource!
    /// The width the card was measured at.
    var laidOutWidth: CGFloat = 0
}

/// The rows of the list, which also drag out as notes and take files, links and text dropped on the list.
final class NoteListDataSource: NSTableViewDiffableDataSource<ListSection, ListItem> {
    /// Notes dragged over a row (woday stage 5: a block of the agenda takes to-dos).
    var onValidateDrop: ((NSDraggingInfo, Int, NSTableView.DropOperation) -> NSDragOperation)?
    var onAcceptDrop: ((NSDraggingInfo, Int) -> Bool)?
    /// A drag of rows of this list begins or ends.
    var onDragBegan: ((IndexSet) -> Void)?
    var onDragEnded: (() -> Void)?

    @objc func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                         proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        MainActor.assumeIsolated { onValidateDrop?(info, row, dropOperation) ?? [] }
    }

    @objc func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        MainActor.assumeIsolated { onAcceptDrop?(info, row) ?? false }
    }

    @objc func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        MainActor.assumeIsolated { onDragBegan?(rowIndexes) }
    }

    @objc func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { onDragEnded?() }
    }

    @objc func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard case .note(let id)? = itemIdentifier(forRow: row) else { return nil }
        return MainActor.assumeIsolated {
            guard let note = Library.shared.note(id) else { return nil }
            return NotePasteboard.item(for: note)
        }
    }
    // Drops from other apps land on the column around it (`ImportDropView`).
}

/// The table of the list: ⌘V brings in what is on the clipboard, Delete moves the selection to Recently Deleted.
final class NoteTableView: NSTableView {
    var onIntake: ((NSPasteboard) -> Bool)?
    /// Keys taken before the table's own (the Inbox's triage).
    var onKey: ((NSEvent) -> Bool)?
    /// A drag over the table is over (dropped anywhere, or cancelled): the agenda's empty days go again.
    var onDragEnded: (() -> Void)?

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        DayDropHint.hide()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        onDragEnded?()
    }

    /// ⌘V on the list brings in what is on the clipboard: files, a picture, a link or text.
    @objc func paste(_ sender: Any?) {
        _ = onIntake?(.general)
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        // Delete moves the selected notes to Recently Deleted.
        if event.keyCode == 51 || event.keyCode == 117, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.command).isEmpty {
            NSApp.sendAction(#selector(MainWindowController.deleteNote(_:)), to: nil, from: self)
            return
        }
        super.keyDown(with: event)
    }
}

/// The header of a section: small and bold in the color of its kind.
private final class SectionHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("section")
    private let title = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .bold))
    /// Wraps (Today's "Allow Porridge in System Settings under Privacy & Security, …").
    private let footnote = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 0)
    private let count = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold), color: .secondaryLabelColor)

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        // A long title is cut at its end before the count; neither makes the row wider than its column (`ListRowParts`).
        title.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        count.setContentCompressionResistancePriority(.init(ListRowParts.countResistance), for: .horizontal)
        let stack = NSStackView.vertical([NSStackView.horizontal([title, count], spacing: 6), footnote], spacing: Space.xxs)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            footnote.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Space.s),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Space.xs),
        ])
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        #if DEBUG
        LayoutWatch.layout(self)
        #endif
        fitWrappingLabels([footnote])
    }

    func show(_ section: ListSection) {
        title.stringValue = section.title
        title.textColor = switch section.tint {
        case .sky: .brandSkyText
        case .navy: .brandNavy
        case .project: .brandProject
        case .link: .brandLinkText
        case .red: .brandDangerText
        case .task: .brandTaskText
        case .quiet: .secondaryLabelColor
        }
        title.isHidden = section.title.isEmpty
        count.stringValue = section.count.map { "\($0)" } ?? ""
        count.isHidden = section.count == nil
        footnote.stringValue = section.footnote ?? ""
        footnote.isHidden = section.footnote == nil
        setAccessibilityLabel(section.spoken ?? section.count.map { "\(section.title), \($0)" } ?? section.title)
    }
}

/// Group rows draw no selection and keep the page's background.
private final class GroupRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
}

/// A fixed row that leads somewhere: a symbol in its color, the name, a line about what is there, a count.
final class LinkCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("link")
    private let icon = KindIconView()
    private let name = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .medium))
    private let summary = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize), color: .secondaryLabelColor)
    private let count = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular), color: .secondaryLabelColor)
    private let chevron = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        chevron.image = .symbol("chevron.right", size: 10, weight: .bold)
        chevron.contentTintColor = .tertiaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.setContentCompressionResistancePriority(.init(ListRowParts.countResistance), for: .horizontal)
        let text = NSStackView.vertical([name, summary], spacing: 3)
        let row = NSStackView.horizontal([icon, text, NSView(), count, chevron], spacing: Space.m)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.m),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @MainActor
    func show(_ link: ListLink, library: Library) {
        let notes = library.notes
        var number = 0
        var detail: String?
        switch link {
        case .archive:
            number = HomeList.archivedProjects(library.projects).count
            detail = number == 0 ? String(localized: "Empty") : String(localized: "\(number) bowls")
            set(String(localized: "Archive", comment: "Noun: the place of the archived bowls"), symbol: "archivebox.fill", tint: .brandNavy)
        case .trash:
            number = notes.lazy.filter(\.isDeleted).count
            detail = number == 0 ? String(localized: "Empty")
                : [String(localized: "\(number) entries"), String(localized: "deleted after \(NoteStore.trashDays) days", comment: "Recently Deleted, after the number of entries")].joined(separator: " · ")
            set(String(localized: "Recently Deleted"), symbol: "trash.fill", tint: .systemRed)
        case .smartFilter(let id):
            let filter = SmartFilterStore.shared.filter(id)
            number = filter.map { SmartFilters.count($0.criteria, in: notes) } ?? 0
            let names = Dictionary(library.projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
            detail = filter.map { SmartFilters.summary(of: $0.criteria) { names[$0] } }
            set(filter?.name ?? String(localized: "Recipe", comment: "One saved filter of Recipes; Recipe stays English, like Bowl"), symbol: "line.3.horizontal.decrease", tint: .brandNavy)
        case .logbookRound(let id, let date):
            // The round done: the to-do's title, `repeat` with the time and its bowl (as a done to-do's row names it).
            let note = library.note(id)
            let time = date.formatted(date: .omitted, time: .shortened)
            let bowl = note?.projectIDs.lazy.compactMap { key in library.projects.first { Projects.key($0) == key }?.name }.first
            detail = String(localized: "Repeats · done at \(time)") + (bowl.map { " · " + $0 } ?? "")
            set(note?.displayTitle ?? String(localized: "To-do"), symbol: "repeat", tint: .brandTask)
        case .newBowl:
            detail = String(localized: "No bowls yet. A bowl holds everything about one topic.")
            set(String(localized: "New Bowl"), symbol: "folder.badge.plus", tint: .brandProject)
        case .todayCardMore(let left):
            set(String(localized: "And \(left) More"), symbol: "ellipsis", tint: .brandNavy)
        case .showAllCaptured(let total):
            set(String(localized: "Show All \(total)"), symbol: "ellipsis", tint: .brandNavy)
        }
        summary.stringValue = detail ?? ""
        summary.isHidden = detail == nil
        count.stringValue = number > 0 ? "\(number)" : ""
        count.isHidden = number == 0
        let isMore = switch link {
        case .logbookRound, .todayCardMore, .showAllCaptured: true
        default: false
        }
        chevron.isHidden = link == .newBowl || isMore
        setAccessibilityRole(.button)
        setAccessibilityLabel([name.stringValue, detail].compactMap { $0 }.joined(separator: ", "))
    }

    private func set(_ title: String, symbol: String, tint: NSColor) {
        name.stringValue = title
        icon.symbol = symbol
        icon.tint = tint
    }
}

/// A bowl in the Bowls place or the archive's list.
final class BucketCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("bucket")
    private let icon = KindIconView()
    private let name = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .medium))
    private let summary = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize), color: .secondaryLabelColor)

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.symbol = "folder.fill"
        icon.tint = .brandProject
        // A long name or summary (German, a bowl named at length) ends in "…" inside the row instead of running past it.
        for label in [name, summary] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let text = NSStackView.vertical([name, summary], spacing: 3)
        let row = NSStackView.horizontal([icon, text], spacing: Space.m, alignment: .top)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `appointments`: those filed into the bowl (`AppointmentLinks.appointmentCounts`); a bowl with some is not empty.
    func show(_ project: NoteFolder, notes: [Note], appointments: Int = 0) {
        name.stringValue = project.name
        let key = Projects.key(project)
        let count = notes.lazy.filter { !$0.isDeleted && $0.projectIDs.contains(key) }.count
        let entries = count == 0 ? nil : String(localized: "\(count) entries")
        let parts = [entries, BowlAppointments.phrase(appointments)].compactMap { $0 }
        summary.stringValue = parts.isEmpty ? String(localized: "Empty") : parts.joined(separator: " · ")
        icon.isPinned = project.isPinned
        setAccessibilityLabel(String(localized: "Bowl \(project.name), \(summary.stringValue)"))
    }
}

/// An empty day of the agenda while a to-do is dragged (woday stage 5): a dashed place under the day's head (its
/// section, "Tue 8 Dec"), as wide as the rows.
final class DaySlotCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("daySlot")
    private let place = DashedPlaceView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        place.translatesAutoresizingMaskIntoConstraints = false
        addSubview(place)
        NSLayoutConstraint.activate([
            place.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            place.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            place.topAnchor.constraint(equalTo: topAnchor, constant: Space.xs),
            place.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Space.xs),
            place.heightAnchor.constraint(equalToConstant: 30),
        ])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

}

/// The dashed place of an empty day.
private final class DashedPlaceView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        path.lineWidth = 1.5
        path.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.brandSky.withAlphaComponent(0.7).setStroke()
        path.stroke()
    }
}
