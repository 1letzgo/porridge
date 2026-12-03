import AppKit

/// The detail column: the open note, the open chat, the open appointment, or a word that nothing is chosen.
final class DetailViewController: NSViewController {
    private let state: WindowState
    private let library = Library.shared
    private let empty = EmptyMessageView()
    private var current: NSViewController?
    private var currentKey: String?
    private var observing: Observing?
    private var libraryToken: UUID?

    init(state: WindowState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        MainActor.assumeIsolated {
            observing?.cancel()
            library.stopObserving(libraryToken)
        }
    }

    override func loadView() {
        let root = ImportDropView(state: state)
        root.addSubview(empty)
        empty.pinEdges(to: root)
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        observing = Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.page, self.state.selection, self.state.draft, self.state.chatID, self.state.openAppointment)
            self.update()
        }
        // A note opened before it was fetched (just made) shows once it is there.
        libraryToken = library.observe { [weak self] in
            guard let self, self.current == nil else { return }
            self.update()
        }
    }

    /// The open note's view, when a note is open.
    var noteDetail: NoteDetailViewController? { current as? NoteDetailViewController }

    private func note(_ id: UUID) -> Note? {
        if let draft = state.draft, draft.id == id { return draft }
        return library.note(id)
    }

    private func update() {
        if state.page == .chat {
            show(key: "chat") { ChatViewController(state: self.state) }
            return
        }
        if state.openNoteID == nil, let appointment = state.openAppointment {
            // Saved in Edit Appointment (the same key, another title): the page is built anew.
            show(key: "appointment-\(appointment.key)-\(appointment.hashValue)") { AppointmentDetailViewController(appointment: appointment, state: self.state) }
            return
        }
        guard let id = state.openNoteID, let note = note(id) else {
            show(key: nil, nil)
            empty.show(
                title: state.selection.count > 1 ? String(localized: "\(state.selection.count) Entries Selected") : String(localized: "No Entry Selected"),
                message: state.selection.count > 1 ? String(localized: "Drag them onto a bowl, or use the context menu.") : String(localized: "Pick an entry from the list."),
                symbol: "note.text"
            )
            return
        }
        let startsRecording = state.draft?.id == id && state.draftStartsRecording
        show(key: "note-\(id)") { NoteDetailViewController(note: note, state: self.state, startsRecording: startsRecording) }
    }

    private func show(key: String?, _ make: (() -> NSViewController)?) {
        guard key != currentKey else { return }
        currentKey = key
        if let current {
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        current = make?()
        empty.isHidden = current != nil
        guard let current else { return }
        addChild(current)
        view.addSubview(current.view)
        current.view.pinEdges(to: view)
    }
}

/// An appointment in the detail column (changed only through Edit Appointment, `AppointmentEditSheetController`), like an entry (owner, 2026-12-01: "Today appointments auch als View
/// öffnen nicht als popup genauso wie zb todos"; it was a popover by its row): its facts, the entries linked to it and
/// Record Meeting, New Note, New To-do and Link Entry (`AppointmentActions.pageViews`). Drawn again when the library or the links
/// change (a bowl chosen, an entry linked).
final class AppointmentDetailViewController: NSViewController {
    private let appointment: CalendarAppointment
    private let state: WindowState
    private let library = Library.shared
    private var stack: NSStackView?
    private var libraryToken: UUID?
    /// The links to entries (here, from the page's Link Entry, and from other devices).
    private var linksObserver: Observing?
    private var briefingObserver: NSObjectProtocol?
    private var requestObserver: NSObjectProtocol?
    /// Its briefing, written in its section "Briefing" (`AppointmentBriefingSectionView`); kept while the appointment
    /// stays open, the page drawn anew included.
    let briefingRun: AppointmentBriefingRun

    init(appointment: CalendarAppointment, state: WindowState) {
        self.appointment = appointment
        self.state = state
        briefingRun = AppointmentBriefingRun.forPage(appointment.key)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        MainActor.assumeIsolated { library.stopObserving(libraryToken) }
    }

    override func loadView() {
        let margin = Space.macDetailMargin
        let (scroll, stack) = SettingsSheet.scrollingStack(spacing: Space.s, insets: NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin))
        stack.setAccessibilityIdentifier("AppointmentPage")
        self.stack = stack
        let root = NSView()
        root.addSubview(scroll)
        scroll.pinEdges(to: root)
        view = root
        fill()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        libraryToken = library.observe { [weak self] in self?.fill() }
        var first = true
        linksObserver = Observing { [weak self] in
            _ = AppointmentLinks.shared.ledger
            // The first pass only starts the tracking: the page was just filled.
            if first { first = false } else { self?.fill() }
        }
        // A briefing saved into its notes shows at once.
        briefingObserver = NotificationCenter.default.addObserver(forName: AppointmentBriefing.savedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fill() }
        }
        // Prepare Briefing from the appointment's menu while this page is open already.
        requestObserver = NotificationCenter.default.addObserver(forName: AppointmentBriefingRequest.notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeBriefingRequest() }
        }
        briefingRun.onChange = { [weak self] in
            guard let self else { return }
            self.fill()
            if let failure = self.briefingRun.failure {
                self.briefingRun.dismissFailure()
                Alerts.inform(String(localized: "Briefing Failed"), message: failure, in: self.view.window)
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Prepare Briefing from the appointment's menu: the page it opened starts it.
        takeBriefingRequest()
    }

    private func takeBriefingRequest() {
        guard view.window != nil, AppointmentBriefingRequest.take(appointment) else { return }
        requestBriefing()
    }

    /// The section's button, Update Briefing, the appointment's menu: asks first where invited people may see the
    /// notes it goes into (`AppointmentBriefing.asksBeforeSaving`), else starts at once.
    func requestBriefing() {
        guard !briefingRun.isWriting else { return }
        let editability = AppointmentEditing.editor.editability(of: appointment)
        guard AppointmentBriefing.asksBeforeSaving(appointment, editability: editability) else {
            startBriefing()
            return
        }
        Alerts.confirm(AppointmentBriefing.askTitle, message: AppointmentBriefing.sharedNotesHint(appointment) ?? "",
                       action: AppointmentBriefing.saveTitle, isDestructive: false, in: view.window) { [weak self] in
            self?.startBriefing()
        }
    }

    func startBriefing() {
        briefingRun.start(appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: library.notes).stillStored)
    }

    /// "Save as Note", where the appointment cannot be changed: the note linked to it, its text shown in the section.
    func saveBriefingAsNote(_ text: String) {
        AppointmentBriefing.store(text, for: appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: library.notes),
                                  fallbackBowl: state.projectForNew, in: library.context)
        library.setNeedsReload()
        briefingRun.reset()
    }

    private func fill() {
        guard let stack else { return }
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        let state = state
        let briefing = AppointmentBriefingSectionView.Context(
            run: briefingRun,
            onPrepare: { [weak self] in self?.requestBriefing() },
            onSaveAsNote: { [weak self] in self?.saveBriefingAsNote($0) }
        )
        let views = AppointmentActions.pageViews(for: appointment, controller: { [weak self] in
            self?.view.window?.windowController as? MainWindowController
        }, briefing: briefing) { note in
            state.selection = [note.id]
        }
        let inset = stack.edgeInsets.left + stack.edgeInsets.right
        for view in views {
            stack.addArrangedSubview(view)
            // Long titles and places wrap at the column's width.
            if view is MetaLineView || view is LinkedEntriesList || view is FlowView || view is AppointmentBriefingSectionView {
                view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -inset).isActive = true
            } else if view is NSTextField {
                view.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -inset).isActive = true
            }
        }
    }
}
