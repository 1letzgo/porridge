import AppKit

/// The appointments of a summary offered for the calendar (`SummaryEvents`), on the summary tab under the suggested
/// to-dos. The Mac has no "New Event" sheet for other apps: a click on one, or "Add All to Calendar", opens an .ics
/// file of them with Calendar, which shows its own dialog to add them to a calendar the user picks. Nothing is
/// written by the app and no calendar access is asked for; whether they were added can only be asked afterwards.
final class SuggestedEventsView: NSView {
    private var note: Note?
    private var events: [EventSuggestion] = []
    private var showsAll = false
    /// The window the questions are asked in when not this view's own (the Inbox's popover closes when Calendar opens).
    weak var alertWindow: NSWindow?
    /// Rows shown before "Show All": a date plan can have dozens.
    private static let collapsedCount = 3

    private let heading = NSTextField.label(String(localized: "Suggested Appointments"), font: .systemFont(ofSize: NSFont.systemFontSize, weight: .bold), color: .brandNavy)
    private let rows = NSStackView()
    private lazy var showAllButton = ActionButton(title: String(localized: "Show All")) { [weak self] in self?.toggleShowAll() }
    private lazy var addAllButton = ActionButton(title: String(localized: "Add All to Calendar")) { [weak self] in self?.open(self?.events ?? []) }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        let icon = NSImageView(image: .symbol("calendar.badge.plus", size: 13, weight: .bold))
        icon.contentTintColor = .brandNavy
        heading.setAccessibilityRole(.staticText)
        let head = NSStackView.horizontal([icon, heading], spacing: 6)

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 4
        rows.translatesAutoresizingMaskIntoConstraints = false

        showAllButton.isBordered = false
        showAllButton.contentTintColor = .brandNavy
        addAllButton.controlSize = .large
        let dismiss = ActionButton(title: String(localized: "Dismiss")) { [weak self] in self?.dismissAll() }
        dismiss.controlSize = .large
        let buttons = NSStackView.horizontal([addAllButton, NSView(), dismiss], spacing: 6)

        let stack = NSStackView.vertical([head, rows, showAllButton, buttons], spacing: 10)
        addSubview(stack)
        stack.pinEdges(to: self, insets: NSEdgeInsets(top: Space.macCardPadding, left: Space.macCardPadding, bottom: Space.macCardPadding, right: Space.macCardPadding))
        NSLayoutConstraint.activate([
            rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Suggested Appointments"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.brandNavy.withAlphaComponent(0.05).resolved(for: self)
        layer?.borderColor = NSColor.brandNavy.withAlphaComponent(0.25).resolved(for: self)
    }

    @MainActor
    func show(_ events: [EventSuggestion], of note: Note) {
        let changed = events.map(\.key) != self.events.map(\.key) || note.id != self.note?.id
        self.note = note
        self.events = events
        heading.stringValue = events.count == 1 ? String(localized: "Suggested Appointment") : String(localized: "Suggested Appointments")
        addAllButton.isHidden = events.count < 2
        showAllButton.isHidden = events.count <= Self.collapsedCount
        showAllButton.title = showsAll ? String(localized: "Show Fewer") : String(localized: "Show All \(events.count)")
        if changed || rows.arrangedSubviews.isEmpty { rebuildRows() }
    }

    private func rebuildRows() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for event in showsAll ? events : Array(events.prefix(Self.collapsedCount)) {
            let row = EventRow(event: event)
            row.onAdd = { [weak self] in self?.open([event]) }
            row.onDismiss = { [weak self] in self?.mark([event], SummaryEvents.dismissed) }
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
    }

    private func toggleShowAll() {
        showsAll.toggle()
        showAllButton.title = showsAll ? String(localized: "Show Fewer") : String(localized: "Show All \(events.count)")
        rebuildRows()
    }

    /// Opens the .ics with Calendar, then asks whether they were added (Calendar does not say).
    @MainActor
    private func open(_ chosen: [EventSuggestion]) {
        guard let note, !chosen.isEmpty,
              let url = try? SummaryEvents.icsFile(chosen, entryID: note.id, name: chosen.count == 1 ? chosen[0].title : note.displayTitle) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
            Task { @MainActor in
                guard error == nil else { return }
                self?.askAdded(chosen)
            }
        }
        if let calendar = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.open([url], withApplicationAt: calendar, configuration: configuration, completionHandler: done)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration, completionHandler: done)
        }
    }

    @MainActor
    private func askAdded(_ chosen: [EventSuggestion]) {
        guard let window = alertWindow ?? window else { return }
        // A warning like every alert of the app (`Alerts`); its own buttons, so not `Alerts.confirm`.
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = chosen.count == 1 ? String(localized: "Did you add the appointment to your calendar?") : String(localized: "Did you add the \(chosen.count) appointments to your calendar?")
        alert.informativeText = String(localized: "Calendar opened them for you to add. Marked as added, they are not suggested again.")
        alert.addButton(withTitle: String(localized: "Mark as Added"))
        alert.addButton(withTitle: String(localized: "Keep Suggestions"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.mark(chosen, SummaryEvents.added) }
        }
    }

    @MainActor
    private func dismissAll() {
        guard let window = alertWindow ?? window, events.count > Self.collapsedCount else { return mark(events, SummaryEvents.dismissed) }
        let all = events
        Alerts.confirm(
            String(localized: "Dismiss \(all.count) Appointments?"), message: String(localized: "They are not suggested again. Your calendar is not changed."),
            action: String(localized: "Dismiss All"), in: window
        ) { [weak self] in
            self?.mark(all, SummaryEvents.dismissed)
        }
    }

    @MainActor
    private func mark(_ chosen: [EventSuggestion], _ value: String) {
        guard let note else { return }
        SummaryEvents.mark(chosen, value, on: note, in: Library.shared.context)
    }

    #if DEBUG
    /// For the debug driver: "add <n>" opens one with Calendar, "add-all", "dismiss <n>", "dismiss-all" (asks from 4), "show-all".
    @MainActor
    func debug(_ command: String) {
        let parts = command.split(separator: " ").map(String.init)
        let index = parts.count > 1 ? Int(parts[1]) : nil
        switch parts.first {
        case "add": if let index, index < events.count { open([events[index]]) }
        case "add-all": open(events)
        case "dismiss-all": dismissAll()
        case "dismiss": if let index, index < events.count { mark([events[index]], SummaryEvents.dismissed) }
        case "show-all": toggleShowAll()
        default: break
        }
    }
    #endif
}

/// One appointment: a button with its title, time and place; its menu has Dismiss.
private final class EventRow: NSButton {
    var onAdd: (() -> Void)?
    var onDismiss: (() -> Void)?

    init(event: EventSuggestion) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        target = self
        action = #selector(add)

        let icon = NSImageView(image: .symbol("calendar", size: 13, weight: .regular))
        icon.contentTintColor = .brandNavy
        let name = NSTextField.label(event.title, font: .preferredFont(forTextStyle: .body), color: .labelColor)
        name.lineBreakMode = .byWordWrapping
        name.maximumNumberOfLines = 0
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail = NSTextField.label([SummaryEvents.whenText(event), event.location].compactMap { $0 }.joined(separator: " · "),
                                       font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView.vertical([name, detail], spacing: Space.xxs)
        let plus = NSImageView(image: .symbol("plus.circle", size: 15, weight: .regular))
        plus.contentTintColor = .brandNavy
        let row = NSStackView.horizontal([icon, text, NSView(), plus], spacing: Space.s, alignment: .top)
        addSubview(row)
        row.pinEdges(to: self, insets: NSEdgeInsets(top: Space.xs, left: 0, bottom: Space.xs, right: 0))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true

        let menu = NSMenu()
        menu.add(String(localized: "Add to Calendar"), symbol: "calendar.badge.plus") { [weak self] in self?.onAdd?() }
        menu.add(String(localized: "Dismiss"), symbol: "xmark") { [weak self] in self?.onDismiss?() }
        self.menu = menu
        toolTip = String(localized: "Add to Calendar")
        setAccessibilityLabel(SummaryEvents.spoken(event))
        setAccessibilityHelp(String(localized: "Opens it in Calendar to add"))
        setAccessibilityIdentifier("AppointmentSuggestion")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func add() { onAdd?() }

    /// The whole row is the button: its labels take no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func accessibilityPerformPress() -> Bool {
        onAdd?()
        return true
    }
}
