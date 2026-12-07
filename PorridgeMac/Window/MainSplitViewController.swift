import AppKit

/// Sidebar, list, detail and the inspector. The list column shows the notes of the page, or the chats on the chat
/// page; the detail shows the open note or chat; the inspector has three modes, Details (of the selection), Record
/// (Record Meeting: today's appointments, then the running recording) and Inbox (the Inbox rail, woday stage 6).
///
/// Sidebar and inspector share the room (`SideRoom`): below `sharedWidth` both do not fit next to list and detail, so
/// opening one closes the other (the last opened wins). Below `railWidth` the rail folds away and comes back when
/// the window is wide enough again. A running recording goes on when the inspector closes.
final class MainSplitViewController: NSSplitViewController {
    let state: WindowState
    let sidebar: SidebarViewController
    let content: ContentColumnViewController
    let detail: DetailViewController
    let inspector: InspectorController
    private var sidebarItem: NSSplitViewItem!
    private var inspectorItem: NSSplitViewItem!
    /// The inspector was opened only to record: it closes again when the recording (or the picker) ends.
    private var openedForRecord = false
    /// The mode Record came from: it goes back to it when Record Meeting ends (the rail stays the rail).
    private var modeBeforeRecord = InspectorController.Mode.details
    private var lastOpened = SideRoom.Side.inspector
    /// The rail folded away by the window's width (`SideRoom`), to come back when there is room.
    private var railParked = false
    private var observers: [Observing] = []
    private var didSetUpInspector = false

    /// Below this window width sidebar and inspector are not open together.
    static let sharedWidth = CGFloat(SideRoom.sharedWidth)
    private static let inspectorSeenKey = "inspectorFirstLaunchDone"

    init(state: WindowState) {
        self.state = state
        sidebar = SidebarViewController(state: state)
        content = ContentColumnViewController(state: state)
        detail = DetailViewController(state: state)
        inspector = InspectorController(state: state)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        // Wide enough for "Recently Deleted" with its count.
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 320
        sidebarItem.canCollapse = true
        let listItem = NSSplitViewItem(contentListWithViewController: content)
        listItem.minimumThickness = 260
        // Wide enough for Today in two columns (direction 3, from `NoteListViewController.columnsWidth`, 620 pt).
        listItem.maximumThickness = 760
        listItem.preferredThicknessFraction = 0.3
        let detailItem = NSSplitViewItem(viewController: detail)
        detailItem.minimumThickness = 340
        addSplitViewItem(sidebarItem)
        addSplitViewItem(listItem)
        addSplitViewItem(detailItem)
        let inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 260
        inspectorItem.maximumThickness = 400
        inspectorItem.canCollapse = true
        inspectorItem.holdingPriority = .init(260)
        addSplitViewItem(inspectorItem)
        self.sidebarItem = sidebarItem
        self.inspectorItem = inspectorItem
        splitView.autosaveName = "PorridgeMainSplit"
        splitView.dividerStyle = .thin
        inspector.onModeChosen = { [weak self] mode in self?.show(mode) }
        // A to-do dragged from the rail and dropped (or not): the list's empty days of the agenda go again.
        inspector.rail.onDragEnded = { [weak self] in self?.content.notes.dragFromElsewhereEnded() }
        // While not recording, Record does not stay when another entry is chosen: Details follows the selection.
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = self.state.selection
            if self.inspector.mode == .record, !MeetingRecorder.isRecording, self.inspector.recordContent is RecordMeetingViewController {
                self.endRecord()
            }
        })
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !didSetUpInspector else { return }
        didSetUpInspector = true
        // First launch with the inspector: open where there is room; afterwards the saved layout says.
        if !UserDefaults.standard.bool(forKey: Self.inspectorSeenKey) {
            UserDefaults.standard.set(true, forKey: Self.inspectorSeenKey)
            let wide = (view.window?.frame.width ?? 0) >= Self.sharedWidth
            inspectorItem.isCollapsed = !wide
            if wide { setInspectorWidth(276) }
        }
        enforceSharedWidth()
        inspector.setVisible(isInspectorOpen)
    }

    // MARK: Sidebar and inspector share the room

    override func toggleSidebar(_ sender: Any?) {
        let opening = sidebarItem.isCollapsed
        super.toggleSidebar(sender)
        if opening {
            lastOpened = .sidebar
            enforceSharedWidth()
        }
    }

    override func toggleInspector(_ sender: Any?) {
        let opening = inspectorItem.isCollapsed
        if opening {
            openInspector()
        } else {
            keepingWindowFrame { inspectorItem.animator().isCollapsed = true }
            openedForRecord = false
            railParked = false
            inspector.setVisible(false)
        }
    }

    /// The window got narrower or wider (or one side opened): `SideRoom` says what stays open. Below `sharedWidth`
    /// the side opened earlier closes; below `railWidth` the rail folds away, and it comes back once there is room.
    func enforceSharedWidth() {
        guard let width = view.window?.frame.width else { return }
        let now = SideRoom.State(sidebarOpen: !sidebarItem.isCollapsed, inspectorOpen: !inspectorItem.isCollapsed, railParked: railParked)
        let next = SideRoom.settle(now, width: Double(width), railMode: inspector.mode == .inbox, lastOpened: lastOpened)
        railParked = next.railParked
        guard next != now else { return }
        keepingWindowFrame {
            if next.sidebarOpen != now.sidebarOpen { sidebarItem.animator().isCollapsed = !next.sidebarOpen }
            if next.inspectorOpen != now.inspectorOpen { inspectorItem.animator().isCollapsed = !next.inspectorOpen }
        }
        inspector.setVisible(next.inspectorOpen)
    }

    /// Opens or closes a side (`change`, animated or not) without changing the window's frame: its size and origin
    /// before are given back exactly when the split view (or a column's content) changed them on the way, unless the
    /// user resizes the window meanwhile. Opened while the sidebar still took its room, the inspector made the window
    /// wider; content measured in the opening inspector made it taller (2799 pt instead of 1025).
    private func keepingWindowFrame(_ change: () -> Void) {
        guard let window = view.window, !window.styleMask.contains(.fullScreen) else {
            change()
            return
        }
        let frame = window.frame
        NSAnimationContext.runAnimationGroup { _ in
            change()
        } completionHandler: { [weak window] in
            MainActor.assumeIsolated {
                guard let window, !window.inLiveResize, !window.styleMask.contains(.fullScreen), window.frame != frame else { return }
                window.setFrame(frame, display: true)
            }
        }
    }

    var isInspectorOpen: Bool { !inspectorItem.isCollapsed }

    /// Opens the inspector without changing the window's frame. Where both sides do not fit (below `sharedWidth`),
    /// the sidebar closes first, at once: opened while the sidebar still took its room, the inspector made the
    /// window wider, and the sidebar closing right after made it narrower again by its own width (900 pt became 861
    /// when a recording started). Should the window change anyway, it gets its whole frame back (`keepingWindowFrame`).
    /// The rail does not open below `railWidth` (it is kept to come back when the window is wider).
    private func openInspector() {
        guard inspectorItem.isCollapsed else { return }
        if inspector.mode == .inbox, let width = view.window?.frame.width, Double(width) < SideRoom.railWidth {
            railParked = true
            return
        }
        lastOpened = .inspector
        railParked = false
        keepingWindowFrame {
            if let width = view.window?.frame.width, width < Self.sharedWidth, !sidebarItem.isCollapsed {
                sidebarItem.isCollapsed = true
            }
            inspectorItem.animator().isCollapsed = false
        }
        inspector.setVisible(true)
        enforceSharedWidth()
    }

    /// The rail may be a little narrower than Details and Record (240 pt, not 260): list (284 at its narrowest with
    /// the toolbar above it), entry (340) and the rail then fit below `railWidth`, so a window pulled narrower gets
    /// there and the rail folds away; at 260 the columns held the window at 886 pt and it never did.
    func fitInspectorMinimum() {
        let minimum: CGFloat = inspector.mode == .inbox ? 240 : 260
        if inspectorItem.minimumThickness != minimum { inspectorItem.minimumThickness = minimum }
    }

    private func setInspectorWidth(_ width: CGFloat) {
        let index = splitView.arrangedSubviews.count - 2
        guard index >= 0 else { return }
        splitView.setPosition(splitView.bounds.width - width - splitView.dividerThickness, ofDividerAt: index)
    }

    // MARK: Details, Record and Inbox

    /// Opens the inspector in a mode. Record without a recording shows today's appointments to start one.
    func show(_ mode: InspectorController.Mode) {
        if mode == .record, inspector.recordContent == nil {
            guard let controller = view.window?.windowController as? MainWindowController else { return }
            Capture.recordMeeting(in: controller)
            return
        }
        if mode != .record { modeBeforeRecord = mode }
        inspector.show(mode)
        fitInspectorMinimum()
        openInspector()
        inspector.setVisible(isInspectorOpen)
        // The rail at its narrowest cuts its rows' titles short: where the window has room it opens at the 300 pt of
        // the drawing (a width the user gave it stays).
        if mode == .inbox, isInspectorOpen {
            // After the opening animation, which sets the width itself.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.isInspectorOpen, self.inspector.mode == .inbox, self.inspector.view.frame.width < 262,
                      let width = self.view.window?.frame.width, width >= Self.sharedWidth else { return }
                self.setInspectorWidth(300)
            }
        }
    }

    /// Details at a section (a click on a value of the meta line).
    func showDetails(at section: EntryDetails.Section.Kind?) {
        show(.details)
        inspector.details.scroll(to: section)
    }

    /// Record Meeting: the inspector in Record mode with `content` (today's appointments or the recording).
    func showRecord(_ content: NSViewController) {
        if inspectorItem.isCollapsed, inspector.recordContent == nil { openedForRecord = true }
        if inspector.mode != .record { modeBeforeRecord = inspector.mode }
        inspector.setRecordContent(content)
        inspector.show(.record)
        fitInspectorMinimum()
        openInspector()
    }

    /// Record Meeting ended (stopped, discarded, cancelled): back to the mode before it (Details, or the rail), and
    /// the inspector closes when it was opened only for it.
    func endRecord() {
        inspector.setRecordContent(nil)
        inspector.show(modeBeforeRecord == .record ? .details : modeBeforeRecord)
        fitInspectorMinimum()
        if openedForRecord {
            openedForRecord = false
            keepingWindowFrame { inspectorItem.animator().isCollapsed = true }
            inspector.setVisible(false)
        }
    }

    /// What Record shows (today's appointments or a recording), while the inspector is open in Record mode.
    var recordPaneContent: NSViewController? {
        !inspectorItem.isCollapsed && inspector.mode == .record ? inspector.recordContent : nil
    }
}

/// The inspector of a main window: a segment Details | Record | Inbox at the top, below it the mode's content.
final class InspectorController: NSViewController {
    enum Mode: Int, CustomStringConvertible {
        case details, record
        /// The Inbox rail (woday stage 6, `RailViewController`).
        case inbox

        var description: String {
            switch self {
            case .details: "details"
            case .record: "record"
            case .inbox: "inbox"
            }
        }
    }

    let details: DetailsInspectorViewController
    /// The Inbox rail: "Inbox ⌄", Filter, "New in Inbox" and the entries.
    let rail: RailViewController
    private(set) var recordContent: NSViewController?
    private(set) var mode = Mode.details
    /// A segment was clicked.
    var onModeChosen: ((Mode) -> Void)?
    private let segment = NSSegmentedControl()
    private let container = NSView()
    private var isVisible = false

    init(state: WindowState) {
        details = DetailsInspectorViewController(state: state)
        rail = RailViewController(state: state)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        segment.segmentCount = 3
        segment.setLabel(String(localized: "Details"), forSegment: 0)
        segment.setLabel(String(localized: "Record"), forSegment: 1)
        segment.setLabel(String(localized: "Inbox"), forSegment: 2)
        segment.setToolTip(String(localized: "Details (⌥⌘I)"), forSegment: 0)
        segment.setToolTip(String(localized: "Record Meeting (⌥⌘R)"), forSegment: 1)
        segment.setToolTip(String(localized: "Inbox Rail (⌥⌘B)"), forSegment: 2)
        segment.trackingMode = .selectOne
        segment.selectedSegment = 0
        segment.controlSize = .regular
        // Equal segments where the narrowest inspector holds the longest word three times (English), else by their words.
        let widest = (0..<3).compactMap { segment.label(forSegment: $0) }
            .map { $0.size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width }.max() ?? 0
        segment.segmentDistribution = widest + 20 > 77 ? .fillProportionally : .fillEqually
        segment.target = self
        segment.action = #selector(segmentChosen)
        segment.setAccessibilityLabel(String(localized: "Inspector"))
        segment.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(segment)
        root.addSubview(container)
        NSLayoutConstraint.activate([
            // Below the toolbar (the window's content runs under it).
            segment.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 10),
            segment.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            segment.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            container.topAnchor.constraint(equalTo: segment.bottomAnchor, constant: 6),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        embed(details)
    }

    @objc private func segmentChosen() {
        let chosen = Mode(rawValue: segment.selectedSegment) ?? .details
        segment.selectedSegment = mode.rawValue
        onModeChosen?(chosen)
    }

    func show(_ new: Mode) {
        _ = view
        mode = new
        segment.selectedSegment = new.rawValue
        let shown: NSViewController? = switch new {
        case .details: details
        case .record: recordContent
        case .inbox: rail
        }
        for child in children where child !== shown { child.view.isHidden = true }
        if let shown {
            if shown.parent !== self { embed(shown) }
            shown.view.isHidden = false
        }
        rail.isActive = isVisible && new == .inbox
        // The mode is kept with the window's state (`RestoredState.showsRail`).
        view.window?.invalidateRestorableState()
    }

    /// The inspector opened or closed: the rail builds its list only while it can be seen.
    func setVisible(_ visible: Bool) {
        isVisible = visible
        rail.isActive = visible && mode == .inbox
    }

    /// Today's appointments or the recording (nil: none).
    func setRecordContent(_ new: NSViewController?) {
        _ = view
        guard new !== recordContent else { return }
        if let old = recordContent, old.parent === self {
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        recordContent = new
        if let new {
            embed(new)
            new.view.isHidden = mode != .record
        }
    }

    private func embed(_ child: NSViewController) {
        child.view.removeFromSuperview()
        child.removeFromParent()
        addChild(child)
        container.addSubview(child.view)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        child.view.pinEdges(to: container)
    }
}

/// The middle column: the notes of a page; in the Search place its field on top (`SearchColumn`) with the results of
/// Search or Ask, all results (the notes list's search page) or All Chats under it.
final class ContentColumnViewController: NSViewController {
    private let state: WindowState
    let notes: NoteListViewController
    let chats: ChatListViewController
    /// The Search place's field and results.
    let search: SearchColumn
    private let body = NSView()
    private var bodyUnderField: NSLayoutConstraint!
    private var bodyAtTop: NSLayoutConstraint!
    private var observing: Observing?

    init(state: WindowState) {
        self.state = state
        notes = NoteListViewController(state: state)
        chats = ChatListViewController(state: state)
        search = SearchColumn(state: state)
        super.init(nibName: nil, bundle: nil)
        search.notes = notes
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = ImportDropView(state: state)
        body.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(search.fieldBar)
        root.addSubview(body)
        for child in [notes, chats] as [NSViewController] {
            addChild(child)
            body.addSubview(child.view)
            child.view.pinEdges(to: body)
        }
        body.addSubview(search.resultsHost)
        NSLayoutConstraint.activate([
            // Below the toolbar (the window's content runs under it).
            search.fieldBar.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            search.fieldBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            search.fieldBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            body.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            search.resultsHost.topAnchor.constraint(equalTo: body.topAnchor),
            search.resultsHost.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            search.resultsHost.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            search.resultsHost.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        bodyUnderField = body.topAnchor.constraint(equalTo: search.fieldBar.bottomAnchor)
        bodyAtTop = body.topAnchor.constraint(equalTo: root.topAnchor)
        bodyAtTop.isActive = true
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        observing = Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.page, self.state.searchShowsAll)
            self.showPage()
        }
    }

    /// What the page shows: the field on top in the Search place, and under it the results, all results or All Chats.
    /// Also called at once where the field takes the keyboard right after the page changed (the observation follows a
    /// moment later, and a hidden field cannot take it).
    func showPage() {
        _ = view
        let page = state.page
        let inSearch = page.isSearchPlace
        let showsResults = page == .search && !state.searchShowsAll
        search.fieldBar.isHidden = !inSearch
        // Swapped in this order, so both are never active together.
        if inSearch {
            bodyAtTop.isActive = false
            bodyUnderField.isActive = true
        } else {
            bodyUnderField.isActive = false
            bodyAtTop.isActive = true
        }
        search.resultsHost.isHidden = !showsResults
        chats.view.isHidden = page != .chat
        notes.view.isHidden = page == .chat || showsResults
    }
}
