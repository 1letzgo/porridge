import AppKit

/// A small panel that floats above other windows and on every Space in the top right corner, and never becomes the
/// key window unless a field asks for it (it has none), so typing elsewhere goes on. The alert before a meeting
/// (`MeetingAlertPanel`) and the offers around a call (`CallOfferPanel`) are such panels.
class FloatingAlertPanel: NSPanel {
    var onClose: (() -> Void)?
    private let name: String

    /// `name` is what VoiceOver calls the panel.
    init(name: String) {
        self.name = name
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .utilityWindow],
            backing: .buffered, defer: true
        )
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        setAccessibilityLabel(name)
    }

    override var canBecomeMain: Bool { false }

    /// The lines of text, then one row with the buttons and, at its end, the cross that dismisses the panel.
    func setContent(lines text: [NSView], buttons: [NSView]) {
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow

        let dismiss = NSButton.symbolButton("xmark", label: String(localized: "Dismiss")) { [weak self] in self?.onClose?() }
        let row = NSStackView.horizontal(buttons + [NSView(), dismiss], spacing: Space.s)
        let lines = text + [row]

        let stack = NSStackView.vertical(lines, spacing: 6)
        if lines.count >= 2 { stack.setCustomSpacing(12, after: lines[lines.count - 2]) }
        background.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: Space.l),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -Space.m),
            stack.topAnchor.constraint(equalTo: background.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -14),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -4),
            // Wider only where the buttons need it (longer words in another language).
            background.widthAnchor.constraint(equalToConstant: max(320, ceil(row.fittingSize.width) + Space.l + Space.m + 4)),
        ])
        contentView = background
    }

    /// In the top right corner of the screen with the menu bar, without taking the focus; `announcement` is read out.
    func present(announcing announcement: String) {
        layoutIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        setContentSize(size)
        if let screen = NSScreen.screens.first ?? NSScreen.main {
            let visible = screen.visibleFrame
            setFrameOrigin(NSPoint(x: visible.maxX - frame.width - 16, y: visible.maxY - frame.height - 12))
        }
        orderFrontRegardless()
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: "\(announcement), \(name)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// The alert a minute before a meeting, with Record and, for a video call, Join.
final class MeetingAlertPanel: FloatingAlertPanel {
    let appointment: CalendarAppointment
    var onRecord: (() -> Void)?
    var onJoin: (() -> Void)?

    init(appointment: CalendarAppointment) {
        self.appointment = appointment
        super.init(name: String(localized: "Meeting Alert"))

        let time = appointment.start.formatted(.dateTime.hour().minute())
        let caption = NSTextField.label(String(localized: "Meeting at \(time)"), font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold), color: .secondaryLabelColor)
        let title = NSTextField.label(appointment.title, font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold), color: .brandNavy, lines: 2)
        title.preferredMaxLayoutWidth = 270
        var lines: [NSView] = [caption, title]
        if let people = MeetingAlerts.peopleLine(appointment.attendees) {
            lines.append(NSTextField.label(String(localized: "With \(people)"), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor))
        }

        let record = PillButton(title: String(localized: "Record"), symbol: "mic.fill", tint: .brandSky, target: self, action: #selector(recordTapped))
        record.isFilled = true
        var buttons: [NSView] = [record]
        if appointment.videoURL != nil {
            buttons.append(PillButton(title: String(localized: "Join"), symbol: "video.fill", tint: .brandSky, target: self, action: #selector(joinTapped)))
        }
        setContent(lines: lines, buttons: buttons)
    }

    func present() {
        present(announcing: appointment.title)
    }

    @objc private func recordTapped() { onRecord?() }
    @objc private func joinTapped() { onJoin?() }
}

/// The offers around a call (`CallOfferController`): "Zoom call started" with Record, and "The call seems to have
/// ended." with Stop Recording and Keep Recording.
final class CallOfferPanel: FloatingAlertPanel {
    private var actions: [() -> Void] = []
    private let announcement: String

    /// `buttons`: the first is the filled one.
    init(caption: String, title: String, detail: String?, buttons: [(title: String, symbol: String, action: () -> Void)]) {
        announcement = title
        super.init(name: String(localized: "Call Alert"))
        let captionLabel = NSTextField.label(caption, font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold), color: .secondaryLabelColor)
        let titleLabel = NSTextField.label(title, font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold), color: .brandNavy, lines: 2)
        titleLabel.preferredMaxLayoutWidth = 270
        var lines: [NSView] = [captionLabel, titleLabel]
        if let detail {
            let detailLabel = NSTextField.label(detail, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
            detailLabel.preferredMaxLayoutWidth = 288
            lines.append(detailLabel)
        }
        actions = buttons.map(\.action)
        let pills: [NSView] = buttons.enumerated().map { index, button in
            let pill = PillButton(title: button.title, symbol: button.symbol, tint: .brandSky, target: self, action: #selector(buttonTapped(_:)))
            pill.isFilled = index == 0
            pill.tag = index
            return pill
        }
        setContent(lines: lines, buttons: pills)
    }

    func present() {
        present(announcing: announcement)
    }

    @objc private func buttonTapped(_ sender: NSControl) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }
}
