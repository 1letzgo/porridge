import AppKit
import SwiftData

/// "Prepare Briefing" / "Update Briefing" of an appointment on the Mac (`AppointmentBriefing`), as the iPhone's sheet
/// (`AppointmentBriefingSheet`): it waits for the model (Cancel stops it), then shows the briefing to read and select;
/// only "Save to Appointment" writes it into the appointment's notes. Where Porridge may not change the appointment it
/// says why and offers "Copy" and "Save as Note" instead.
final class AppointmentBriefingSheetController: SheetViewController {
    private let appointment: CalendarAppointment
    private let model = SummaryModel.current
    private let editability: AppointmentEditability
    private let isUpdate: Bool
    private var task: Task<Void, Never>?
    private let status = NSTextField.label(font: MacType.font(.callout), color: .secondaryLabelColor)
    private(set) var briefing: String?
    private(set) var failure: String?
    /// Saved to the appointment: the appointment as it is now.
    var onSaved: ((CalendarAppointment) -> Void)?
    /// Kept as a note: the note.
    var onNote: ((Note) -> Void)?
    /// Where a briefing note ("Save as Note") goes when the appointment has no bowl (the bowl open, as "New Note").
    var fallbackBowl: String?

    init(appointment: CalendarAppointment) {
        self.appointment = appointment
        editability = AppointmentEditing.editor.editability(of: appointment)
        isUpdate = editability.canEdit && AppointmentBriefing.saved(in: appointment) != nil
        super.init(nibName: nil, bundle: nil)
        title = AppointmentBriefing.actionTitle(updating: isUpdate)
        width = 560
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        view.setAccessibilityIdentifier("BriefingSheet")
        showWaiting()
        let linked = AppointmentLinks.shared.notes(for: appointment, among: Library.shared.notes)
        task = Task { @MainActor [weak self, appointment, model] in
            do {
                let text = try await AppointmentBriefing.write(for: appointment, linked: linked, model: model) { self?.status.stringValue = $0 }
                guard !Task.isCancelled else { return }
                self?.showPreview(text)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                self?.showFailure(ChatService.message(for: error, model: model))
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        task?.cancel()
    }

    private func clear() {
        for view in stack.arrangedSubviews + buttons.arrangedSubviews { view.removeFromSuperview() }
    }

    private func showWaiting() {
        clear()
        let count = AppointmentBriefing.sourceNotes(AppointmentLinks.shared.notes(for: appointment, among: Library.shared.notes)).count
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        status.stringValue = String(localized: "Writing…")
        stack.addArrangedSubview(NSStackView.horizontal([spinner, status], spacing: Space.s))
        stack.addArrangedSubview(footnote(count == 1
            ? String(localized: "Writing a briefing for “\(appointment.title)” from 1 linked entry.")
            : String(localized: "Writing a briefing for “\(appointment.title)” from \(count) linked entries.")))
        stack.addArrangedSubview(footnote(model.menuTitle + (model.sendsHint("text of the linked entries").map { " · " + $0 } ?? "")))
        addCancel()
        addSpacer()
    }

    private func showPreview(_ text: String) {
        briefing = text
        clear()
        let textView = NSTextView()
        textView.string = text
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = MacType.font(.body)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: Space.xs)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityIdentifier("BriefingText")
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 360),
        ])
        for hint in hints() { stack.addArrangedSubview(footnote(hint)) }
        addCancel()
        addSpacer()
        if editability.canEdit {
            addDefault(String(localized: "Save to Appointment")) { [weak self] in self?.save() }
                .setAccessibilityIdentifier("BriefingSave")
        } else {
            let copy = ActionButton(title: String(localized: "Copy")) { [weak self] in self?.copyBriefing() }
            copy.setAccessibilityIdentifier("BriefingCopy")
            buttons.addArrangedSubview(copy)
            addDefault(String(localized: "Save as Note")) { [weak self] in self?.saveAsNote() }
                .setAccessibilityIdentifier("BriefingSaveAsNote")
        }
    }

    private func showFailure(_ message: String) {
        failure = message
        clear()
        stack.addArrangedSubview(footnote(message, color: .labelColor))
        addSpacer()
        addDefault(String(localized: "Done")) { [weak self] in self?.dismiss(nil) }
    }

    private func hints() -> [String] {
        guard editability.canEdit else { return [AppointmentBriefing.whyNotSaved(editability)].compactMap { $0 } }
        var hints = [isUpdate
            ? String(localized: "Replaces the briefing in the appointment's notes. The rest of its notes stays as it is.")
            : String(localized: "Goes into the appointment's notes in your calendar, after what they say now.")]
        if let shared = AppointmentBriefing.sharedNotesHint(appointment) { hints.append(shared) }
        return hints
    }

    // MARK: Actions

    func save() {
        guard let briefing else { return }
        do {
            let updated = try AppointmentBriefing.save(briefing, to: appointment)
            onSaved?(updated)
            dismiss(nil)
        } catch {
            showFailure(error.localizedDescription)
        }
    }

    func copyBriefing() {
        guard let briefing else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(briefing, forType: .string)
    }

    func saveAsNote() {
        guard let briefing else { return }
        let library = Library.shared
        let note = AppointmentBriefing.store(briefing, for: appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: library.notes),
                                             fallbackBowl: fallbackBowl, in: library.context)
        library.setNeedsReload()
        onNote?(note)
        dismiss(nil)
    }
}

extension MainWindowController {
    /// "Prepare Briefing" / "Update Briefing": the sheet on this window; saved, the appointment's page shows it, a note
    /// ("Save as Note") opens.
    func prepareBriefing(for appointment: CalendarAppointment) {
        guard let content = window?.contentViewController else { return }
        let sheet = AppointmentBriefingSheetController(appointment: appointment)
        let state = state
        sheet.fallbackBowl = state.projectForNew
        sheet.onSaved = { updated in
            state.selection = []
            state.openAppointment = updated
        }
        sheet.onNote = { note in state.selection = [note.id] }
        content.presentAsSheet(sheet)
    }

    /// The briefing's sheet open on this window (debug driver).
    var briefingSheet: AppointmentBriefingSheetController? {
        window?.contentViewController?.presentedViewControllers?.compactMap { $0 as? AppointmentBriefingSheetController }.first
    }
}
