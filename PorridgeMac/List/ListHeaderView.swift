import AppKit

/// The head of the middle column: the list's name after a colored square, as in Things, and what narrows it
/// (the kinds of a bowl or the search, the tags of the search) or empties it (the trash).
final class ListHeaderView: NSView {
    var onFilter: ((KindFilter?) -> Void)?
    var onTag: ((String) -> Void)?
    var onRemoveTag: ((String) -> Void)?
    var onEmptyTrash: (() -> Void)?
    /// A click on the hint of the day (in Today's head).
    var onHint: ((DailyHint) -> Void)?
    /// The Inbox's triage switched on or off.
    var onTriage: (() -> Void)?
    /// Today: back to today.
    var onToday: (() -> Void)?
    /// The To-dos page's search field changed.
    var onTodoSearch: ((String) -> Void)?
    /// The To-dos page: its Logbook shown (true) or back to the open to-dos (false).
    var onLogbook: ((Bool) -> Void)?
    /// Today: a day of the week strip clicked.
    var onPickDay: ((Date) -> Void)? {
        get { strip.onPick }
        set { strip.onPick = newValue }
    }
    /// Today: the dots and rings of the strip's days (`DayStrip.marks`).
    var stripMarks: (([Date]) -> [DayStrip.Day])? {
        get { strip.marks }
        set { strip.marks = newValue }
    }
    /// Today: the strip's dots again, once the calendar's window came in (read in the background).
    func reloadStripMarks() {
        strip.reloadMarks()
    }

    /// Today: a chip of the sentence of the day clicked.
    var onSentenceChip: ((TodaySentence.Target) -> Void)? {
        get { sentence.onChip }
        set { sentence.onChip = newValue }
    }

    private let icon = NSImageView()
    private let iconBox = NSView()
    private let title = NSTextField.label(font: .systemFont(ofSize: 17, weight: .bold))
    /// Today's date under its title.
    private let dateLine = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize + 1), color: .secondaryLabelColor)
    private let filters = NSStackView()
    /// The Logbook's search (title and subtasks of the done to-dos, `TodoSearch`); the open to-dos have none since
    /// 2026-11-29 (owner). One field kept across reloads, so typing keeps its focus while the list follows.
    private let todoSearch = NSSearchField()
    private let tags = NSStackView()
    private let trailing = NSStackView()
    /// Today's day picker and "Today" in one compact control (owner, 2026-11-29: a date picker in place of ‹ ›): the
    /// calendar opens `TodayDayPickerController` in a popover, "Today" goes back to today. One control, as before: three
    /// separate push buttons and the Weekly Review beside them left the title only "T…" at the list's usual width.
    private let dayStepper = NSSegmentedControl()
    private var dayPopover: NSPopover?
    /// The day Today shows, for the picker.
    private var shownDay = Date()
    /// The second row: Today's date, and the buttons that would crowd the title (Weekly Review, Delete All…, Save as
    /// Smart Filter…), so a place's name stays readable at every width of the list column.
    private let secondRow = NSStackView()
    private let secondTrailing = NSStackView()
    private var iconTint: NSColor = .brandSky
    private let hintRow = DailyHintRow()
    /// Today's week (`DayStripView`) and the sentence of the day (`TodaySentenceView`), under the date.
    private let strip = DayStripView()
    /// The strip, for the debug driver's drops on a day (woday stage 5).
    var dayStrip: DayStripView { strip }
    private let sentence = TodaySentenceView()
    /// The one-time "What's New" card (`WhatsNew`), in Today's head on today.
    private let whatsNew = WhatsNewPanel()
    /// The keys of the Inbox's triage, while it is on.
    private let triageKeys = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
    /// The row with the square, the title and the buttons: the head proper. What follows below it (date, segment,
    /// hint, filters, tags) are bars; the list's empty message centers from here on, so it stands at the same place
    /// on every page.
    private var titleRow = NSStackView()
    var titleRowBottomAnchor: NSLayoutYAxisAnchor { titleRow.bottomAnchor }

    init() {
        super.init(frame: .zero)
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 6
        iconBox.layer?.cornerCurve = .continuous
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(icon)
        title.setAccessibilityRole(.staticText)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filters.orientation = .horizontal
        filters.spacing = 6
        tags.orientation = .horizontal
        tags.spacing = 6
        trailing.orientation = .horizontal
        trailing.spacing = 6
        secondTrailing.orientation = .horizontal
        secondTrailing.spacing = 6
        dateLine.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        secondRow.orientation = .horizontal
        secondRow.spacing = 8
        secondRow.alignment = .centerY
        secondRow.translatesAutoresizingMaskIntoConstraints = false
        [dateLine, NSView(), secondTrailing].forEach(secondRow.addArrangedSubview)
        dayStepper.segmentStyle = .rounded
        dayStepper.trackingMode = .momentary
        dayStepper.controlSize = .small
        dayStepper.segmentCount = 2
        dayStepper.setImage(.symbol("calendar", size: 12, weight: .semibold, label: String(localized: "Choose Day")), forSegment: 0)
        dayStepper.setLabel(String(localized: "Today"), forSegment: 1)
        dayStepper.setToolTip(String(localized: "Choose Day (← and → page a day)"), forSegment: 0)
        dayStepper.setToolTip("\(String(localized: "Go to Today")) (T)", forSegment: 1)
        dayStepper.target = self
        dayStepper.action = #selector(dayStepped)
        dayStepper.setContentCompressionResistancePriority(.required, for: .horizontal)
        dayStepper.setAccessibilityIdentifier("TodayDayStepper")
        dayStepper.setAccessibilityLabel(String(localized: "Day"))
        titleRow = NSStackView.horizontal([iconBox, title, NSView(), trailing], spacing: 8)
        triageKeys.stringValue = String(localized: "J / K  Next, Previous   ·   F  File   ·   D  Done   ·   ⌫  Delete   ·   Esc  End")
        triageKeys.lineBreakMode = .byTruncatingTail
        triageKeys.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        triageKeys.isHidden = true
        dateLine.isHidden = true
        todoSearch.placeholderString = String(localized: "Search To-dos")
        todoSearch.controlSize = .regular
        todoSearch.sendsSearchStringImmediately = true
        todoSearch.target = self
        todoSearch.action = #selector(todoSearchChanged(_:))
        todoSearch.setAccessibilityIdentifier("TodosSearchField")
        todoSearch.isHidden = true
        strip.isHidden = true
        let stack = NSStackView.vertical([titleRow, secondRow, strip, sentence, whatsNew, hintRow, triageKeys, todoSearch, filters, tags], spacing: 10)
        stack.setCustomSpacing(2, after: titleRow)
        stack.setCustomSpacing(6, after: secondRow)
        stack.setCustomSpacing(4, after: strip)
        hintRow.onOpen = { [weak self] hint in self?.onHint?(hint) }
        addSubview(stack)
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 22),
            iconBox.heightAnchor.constraint(equalToConstant: 22),
            icon.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            titleRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            secondRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hintRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            strip.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sentence.widthAnchor.constraint(equalTo: stack.widthAnchor),
            whatsNew.widthAnchor.constraint(equalTo: stack.widthAnchor),
            todoSearch.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        iconBox.layer?.backgroundColor = iconTint.resolved(for: self)
    }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        iconBox.layer?.backgroundColor = iconTint.resolved(for: self)
    }

    @MainActor
    /// `appointmentCount`: a bowl's appointments, rows of All and counted in it.
    /// `hidesOverdueHint`: the hint about late to-dos gives way while Today's card "From Yesterday" shows them.
    /// `sentence`: Today's sentence of the day (`TodaySentence`), nil for none.
    func show(page: SidebarPage, library: Library, state: WindowState, kindCounts: [KindFilter: Int], appointmentCount: Int = 0,
              hidesOverdueHint: Bool = false, sentence: TodaySentence? = nil) {
        let (name, symbol, tint): (String, String, NSColor) = switch page {
        case .today: (TodayDay.title(state.todayShownDay), "calendar", .brandNavy)
        case .inbox: ("Inbox", "tray.fill", .brandSky)
        case .bowls: ("Bowls", Places.bowlsSymbol, .brandProject)
        // A place of its own (owner revision 13), the to-do's symbol in its green; its Logbook in the same place.
        case .todos: state.showsLogbook ? ("Logbook", "book.closed.fill", .brandTask) : ("To-dos", "checklist", .brandTask)
        case .chat: ("Chat", "bubble.left.and.bubble.right.fill", .brandNavy)
        case .project(let id): (library.project(id)?.name ?? "Bowl", "folder.fill", .brandProject)
        case .smartFilter(let id): (SmartFilterStore.shared.filter(id)?.name ?? String(localized: "Smart Filter"), "line.3.horizontal.decrease", .brandNavy)
        case .archive: ("Archive", "archivebox.fill", .brandNavy)
        case .trash: ("Recently Deleted", "trash.fill", .systemRed)
        case .search: ("Search", "magnifyingglass", .brandNavy)
        }
        title.stringValue = name
        // To-dos and Logbook are short and always read whole, at the narrowest list too (its buttons are symbols only,
        // its search a row of its own); a bowl's or a filter's long name still gives way to the buttons.
        title.setContentCompressionResistancePriority(page == .todos ? .defaultHigh + 1 : .defaultLow, for: .horizontal)
        title.setAccessibilityLabel(page == .today ? TodayDay.fullDate(state.todayShownDay) : name)
        icon.image = .symbol(symbol, size: 11, weight: .bold)
        icon.contentTintColor = tint.onFill
        iconTint = tint
        iconBox.layer?.backgroundColor = tint.resolved(for: self)

        trailing.arrangedSubviews.forEach { $0.removeFromSuperview() }
        secondTrailing.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Today: the day before and after (also ← and → in the list), and back to today from another day.
        if page == .today {
            dayStepper.setEnabled(state.todayDay != nil, forSegment: 1)
            shownDay = state.todayShownDay
            trailing.addArrangedSubview(dayStepper)
            // The Weekly Review (owner revision 9; before, a row of the Inbox's top card), also View › Weekly Review;
            // beside the date, so the title keeps its room.
            let review = ActionButton(title: "", symbol: "calendar.badge.checkmark") { [weak self] in
                (self?.window?.windowController as? MainWindowController)?.showWeeklyReview(nil)
            }
            review.controlSize = .small
            review.bezelStyle = .push
            review.toolTip = String(localized: "Weekly Review")
            review.setAccessibilityLabel(String(localized: "Weekly Review"))
            review.setAccessibilityIdentifier("TodayWeeklyReview")
            secondTrailing.addArrangedSubview(review)
        }
        dateLine.stringValue = page == .today ? TodayDay.fullDate(state.todayShownDay) : ""
        dateLine.isHidden = page != .today
        // Today: the week of the day shown, and the sentence of the day under it (E9: the hint stays below it).
        strip.isHidden = page != .today
        if page == .today { strip.show(shown: state.todayShownDay, now: TodayClock.now) }
        self.sentence.show(page == .today ? sentence : nil)
        // The Bowls place: the one order of the bowls (Settings › General › Sort Bowls By, also the iPhone's).
        if page == .bowls {
            let sort = NSPopUpButton(frame: .zero, pullsDown: false)
            sort.controlSize = .small
            sort.bezelStyle = .push
            for order in HomeList.BowlOrder.allCases { sort.addItem(withTitle: order.title) }
            sort.selectItem(at: HomeList.BowlOrder.allCases.firstIndex(of: HomeList.bowlOrder) ?? 0)
            sort.target = self
            sort.action = #selector(sortChanged(_:))
            sort.toolTip = String(localized: "Sort Bowls By")
            sort.setAccessibilityLabel(String(localized: "Sort Bowls By"))
            sort.setAccessibilityIdentifier("BowlSort")
            trailing.addArrangedSubview(sort)
        }
        // To-dos: the Logbook of the done ones (owner, 2026-11-28), and back from it; the search of the open ones.
        if page == .todos {
            let showsLogbook = state.showsLogbook
            // A symbol beside the title, as the bowl's ⋯ and Today's Weekly Review: the words left the title "To…".
            let button = ActionButton(title: "", symbol: showsLogbook ? "chevron.backward" : "book.closed") { [weak self] in
                self?.onLogbook?(!showsLogbook)
            }
            button.controlSize = .small
            button.bezelStyle = .push
            button.toolTip = showsLogbook ? String(localized: "Back to the open to-dos") : String(localized: "Logbook: the done to-dos, newest first")
            button.setAccessibilityLabel(showsLogbook ? String(localized: "To-dos") : String(localized: "Logbook"))
            button.setAccessibilityIdentifier(showsLogbook ? "LogbookBack" : "TodosLogbook")
            trailing.addArrangedSubview(button)
            // Group By and Sort By of the open to-dos (on this device, as the iPhone's menu in the bar).
            if !showsLogbook { trailing.addArrangedSubview(todoSortMenu(bowls: library.projects)) }
        }
        // Only the Logbook has the field (owner, 2026-11-29: the open to-dos have no search of their own; a switch
        // between them empties it, `WindowState`).
        let showsTodoSearch = page == .todos && state.showsLogbook
        todoSearch.isHidden = !showsTodoSearch
        if todoSearch.stringValue != state.todoSearchText, todoSearch.currentEditor() == nil || !showsTodoSearch {
            todoSearch.stringValue = state.todoSearchText
        }
        // No segment (owner revision 13: To-dos is a sidebar row of its own); the Inbox has its triage.
        if page == .inbox {
            let waiting = Inbox.notes(library.notes).count
            let triage = ActionButton(title: state.isTriaging ? String(localized: "End Triage") : String(localized: "Triage"), symbol: "keyboard") { [weak self] in self?.onTriage?() }
            triage.controlSize = .small
            triage.bezelStyle = .push
            triage.toolTip = String(localized: "Go through the Inbox with the keyboard")
            triage.setAccessibilityIdentifier("InboxTriage")
            triage.isEnabled = waiting > 0 || state.isTriaging
            trailing.addArrangedSubview(triage)
        }
        triageKeys.isHidden = !(page == .inbox && state.isTriaging)
        // The hint of the day: in Today's head, on today.
        var hint = page == .today && state.todayDay == nil ? DailyHints.shared.current : nil
        if hidesOverdueHint, hint?.kind == .overdue { hint = nil }
        hintRow.show(hint)
        whatsNew.isHidden = !(page == .today && state.todayDay == nil && WhatsNew.shows())
        if page == .trash, library.notes.contains(where: \.isDeleted) {
            let button = NSButton(title: "Delete All…", target: self, action: #selector(emptyTrash))
            button.controlSize = .small
            button.bezelStyle = .push
            button.hasDestructiveAction = true
            secondTrailing.addArrangedSubview(button)
        }
        // A smart filter: what it asks for, and its editor.
        if case .smartFilter(let id) = page, let filter = SmartFilterStore.shared.filter(id) {
            let names = Dictionary(library.projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
            title.toolTip = SmartFilters.summary(of: filter.criteria) { names[$0] }
            let button = ActionButton(title: String(localized: "Edit…"), symbol: "slider.horizontal.3") { [weak self] in
                SmartFilterSheet.edit(filter, in: self?.window)
            }
            button.controlSize = .small
            button.bezelStyle = .push
            button.toolTip = String(localized: "Edit Smart Filter")
            trailing.addArrangedSubview(button)
        } else {
            title.toolTip = page == .today ? TodayDay.fullDate(state.todayShownDay) : nil
        }
        // What was searched for, kept as a smart filter.
        if page == .search, state.hasSearch {
            let button = ActionButton(title: String(localized: "Save as Smart Filter…"), symbol: "line.3.horizontal.decrease.circle") { [weak self] in
                let kind: SmartFilterKind? = switch state.kindFilter {
                case .todos?: .openTodos
                case .meetings?: .meetings
                case .notes?: .notes
                case .links?: .links
                case .images?: .images
                case .files?: .files
                case nil: nil
                }
                let criteria = SmartFilterCriteria.fromSearch(text: state.searchText, tags: state.searchTags, kind: kind)
                SmartFilterSheet.create(criteria, in: self?.window) { state.page = .smartFilter($0.id) }
            }
            button.controlSize = .small
            button.bezelStyle = .push
            button.setAccessibilityIdentifier("SaveAsSmartFilter")
            secondTrailing.addArrangedSubview(button)
        }
        // A bowl: share it (with iCloud sync on), or who it is shared with; a click shows the people.
        if case .project(let id) = page, BowlSharing.isAvailable, let project = library.project(id) {
            let info = BowlSharing.shared.info(for: id)
            let button = ActionButton(
                title: info?.summary ?? String(localized: "Share…"), symbol: info == nil ? "person.crop.circle.badge.plus" : "person.2.fill"
            ) { [weak self] in
                if info == nil {
                    BowlShareMac.shared.share(project, in: self?.window)
                } else {
                    BowlShareMac.shared.manage(project, in: self?.window)
                }
            }
            button.controlSize = .small
            button.bezelStyle = .push
            button.isEnabled = !BowlSharing.shared.preparing.contains(id)
            button.toolTip = info == nil ? String(localized: "Share Bowl") : String(localized: "Manage Sharing")
            if BowlSharing.shared.isReadOnly(id), info != nil { button.setHandler { [weak self] in BowlShareMac.shared.manage(project, in: self?.window) } }
            trailing.addArrangedSubview(button)
        }
        // A bowl: its ⋯ menu, the same as the sidebar row's.
        if case .project(let id) = page, let project = library.project(id) {
            let more = ActionButton(title: "", symbol: "ellipsis.circle") {}
            more.controlSize = .small
            more.bezelStyle = .push
            more.toolTip = String(localized: "Bowl")
            more.setAccessibilityLabel(String(localized: "Bowl"))
            more.setAccessibilityIdentifier("BowlMenu")
            more.setHandler { [weak self, weak more] in
                guard let self, let more else { return }
                let menu = NSMenu()
                BucketActions.addItems(for: project, to: menu, state: state, window: self.window, opens: false)
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.height + 4), in: more)
            }
            trailing.addArrangedSubview(more)
        }

        // The kinds: of a bowl only those it holds (the one chosen stays while it is); all of them in the search.
        filters.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var kinds: [KindFilter] = []
        switch page {
        case .project:
            kinds = KindFilter.allCases.filter { (kindCounts[$0] ?? 0) > 0 || state.kindFilter == $0 }
            if kinds.count > 1 || state.kindFilter != nil {
                let total = kindCounts.values.reduce(0, +) + appointmentCount
                filters.addArrangedSubview(filterPill(title: "All", count: total, kind: nil, isOn: state.kindFilter == nil, tint: .brandProject))
                for kind in kinds {
                    filters.addArrangedSubview(filterPill(title: kind.title, count: kindCounts[kind] ?? 0, kind: kind, isOn: state.kindFilter == kind, tint: .brandProject))
                }
            }
        case .search:
            for kind in KindFilter.allCases {
                filters.addArrangedSubview(filterPill(title: kind == .todos ? "Open To-dos" : kind.title, count: nil, kind: kind, isOn: state.kindFilter == kind, tint: .brandNavy))
            }
        default:
            break
        }
        filters.isHidden = filters.arrangedSubviews.isEmpty

        // The search's tags: those chosen (a click removes one), and a menu of the others.
        tags.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // To-dos: what Show narrows it to, as a chip under the search field; a click shows every bowl again.
        if page == .todos, !state.showsLogbook {
            let show = TodoBowlFilter.current.resolved(among: library.projects)
            if let name = show.name(among: library.projects) {
                let pill = PillButton(title: name, symbol: "xmark", tint: show == .inbox ? .brandSky : .brandProject, target: self, action: #selector(clearTodoShow))
                pill.toolTip = String(localized: "Show the to-dos of every bowl")
                pill.setAccessibilityLabel(String(localized: "Showing \(name)"))
                pill.setAccessibilityHelp(String(localized: "Shows the to-dos of every bowl"))
                pill.setAccessibilityIdentifier("TodosShowChip")
                tags.addArrangedSubview(pill)
            }
        }
        if page == .search {
            for tag in state.searchTags {
                let pill = PillButton(title: "#\(tag)", symbol: "xmark", tint: .brandSky, target: self, action: #selector(removeTag(_:)))
                pill.identifier = .init(tag)
                pill.setAccessibilityLabel("Remove #\(tag)")
                tags.addArrangedSubview(pill)
            }
            let chosen = Set(state.searchTags.map { $0.lowercased() })
            let open = NoteListContent.tagCounts(library.notes).filter { !chosen.contains($0.key) }
            if !open.isEmpty {
                let popup = NSPopUpButton(frame: .zero, pullsDown: true)
                popup.controlSize = .small
                popup.bezelStyle = .push
                popup.addItem(withTitle: "Tags")
                for tag in open {
                    let item = popup.menu?.addItem(withTitle: "#\(tag.name)  (\(tag.count))", action: #selector(pickTag(_:)), keyEquivalent: "")
                    item?.representedObject = tag.name
                    item?.target = self
                }
                popup.setAccessibilityLabel("Add Tag to Search")
                tags.addArrangedSubview(popup)
            }
        }
        tags.isHidden = tags.arrangedSubviews.isEmpty
        secondRow.isHidden = dateLine.isHidden && secondTrailing.arrangedSubviews.isEmpty
    }

    private func filterPill(title: String, count: Int?, kind: KindFilter?, isOn: Bool, tint: NSColor) -> PillButton {
        // The count only where there is one (owner revision 9: no "0" on a chip).
        let text = count.map { Places.countedTitle(title, $0, gap: "  ") } ?? title
        let pill = PillButton(title: text, tint: tint, target: self, action: #selector(filterChosen(_:)))
        pill.isFilled = isOn
        pill.identifier = .init(kind?.rawValue ?? "all")
        pill.setAccessibilityLabel(title)
        pill.setAccessibilityValue(isOn ? "Selected" : "")
        return pill
    }

    @objc private func filterChosen(_ sender: NSButton) {
        let kind = KindFilter(rawValue: sender.identifier?.rawValue ?? "")
        // In the search a second click on the chosen kind lets go of it.
        if let kind, (sender as? PillButton)?.isFilled == true, (sender as? PillButton)?.tint == .brandNavy {
            onFilter?(nil)
        } else {
            onFilter?(kind)
        }
    }

    @objc private func pickTag(_ sender: NSMenuItem) {
        if let tag = sender.representedObject as? String { onTag?(tag) }
    }

    @objc private func removeTag(_ sender: NSButton) {
        if let tag = sender.identifier?.rawValue { onRemoveTag?(tag) }
    }

    @objc private func dayStepped() {
        switch dayStepper.selectedSegment {
        case 0: showDayPicker()
        case 1: onToday?()
        default: break
        }
    }

    /// A press on Today: the strip shows the week of the day shown again (`WindowState.returnToToday`).
    func showShownWeek() { strip.showShownWeek() }

    /// The calendar of the day picker in a popover under the control: a day clicked shows it (and its week in the
    /// strip), "Today" goes back to today.
    func showDayPicker() {
        guard dayPopover?.isShown != true else { return }
        let picker = TodayDayPickerController(day: shownDay)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = picker
        picker.onPick = { [weak self, weak popover] day in
            popover?.close()
            if let day { self?.onPickDay?(day) } else { self?.onToday?() }
        }
        dayPopover = popover
        popover.show(relativeTo: dayStepper.bounds, of: dayStepper, preferredEdge: .maxY)
    }

    /// The open day picker, for the debug driver.
    var dayPicker: TodayDayPickerController? { dayPopover?.isShown == true ? dayPopover?.contentViewController as? TodayDayPickerController : nil }

    /// "Group By" (Due Date, Bowl, Priority), "Sort By" (Due Date, Priority, Title, Date Created) and "Show" (All Bowls,
    /// Inbox Only, the pinned bowls, Other Bowl ▸ the rest; never an archived one; woday stage 4), the current ones
    /// ticked; a choice is kept on this device and the list is built again.
    private func todoSortMenu(bowls: [NoteFolder]) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: true)
        popup.controlSize = .small
        popup.bezelStyle = .push
        let menu = NSMenu()
        let face = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        face.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: String(localized: "Group and Sort"))
        menu.addItem(face)
        menu.addItem(.sectionHeader(title: String(localized: "Group By")))
        for grouping in TodoGrouping.allCases {
            let item = menu.add(grouping.title) {
                TodoGrouping.current = grouping
                Library.shared.setNeedsReload()
            }
            item.state = grouping == TodoGrouping.current ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Sort By")))
        for sorting in TodoSorting.allCases {
            let item = menu.add(sorting.title) {
                TodoSorting.current = sorting
                Library.shared.setNeedsReload()
            }
            item.state = sorting == TodoSorting.current ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Show")))
        let current = TodoBowlFilter.current.resolved(among: bowls)
        func choice(_ title: String, _ filter: TodoBowlFilter, in menu: NSMenu) {
            let item = menu.add(title) {
                TodoBowlFilter.current = filter
                Library.shared.setNeedsReload()
            }
            item.state = filter == current ? .on : .off
        }
        choice(String(localized: "All Bowls"), .all, in: menu)
        choice(String(localized: "Inbox Only"), .inbox, in: menu)
        let offered = TodoBowlFilter.offered(bowls)
        for bowl in offered.pinned { choice(bowl.name, .bowl(Projects.key(bowl)), in: menu) }
        if !offered.others.isEmpty {
            let others = NSMenu()
            for bowl in offered.others { choice(bowl.name, .bowl(Projects.key(bowl)), in: others) }
            let item = NSMenuItem(title: offered.pinned.isEmpty ? String(localized: "Bowl") : String(localized: "Other Bowl"), action: nil, keyEquivalent: "")
            item.submenu = others
            // The bowl chosen is among them: the submenu says so.
            if case .bowl(let key) = current, offered.others.contains(where: { Projects.key($0) == key }) { item.state = .mixed }
            menu.addItem(item)
        }
        popup.menu = menu
        popup.toolTip = String(localized: "Group and Sort")
        popup.setAccessibilityLabel(String(localized: "Group and Sort"))
        popup.setAccessibilityIdentifier("TodosSort")
        return popup
    }

    @objc private func clearTodoShow() {
        TodoBowlFilter.current = .all
        Library.shared.setNeedsReload()
    }

    @objc private func sortChanged(_ sender: NSPopUpButton) {
        let orders = HomeList.BowlOrder.allCases
        guard orders.indices.contains(sender.indexOfSelectedItem) else { return }
        UserDefaults.standard.set(orders[sender.indexOfSelectedItem].rawValue, forKey: HomeList.bowlOrderKey)
        Library.shared.setNeedsReload()
    }

    @objc private func todoSearchChanged(_ sender: NSSearchField) {
        onTodoSearch?(sender.stringValue)
    }

    @objc private func emptyTrash() {
        onEmptyTrash?()
    }
}

/// The one-time "What's New" card in Today's head: what moved with the three places, in the Mac's words. "Got It"
/// or the cross puts it away for good (on this Mac).
private final class WhatsNewPanel: NSView {
    private var labels: [NSTextField] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        let heading = NSTextField.label(WhatsNew.title, font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold), color: .brandNavy)
        let close = ActionButton(title: "", symbol: "xmark") { [weak self] in self?.dismiss() }
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.toolTip = String(localized: "Close What’s New")
        close.setAccessibilityLabel(String(localized: "Close What’s New"))
        let head = NSStackView.horizontal([NSImageView(image: .symbol("sparkles", size: 13, weight: .semibold)), heading, NSView(), close], spacing: 6)
        var rows: [NSView] = [head]
        for item in WhatsNew.items(mac: true) {
            let icon = NSImageView(image: .symbol(item.symbol, size: 12, weight: .semibold))
            icon.contentTintColor = .brandSkyText
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            let text = NSTextField(wrappingLabelWithString: "")
            let line = NSMutableAttributedString(string: item.title + "  ", attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold), .foregroundColor: NSColor.labelColor])
            line.append(NSAttributedString(string: item.text, attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1), .foregroundColor: NSColor.secondaryLabelColor]))
            text.attributedStringValue = line
            text.isSelectable = false
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            labels.append(text)
            let row = NSStackView.horizontal([icon, text], spacing: 8)
            row.alignment = .top
            rows.append(row)
        }
        let done = ActionButton(title: String(localized: "Got It")) { [weak self] in self?.dismiss() }
        done.controlSize = .small
        done.bezelStyle = .push
        done.setAccessibilityIdentifier("WhatsNewDone")
        rows.append(done)
        let stack = NSStackView.vertical(rows, spacing: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            head.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(WhatsNew.title)
        setAccessibilityIdentifier("WhatsNew")
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.brandSky.withAlphaComponent(0.1).resolved(for: self)
    }

    /// The lines wrap at the width the list column gives.
    override func layout() {
        let width = max(bounds.width - 10 - 8 - 18 - 8, 120)
        var changed = false
        for label in labels where label.preferredMaxLayoutWidth != width {
            label.preferredMaxLayoutWidth = width
            changed = true
        }
        super.layout()
        if changed { invalidateIntrinsicContentSize(); needsLayout = true }
    }

    private func dismiss() {
        WhatsNew.dismiss()
        isHidden = true
    }
}

/// The hint of the day in the Inbox's head: one quiet line; a click opens what it is about, the cross closes it.
private final class DailyHintRow: NSView {
    var onOpen: ((DailyHint) -> Void)?
    private var hint: DailyHint?
    private let icon = NSImageView()
    private lazy var text = ActionButton(title: "") { [weak self] in
        guard let self, let hint = self.hint else { return }
        self.onOpen?(hint)
    }
    private lazy var close = ActionButton(title: "", symbol: "xmark") { DailyHints.shared.close() }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        icon.contentTintColor = .brandSkyText
        text.isBordered = false
        text.alignment = .left
        text.lineBreakMode = .byTruncatingTail
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.toolTip = String(localized: "Close Hint")
        close.setAccessibilityLabel(String(localized: "Close Hint"))
        let row = NSStackView.horizontal([icon, text, NSView(), close], spacing: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.brandSky.withAlphaComponent(0.14).resolved(for: self)
    }

    func show(_ hint: DailyHint?) {
        self.hint = hint
        isHidden = hint == nil
        guard let hint else { return }
        icon.image = .symbol(hint.systemImage, size: 12, weight: .semibold)
        text.title = hint.message
        text.setAccessibilityLabel(hint.message)
        needsDisplay = true
    }
}
