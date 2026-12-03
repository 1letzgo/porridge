import AppKit
import SwiftData

/// The appointment page's section "Briefing" on the Mac (`AppointmentActions.pageViews`), built as a note's Summary
/// tab (`NoteDetailViewController`; owner, 2026-12-02: "Briefing nicht per Popup erstellen sondern per Button im
/// Appointment ähnlich dem Summarize in Notes etc."): without a briefing the sparkles, a line what it does and the
/// pill "Prepare Briefing" as "Summarize"; while it is written the pulsing sparkles, the line, a spinner, the model's
/// state and the model, and Cancel; then the briefing's text, selectable, with its options (Update Briefing, Copy) in
/// the ⋯ pull-down a summary has, and a grey line under it: "Saved in the appointment's notes", or why it could not be
/// with "Copy" and "Save as Note", or that it is kept as a note. The run (`AppointmentBriefingRun.forPage`) outlives the
/// page being drawn anew.
final class AppointmentBriefingSectionView: NSStackView {
    struct Context {
        let run: AppointmentBriefingRun
        /// Prepare Briefing / Update Briefing (the page asks first where invited people may see the notes).
        var onPrepare: () -> Void
        var onSaveAsNote: (String) -> Void
    }

    private let context: Context
    private let appointment: CalendarAppointment
    private let canPrepare: Bool
    private let sourceCount: Int

    init(appointment: CalendarAppointment, linked: [Note], saved: String?, context: Context) {
        self.appointment = appointment
        self.context = context
        canPrepare = AppointmentBriefing.isOffered(linked: linked)
        sourceCount = AppointmentBriefing.sourceNotes(linked).count
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Space.s
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier("AppointmentBriefingSection")
        let model = SummaryModel.current
        let run = context.run
        if case .writing(let status) = run.phase {
            centered(writing(status: status, model: model))
        } else if let result = run.result {
            var lines: [NSView] = []
            if result.isSaved {
                lines.append(caption(AppointmentBriefing.savedLine))
            } else {
                if let reason = result.reason { lines.append(caption(reason)) }
                lines.append(fallbackActions(result.text))
            }
            lines.append(caption(String(localized: "Created with \(result.model)")))
            briefing(result.text, lines: lines)
        } else if let saved {
            briefing(saved, lines: [caption(AppointmentBriefing.savedLine)])
        } else if let note = AppointmentBriefing.existing(among: linked), !note.text.isEmpty {
            briefing(note.text, lines: [caption(AppointmentBriefing.noteLine)])
        } else {
            centered(empty(model: model))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Whether the page shows the section: something to write it from, or a briefing to show.
    static func isShown(linked: [Note], saved: String?, run: AppointmentBriefingRun) -> Bool {
        AppointmentBriefing.isOffered(linked: linked) || saved != nil || AppointmentBriefing.existing(among: linked) != nil || run.phase != .idle
    }

    // MARK: Parts

    private func centered(_ column: NSStackView) {
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 14
        column.edgeInsets = NSEdgeInsets(top: Space.l, left: 0, bottom: Space.l, right: 0)
        column.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(column)
        column.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        for case let label as NSTextField in column.arrangedSubviews {
            label.alignment = .center
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
            label.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true
        }
    }

    private func sparkles(pulsing: Bool) -> NSImageView {
        let image = NSImageView(image: .symbol("sparkles", size: 36, weight: .light))
        image.contentTintColor = .brandSkyText
        if pulsing { image.addSymbolEffect(.pulse) }
        image.setAccessibilityElement(false)
        return image
    }

    private func empty(model: SummaryModel) -> NSStackView {
        let message = NSTextField.label(String(localized: "Let AI prepare a briefing for this appointment from its linked entries."),
                                        color: .secondaryLabelColor, lines: 0)
        let button = PillButton(title: AppointmentBriefing.actionTitle(updating: false), symbol: "sparkles", tint: .brandSky, target: nil, action: nil)
        button.isEnabled = canPrepare
        button.target = self
        button.action = #selector(prepareClicked)
        button.setAccessibilityIdentifier("AppointmentBriefingButton")
        var views: [NSView] = [sparkles(pulsing: false), message, button]
        if let hint = model.sendsHint(.linkedEntries) {
            views.append(NSTextField.label(hint, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 0))
        }
        return NSStackView(views: views)
    }

    private func writing(status: String?, model: SummaryModel) -> NSStackView {
        let message = NSTextField.label(sourceCount == 1
            ? String(localized: "Writing a briefing for “\(appointment.title)” from 1 linked entry.")
            : String(localized: "Writing a briefing for “\(appointment.title)” from \(sourceCount) linked entries."),
            color: .secondaryLabelColor, lines: 0)
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.startAnimation(nil)
        let detail = NSTextField.label([status, model.label].compactMap { $0 }.joined(separator: "\n"),
                                       font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
        let run = context.run
        let cancel = ActionButton(title: String(localized: "Cancel")) { run.cancel() }
        cancel.keyEquivalent = "\u{1b}"
        cancel.setAccessibilityIdentifier("BriefingCancel")
        let column = NSStackView(views: [sparkles(pulsing: true), message, spinner, detail, cancel])
        column.setAccessibilityIdentifier("BriefingWriting")
        return column
    }

    /// The text with the ⋯ pull-down beside it, as a summary's, and the lines under it.
    private func briefing(_ text: String, lines: [NSView]) {
        let label = NSTextField.label(text, font: MacType.font(.body), color: .labelColor, lines: 0)
        label.isSelectable = true
        label.setAccessibilityIdentifier("AppointmentBriefingText")
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let menuButton = NSPopUpButton(frame: .zero, pullsDown: true)
        menuButton.isBordered = false
        menuButton.addItem(withTitle: "")
        menuButton.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: String(localized: "Briefing Options"))
        menuButton.setAccessibilityLabel(String(localized: "Briefing Options"))
        menuButton.toolTip = String(localized: "Briefing Options")
        menuButton.setAccessibilityIdentifier("BriefingOptions")
        let menu = menuButton.menu!
        if canPrepare {
            let prepare = context.onPrepare
            menu.add(AppointmentBriefing.actionTitle(updating: true), symbol: "sparkles") { prepare() }
        }
        menu.add(String(localized: "Copy"), symbol: "doc.on.doc") { Self.copy(text) }
        menuButton.setContentHuggingPriority(.required, for: .horizontal)
        let head = NSStackView.horizontal([label, menuButton], spacing: Space.m, alignment: .top)
        head.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        setCustomSpacing(Space.m, after: head)
        for line in lines {
            addArrangedSubview(line)
            if line is NSTextField { line.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor).isActive = true }
        }
        // Air before the actions, as under a summary.
        edgeInsets.bottom = Space.m
    }

    private func caption(_ text: String) -> NSTextField {
        NSTextField.label(text, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 0)
    }

    /// Where it could not go into the appointment's notes: Copy and Save as Note under the reason.
    private func fallbackActions(_ text: String) -> NSView {
        let copy = ActionButton(title: String(localized: "Copy"), symbol: "doc.on.doc") { Self.copy(text) }
        copy.controlSize = .small
        copy.setAccessibilityIdentifier("BriefingCopy")
        let saveAsNote = context.onSaveAsNote
        let note = ActionButton(title: String(localized: "Save as Note"), symbol: "square.and.pencil") { saveAsNote(text) }
        note.controlSize = .small
        note.setAccessibilityIdentifier("BriefingSaveAsNote")
        return NSStackView.horizontal([copy, note], spacing: Space.s)
    }

    @objc private func prepareClicked() { context.onPrepare() }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension MainWindowController {
    /// "Prepare Briefing" from the appointment's menu: its page opens and starts it there (`AppointmentBriefingRequest`),
    /// as the section's button does.
    func prepareBriefing(for appointment: CalendarAppointment) {
        AppointmentBriefingRequest.ask(for: appointment)
        state.selection = []
        state.openAppointment = appointment
    }
}
