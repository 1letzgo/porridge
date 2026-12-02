import AppKit

/// Edit Appointment and New Appointment on the Mac (owner, 2026-12-02: "Wir wollen Kalendereinträge auch bearbeiten
/// können"), the iPhone's form (`AppointmentEditSheet`) as a sheet on the window: Title, All-day, Starts, Ends,
/// Location, Notes, Calendar (writable ones) and Alert in a grid; Delete Appointment at the left of the buttons, Cancel
/// and Save at the right. The calendar is written only by Save (a series asks This Event Only or All Future Events) and
/// by Delete after its question (`AppointmentEditing`).
final class AppointmentEditSheetController: SheetViewController {
    enum Mode {
        case edit(CalendarAppointment)
        case create(day: Date, bowl: String?)
    }

    private let mode: Mode
    private let original: AppointmentDraft
    private let calendars: [CalendarChoice]
    private let alerts: [TimeInterval?]
    /// Saved: the appointment as it is now. Deleted: nil.
    var onSaved: (CalendarAppointment) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    private let titleField = NSTextField(string: "")
    private let allDay = NSButton(checkboxWithTitle: String(localized: "All-day"), target: nil, action: nil)
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let locationField = NSTextField(string: "")
    private let notesField = NSTextField(string: "")
    private let calendarPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let alertPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let problemLabel = NSTextField.label("", font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .systemRed)
    private var saveButton: ActionButton?
    /// The grid's row of `problemLabel`, hidden while there is no problem.
    private var problemRow: NSGridRow?
    /// The start before its last change, so the end moves with it.
    private var lastStart: Date

    init(mode: Mode, editor: CalendarEventEditor? = nil) {
        let editor = editor ?? AppointmentEditing.editor
        self.mode = mode
        let draft: AppointmentDraft
        switch mode {
        case .edit(let appointment):
            draft = editor.draft(for: appointment) ?? AppointmentDraft(appointment)
        case .create(let day, _):
            draft = .new(on: day, now: TodayClock.now, calendarID: editor.defaultCalendarID() ?? "")
        }
        original = draft
        calendars = editor.writableCalendars()
        alerts = AppointmentAlert.choices(keeping: draft.alert)
        lastStart = draft.start
        super.init(nibName: nil, bundle: nil)
        title = appointment == nil ? String(localized: "New Appointment") : String(localized: "Edit Appointment")
        width = 520
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var appointment: CalendarAppointment? {
        if case .edit(let appointment) = mode { appointment } else { nil }
    }

    override func build() {
        view.setAccessibilityIdentifier("AppointmentEditSheet")
        titleField.placeholderString = String(localized: "Title")
        titleField.stringValue = original.title
        titleField.font = MacType.font(.title3, weight: .semibold)
        titleField.setAccessibilityIdentifier("AppointmentEditTitle")
        titleField.delegate = self

        allDay.state = original.isAllDay ? .on : .off
        allDay.target = self
        allDay.action = #selector(changed(_:))
        allDay.setAccessibilityIdentifier("AppointmentEditAllDay")
        for picker in [startPicker, endPicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.target = self
            picker.action = #selector(changed(_:))
        }
        startPicker.dateValue = original.start
        endPicker.dateValue = original.end
        startPicker.setAccessibilityLabel(String(localized: "Starts"))
        endPicker.setAccessibilityLabel(String(localized: "Ends"))
        startPicker.setAccessibilityIdentifier("AppointmentEditStarts")
        endPicker.setAccessibilityIdentifier("AppointmentEditEnds")

        locationField.placeholderString = String(localized: "Location")
        locationField.stringValue = original.location
        locationField.setAccessibilityIdentifier("AppointmentEditLocation")
        notesField.placeholderString = String(localized: "Notes")
        notesField.stringValue = original.notes
        notesField.usesSingleLineMode = false
        notesField.cell?.wraps = true
        notesField.cell?.isScrollable = false
        notesField.lineBreakMode = .byWordWrapping
        notesField.setAccessibilityIdentifier("AppointmentEditNotes")

        for calendar in calendars {
            calendarPopup.addItem(withTitle: calendar.title)
            calendarPopup.lastItem?.representedObject = calendar.id
        }
        if let index = calendars.firstIndex(where: { $0.id == original.calendarID }) { calendarPopup.selectItem(at: index) }
        calendarPopup.target = self
        calendarPopup.action = #selector(changed(_:))
        calendarPopup.setAccessibilityIdentifier("AppointmentEditCalendar")
        for alert in alerts { alertPopup.addItem(withTitle: AppointmentAlert.title(alert)) }
        alertPopup.selectItem(at: alerts.firstIndex(of: original.alert) ?? 0)
        alertPopup.setAccessibilityIdentifier("AppointmentEditAlert")

        func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }
        let grid = NSGridView(views: [
            [label(String(localized: "Title:")), titleField],
            [NSGridCell.emptyContentView, allDay],
            [label(String(localized: "Starts:")), startPicker],
            [label(String(localized: "Ends:")), endPicker],
            [NSGridCell.emptyContentView, problemLabel],
            [label(String(localized: "Location:")), locationField],
            [label(String(localized: "Notes:")), notesField],
            [label(String(localized: "Calendar:")), calendarPopup],
            [label(String(localized: "Alert:")), alertPopup],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = Space.s
        grid.columnSpacing = Space.s
        grid.translatesAutoresizingMaskIntoConstraints = false
        problemRow = grid.row(at: 4)
        for field in [titleField, locationField, notesField] {
            field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        }
        notesField.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        stack.addArrangedSubview(grid)

        if appointment != nil {
            let delete = ActionButton(title: String(localized: "Delete Appointment")) { [weak self] in self?.confirmDelete() }
            delete.attributedTitle = NSAttributedString(string: delete.title, attributes: [
                .foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            ])
            delete.setAccessibilityIdentifier("AppointmentEditDelete")
            buttons.addArrangedSubview(delete)
        }
        addSpacer()
        addCancel()
        saveButton = addDefault(appointment == nil ? String(localized: "Add") : String(localized: "Save")) { [weak self] in self?.save() }
        saveButton?.setAccessibilityIdentifier("AppointmentEditSave")
        refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(titleField)
    }

    /// The form as filled in.
    var draft: AppointmentDraft {
        var draft = original
        draft.title = titleField.stringValue
        draft.isAllDay = allDay.state == .on
        draft.start = startPicker.dateValue
        draft.end = endPicker.dateValue
        draft.location = locationField.stringValue
        draft.notes = notesField.stringValue
        draft.calendarID = calendarPopup.selectedItem?.representedObject as? String ?? ""
        let index = alertPopup.indexOfSelectedItem
        draft.alert = alerts.indices.contains(index) ? alerts[index] : nil
        return draft
    }

    @objc private func changed(_ sender: Any?) {
        // Moving the start keeps the length, as the Calendar app does.
        if (sender as? NSDatePicker) === startPicker {
            endPicker.dateValue = endPicker.dateValue.addingTimeInterval(startPicker.dateValue.timeIntervalSince(lastStart))
        }
        lastStart = startPicker.dateValue
        refresh()
    }

    /// Dates only for a whole day; Save only for what may be saved; the reason under the dates.
    private func refresh() {
        let elements: NSDatePicker.ElementFlags = allDay.state == .on ? .yearMonthDay : [.yearMonthDay, .hourMinute]
        startPicker.datePickerElements = elements
        endPicker.datePickerElements = elements
        let problem = draft.problem()
        saveButton?.isEnabled = problem == nil
        problemLabel.stringValue = problem == .endsBeforeStart ? problem?.message ?? "" : ""
        problemRow?.isHidden = problem != .endsBeforeStart
    }

    // MARK: Saving and deleting

    private func save() {
        let draft = draft
        guard draft.problem() == nil else { return }
        switch mode {
        case .create(_, let bowl):
            perform {
                let created = try AppointmentEditing.create(draft, bowl: bowl, in: Library.shared.context)
                onSaved(created)
            }
        case .edit(let appointment):
            guard draft != original else {
                dismiss(nil)
                return
            }
            let spans = EditSpan.forSaving(appointment, original: original, draft: draft)
            if spans.isEmpty {
                commit(.thisEvent, draft: draft)
            } else {
                ask(String(localized: "This Is a Repeating Appointment"),
                    message: String(localized: "Save the changes for this event only, or for all future events?"), spans: spans) { [weak self] span in
                    self?.commit(span, draft: draft)
                }
            }
        }
    }

    func commit(_ span: EditSpan, draft: AppointmentDraft? = nil) {
        guard let appointment else { return }
        let draft = draft ?? self.draft
        perform {
            let updated = try AppointmentEditing.save(appointment, from: original, to: draft, span: span)
            onSaved(updated)
        }
    }

    private func confirmDelete() {
        guard let appointment else { return }
        let spans = EditSpan.forDeleting(appointment)
        ask(spans.isEmpty ? String(localized: "Delete This Appointment?") : String(localized: "Delete This Repeating Appointment?"),
            message: String(localized: "It is deleted from your calendar. The entries linked to it stay."),
            spans: spans.isEmpty ? [.thisEvent] : spans, destructive: true, singleTitle: String(localized: "Delete Appointment")) { [weak self] span in
            self?.delete(span)
        }
    }

    func delete(_ span: EditSpan) {
        guard let appointment else { return }
        perform {
            try AppointmentEditing.delete(appointment, span: span)
            onDeleted()
        }
    }

    private func perform(_ body: () throws -> Void) {
        do {
            try body()
            dismiss(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "Could Not Save")
            alert.informativeText = error.localizedDescription
            if let window = view.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }

    /// A question on the sheet: a button per span (or `singleTitle` for the one of a single appointment), then Cancel.
    private func ask(_ title: String, message: String, spans: [EditSpan], destructive: Bool = false, singleTitle: String? = nil,
                     then: @escaping (EditSpan) -> Void) {
        AppointmentEditActions.ask(title, message: message, spans: spans, destructive: destructive, singleTitle: singleTitle, in: view.window, then: then)
    }

    // MARK: Debug driver

    /// Sets the fields (`title`, `allday`, `start`/`end` as "yyyy-MM-dd HH:mm", `location`, `notes`, `calendar` by its
    /// title, `alert` in minutes before or "none"); returns the form as it then is.
    func debugSet(_ fields: [String: String]) -> String {
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH:mm"
        if let value = fields["title"] { titleField.stringValue = value }
        if let value = fields["allday"] { allDay.state = value == "yes" || value == "on" ? .on : .off }
        if let value = fields["start"], let date = format.date(from: value) {
            startPicker.dateValue = date
            changed(startPicker)
        }
        if let value = fields["end"], let date = format.date(from: value) { endPicker.dateValue = date }
        if let value = fields["location"] { locationField.stringValue = value }
        if let value = fields["notes"] { notesField.stringValue = value }
        if let value = fields["calendar"], let index = calendars.firstIndex(where: { $0.title == value }) { calendarPopup.selectItem(at: index) }
        if let value = fields["alert"] {
            let offset: TimeInterval? = value == "none" ? nil : Double(value).map { -$0 * 60 }
            if let index = alerts.firstIndex(of: offset) { alertPopup.selectItem(at: index) }
        }
        refresh()
        let now = draft
        return "title=\(now.title) allday=\(now.isAllDay) start=\(format.string(from: now.start)) end=\(format.string(from: now.end)) "
            + "location=\(now.location) calendar=\(calendarPopup.titleOfSelectedItem ?? "-") alert=\(alertPopup.titleOfSelectedItem ?? "-") "
            + "problem=\(now.problem().map { "\($0)" } ?? "none") save=\(saveButton?.isEnabled == true)"
    }

    /// Save as the button would, the span (for a series) given instead of asked.
    func debugSave(span: EditSpan) {
        if case .create = mode { save() } else { commit(span) }
    }
}

extension AppointmentEditSheetController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        refresh()
    }
}

/// Edit Appointment, Delete Appointment and New Appointment for the page, the appointment's menu and File.
@MainActor
enum AppointmentEditActions {
    /// "Edit Appointment" and "Delete Appointment" for the appointment's menu (row and page), where Porridge may change it.
    static func menuItems(for appointment: CalendarAppointment, in controller: MainWindowController?) -> [NSMenuItem] {
        guard AppointmentEditing.canEdit(appointment) else { return [] }
        return [
            ActionMenuItem(String(localized: "Edit Appointment"), symbol: "pencil") { [weak controller] in
                controller?.editAppointment(appointment)
            },
            ActionMenuItem(String(localized: "Delete Appointment"), symbol: "trash") { [weak controller] in
                controller?.deleteAppointment(appointment)
            },
        ]
    }

    /// "Edit Appointment" as a button of the page, where Porridge may change it.
    static func pageButton(for appointment: CalendarAppointment, controller: @escaping () -> MainWindowController?) -> NSView? {
        guard AppointmentEditing.canEdit(appointment) else { return nil }
        let button = ActionButton(title: String(localized: "Edit Appointment"), symbol: "pencil") {
            controller()?.editAppointment(appointment)
        }
        button.setAccessibilityIdentifier("AppointmentEdit")
        return button
    }

    /// A question as a sheet on `window`: a button per span (or `singleTitle` for a single appointment), then Cancel.
    static func ask(_ title: String, message: String, spans: [EditSpan], destructive: Bool = false, singleTitle: String? = nil,
                    in window: NSWindow?, then: @escaping (EditSpan) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let titles = spans.count == 1 && singleTitle != nil ? [singleTitle!] : spans.map(\.title)
        for name in titles {
            let button = alert.addButton(withTitle: name)
            button.hasDestructiveAction = destructive
        }
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard spans.indices.contains(index) else { return }
            then(spans[index])
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
}

extension MainWindowController {
    /// Edit Appointment: the form as a sheet on this window; the page shows the appointment as saved.
    func editAppointment(_ appointment: CalendarAppointment) {
        guard let content = window?.contentViewController, AppointmentEditing.canEdit(appointment) else { return }
        let sheet = AppointmentEditSheetController(mode: .edit(appointment))
        let state = state
        sheet.onSaved = { updated in
            if state.openAppointment?.key == appointment.key { state.openAppointment = updated }
        }
        sheet.onDeleted = {
            if state.openAppointment?.key == appointment.key { state.openAppointment = nil }
        }
        content.presentAsSheet(sheet)
    }

    /// Delete Appointment from the appointment's menu: the question, then the deletion; its page closes.
    func deleteAppointment(_ appointment: CalendarAppointment) {
        let spans = EditSpan.forDeleting(appointment)
        let state = state
        AppointmentEditActions.ask(
            spans.isEmpty ? String(localized: "Delete This Appointment?") : String(localized: "Delete This Repeating Appointment?"),
            message: String(localized: "It is deleted from your calendar. The entries linked to it stay."),
            spans: spans.isEmpty ? [.thisEvent] : spans, destructive: true, singleTitle: String(localized: "Delete Appointment"), in: window
        ) { [weak self] span in
            do {
                try AppointmentEditing.delete(appointment, span: span)
                if state.openAppointment?.key == appointment.key { state.openAppointment = nil }
            } catch {
                let alert = NSAlert()
                alert.messageText = String(localized: "Could Not Delete")
                alert.informativeText = error.localizedDescription
                if let window = self?.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
        }
    }

    /// File › New Appointment: the form for the day Today shows (else today), filed into the bowl open.
    @objc func newAppointment(_ sender: Any?) {
        guard let content = window?.contentViewController, AppointmentEditing.canCreate() else { return }
        let day = state.page == .today ? state.todayShownDay : TodayClock.now
        let bowl: String? = if case .project = state.page { state.projectForNew } else { nil }
        content.presentAsSheet(AppointmentEditSheetController(mode: .create(day: day, bowl: bowl)))
    }

    /// The form open on this window (debug driver).
    var appointmentEditSheet: AppointmentEditSheetController? {
        window?.contentViewController?.presentedViewControllers?.compactMap { $0 as? AppointmentEditSheetController }.first
    }
}

#if DEBUG
/// The debug driver's commands for the form (`DebugDriver`), on test data only (the appointments in memory):
/// `edit-appointment [field=value;…][;save|;save=future]` opens Edit Appointment on the appointment open (or takes the
/// form open), sets the fields (`AppointmentEditSheetController.debugSet`) and saves; `new-appointment [field=value;…][;save]`
/// the same for New Appointment (into the bowl open); `delete-appointment [this|future]` deletes the appointment open
/// through the form; `edit-appointment-close` closes the form.
@MainActor
enum AppointmentEditDriver {
    static func run(_ command: String, _ argument: String, controller: MainWindowController) {
        guard DataLocation.testFolder != nil else {
            DebugDriver.log("\(command): test data only")
            return
        }
        var fields: [String: String] = [:]
        var save: EditSpan?
        for piece in argument.components(separatedBy: ";") where !piece.isEmpty {
            let pair = piece.split(separator: "=", maxSplits: 1).map(String.init)
            if pair[0] == "save" {
                save = pair.count > 1 && pair[1] == "future" ? .futureEvents : .thisEvent
            } else if pair.count == 2 {
                fields[pair[0]] = pair[1]
            }
        }
        switch command {
        case "edit-appointment-close":
            controller.appointmentEditSheet?.dismiss(nil)
            return
        case "delete-appointment":
            guard let appointment = controller.state.openAppointment else { DebugDriver.log("delete-appointment: no appointment open"); return }
            let sheet = controller.appointmentEditSheet ?? open(.edit(appointment), controller: controller)
            sheet.delete(argument == "future" ? .futureEvents : .thisEvent)
            DebugDriver.log("delete-appointment: open=\(controller.state.openAppointment?.title ?? "-") links=\(AppointmentLinks.shared.ledger.notes.values.filter { $0.ref != nil }.count)")
            return
        case "new-appointment":
            let bowl: String? = if case .project = controller.state.page { controller.state.projectForNew } else { nil }
            let sheet = controller.appointmentEditSheet ?? open(.create(day: controller.state.todayShownDay, bowl: bowl), controller: controller)
            sheet.onSaved = { created in
                DebugDriver.log("new-appointment: saved \(created.title) \(created.start) bowl=\(AppointmentLinks.shared.bowl(for: created) ?? "-")")
            }
            finish(sheet, fields: fields, save: save, command: command)
        default:
            guard let appointment = controller.state.openAppointment else { DebugDriver.log("edit-appointment: no appointment open"); return }
            if controller.appointmentEditSheet == nil {
                controller.editAppointment(appointment)
            }
            guard let sheet = controller.appointmentEditSheet else { DebugDriver.log("edit-appointment: not editable"); return }
            finish(sheet, fields: fields, save: save, command: command)
        }
    }

    private static func open(_ mode: AppointmentEditSheetController.Mode, controller: MainWindowController) -> AppointmentEditSheetController {
        let sheet = AppointmentEditSheetController(mode: mode)
        if case .edit(let appointment) = mode {
            let state = controller.state
            sheet.onDeleted = { if state.openAppointment?.key == appointment.key { state.openAppointment = nil } }
        }
        controller.window?.contentViewController?.presentAsSheet(sheet)
        return sheet
    }

    private static func finish(_ sheet: AppointmentEditSheetController, fields: [String: String], save: EditSpan?, command: String) {
        DebugDriver.log("\(command): \(sheet.debugSet(fields))")
        if let save { sheet.debugSave(span: save) }
    }
}
#endif
