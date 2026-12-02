import SwiftData
import SwiftUI

/// Porridge's own form for an appointment (owner, 2026-12-02: "Wir wollen Kalendereinträge auch bearbeiten können"):
/// the title where the page has it, then "Time" (All-day, Starts, Ends), "Place & Notes" and "Calendar & Alert" under
/// the headers of the appointment's page (`ListHeader`), each a row of the form of its "Actions" (`AppointmentActionRows`:
/// the symbol in its column, a hairline between rows, at least 44 pt high); Delete Appointment at the end. The calendar is
/// written only by Save (a series asks This Event Only or All Future Events) or by Delete after its question; Cancel
/// leaves it as it was. A new appointment (`create`) goes into the calendar chosen and, made on a bowl's page, into
/// that bowl.
struct AppointmentEditSheet: View {
    enum Mode {
        case edit(CalendarAppointment)
        /// A new appointment on that day, filed into the bowl (nil: none).
        case create(day: Date, bowl: String?)
    }

    let mode: Mode
    var onSaved: (CalendarAppointment) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 20
    @State private var draft: AppointmentDraft
    private let original: AppointmentDraft
    private let calendars: [CalendarChoice]
    @State private var askingSpan = false
    @State private var confirmingDelete = false
    @State private var failure: String?

    init(mode: Mode, onSaved: @escaping (CalendarAppointment) -> Void = { _ in }, onDeleted: @escaping () -> Void = {}) {
        self.mode = mode
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        let editor = AppointmentEditing.editor
        let start: AppointmentDraft
        switch mode {
        case .edit(let appointment):
            start = editor.draft(for: appointment) ?? AppointmentDraft(appointment)
        case .create(let day, _):
            start = .new(on: day, now: TodayClock.now, calendarID: editor.defaultCalendarID() ?? "")
        }
        original = start
        _draft = State(initialValue: start)
        calendars = editor.writableCalendars()
    }

    private var appointment: CalendarAppointment? {
        if case .edit(let appointment) = mode { appointment } else { nil }
    }

    private var problem: AppointmentDraft.Problem? { draft.problem() }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    TextField("Title", text: $draft.title, axis: .vertical)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color.brandNavy)
                        .submitLabel(.done)
                        .accessibilityIdentifier("AppointmentEditTitle")

                    section("Time") {
                        row("All-day", systemImage: "sun.max") {
                            Toggle("All-day", isOn: $draft.isAllDay.animation())
                                .labelsHidden()
                                .tint(Color.brandNavy.readable)
                                .accessibilityIdentifier("AppointmentEditAllDay")
                        }
                        Divider()
                        row("Starts", systemImage: "clock") {
                            DatePicker("Starts", selection: $draft.start, displayedComponents: dateParts)
                                .labelsHidden()
                                .accessibilityIdentifier("AppointmentEditStarts")
                        }
                        Divider()
                        row("Ends", systemImage: "clock.badge.checkmark") {
                            DatePicker("Ends", selection: $draft.end, displayedComponents: dateParts)
                                .labelsHidden()
                                .accessibilityIdentifier("AppointmentEditEnds")
                        }
                        if problem == .endsBeforeStart {
                            Text(AppointmentDraft.Problem.endsBeforeStart.message)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .padding(.bottom, Space.s)
                                .accessibilityIdentifier("AppointmentEditProblem")
                        }
                    }

                    section("Place & Notes") {
                        row("Location", systemImage: "mappin.and.ellipse", control: {
                            TextField("Location", text: $draft.location, axis: .vertical)
                                .accessibilityIdentifier("AppointmentEditLocation")
                        }, wide: true)
                        Divider()
                        row("Notes", systemImage: "note.text", control: {
                            TextField("Notes", text: $draft.notes, axis: .vertical)
                                .lineLimit(3...12)
                                .accessibilityIdentifier("AppointmentEditNotes")
                        }, wide: true)
                    }

                    section("Calendar & Alert") {
                        row("Calendar", systemImage: "calendar") {
                            Picker("Calendar", selection: $draft.calendarID) {
                                ForEach(calendars) { calendar in
                                    Text(calendar.title).tag(calendar.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Color.brandNavy.readable)
                            .accessibilityIdentifier("AppointmentEditCalendar")
                        }
                        Divider()
                        row("Alert", systemImage: "bell") {
                            Picker("Alert", selection: $draft.alert) {
                                ForEach(Array(AppointmentAlert.choices(keeping: original.alert).enumerated()), id: \.offset) { _, offset in
                                    Text(AppointmentAlert.title(offset)).tag(offset)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Color.brandNavy.readable)
                            .accessibilityIdentifier("AppointmentEditAlert")
                        }
                    }

                    if appointment != nil {
                        Button { confirmingDelete = true } label: {
                            HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.m) {
                                Image(systemName: "trash").frame(width: symbolWidth)
                                Text("Delete Appointment")
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.vertical, Space.s)
                            .frame(minHeight: Space.minTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, Space.s)
                        .accessibilityIdentifier("AppointmentEditDelete")
                    }
                }
                .padding(.horizontal, Space.pageMargin)
                .padding(.vertical, Space.l)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground)
            .navigationTitle(appointment == nil ? "New Appointment" : "Edit Appointment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("AppointmentEditCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appointment == nil ? "Add" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("AppointmentEditSave")
                }
            }
            // Moving the start keeps the length, as the Calendar app does.
            .onChange(of: draft.start) { old, new in
                draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
            }
            .confirmationDialog("This Is a Repeating Appointment", isPresented: $askingSpan, titleVisibility: .visible) {
                if let appointment {
                    ForEach(EditSpan.forSaving(appointment, original: original, draft: draft), id: \.title) { span in
                        Button(span.title) { commit(span) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save the changes for this event only, or for all future events?")
            }
            .modifier(AppointmentDeleteConfirmation(appointment: appointment, isPresented: $confirmingDelete) {
                onDeleted()
                dismiss()
            })
            .alert("Could Not Save", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: {
                Text(failure ?? "")
            }
        }
        .accessibilityIdentifier("AppointmentEditSheet")
    }

    private var dateParts: DatePickerComponents {
        draft.isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    /// A section under a header of the appointment's page.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ListHeader(title: String(localized: String.LocalizationValue(title)), tint: .brandNavy)
            content()
        }
    }

    /// A row: the symbol in its column, the name, the control at the end (`wide`: the control takes the row instead of
    /// the name, a text field). With the largest text sizes the control goes under the name.
    @ViewBuilder
    private func row<Control: View>(_ title: LocalizedStringKey, systemImage: String, @ViewBuilder control: () -> Control, wide: Bool = false) -> some View {
        let symbol = Image(systemName: systemImage)
            .foregroundStyle(Color.brandNavy.readable)
            .frame(width: symbolWidth)
            .accessibilityHidden(true)
        Group {
            if wide {
                // The symbol by the first line of the text (a field of several lines put it above its text when
                // aligned by baseline).
                HStack(alignment: .top, spacing: Space.m) {
                    symbol
                        .padding(.top, Space.xxs)
                    control()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        symbol
                        // The control carries the same name for VoiceOver.
                        Text(title).accessibilityHidden(true)
                    }
                    control()
                }
            } else {
                HStack(spacing: Space.m) {
                    symbol
                    Text(title)
                        .layoutPriority(1)
                        .accessibilityHidden(true)
                    Spacer(minLength: Space.s)
                    control()
                }
            }
        }
        .padding(.vertical, Space.s)
        .frame(minHeight: Space.minTarget)
    }

    private func save() {
        guard problem == nil else { return }
        switch mode {
        case .create(_, let bowl):
            perform {
                let created = try AppointmentEditing.create(draft, bowl: bowl, in: context)
                onSaved(created)
            }
        case .edit(let appointment):
            guard draft != original else {
                dismiss()
                return
            }
            let spans = EditSpan.forSaving(appointment, original: original, draft: draft)
            if spans.isEmpty { commit(.thisEvent) } else { askingSpan = true }
        }
    }

    private func commit(_ span: EditSpan) {
        guard let appointment else { return }
        perform {
            let updated = try AppointmentEditing.save(appointment, from: original, to: draft, span: span)
            onSaved(updated)
        }
    }

    private func perform(_ body: () throws -> Void) {
        do {
            try body()
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// "Delete Appointment": the question (a series: This Event Only or All Future Events), then the deletion
/// (`AppointmentEditing.delete`: the entries linked to it stay, without the link).
struct AppointmentDeleteConfirmation: ViewModifier {
    let appointment: CalendarAppointment?
    @Binding var isPresented: Bool
    var onDeleted: () -> Void
    @State private var failure: String?

    func body(content: Content) -> some View {
        let spans = appointment.map(EditSpan.forDeleting) ?? []
        return content
            .confirmationDialog(spans.isEmpty ? "Delete This Appointment?" : "Delete This Repeating Appointment?",
                                isPresented: $isPresented, titleVisibility: .visible) {
                if spans.isEmpty {
                    Button("Delete Appointment", role: .destructive) { delete(.thisEvent) }
                } else {
                    ForEach(spans, id: \.title) { span in
                        Button(span.title, role: .destructive) { delete(span) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It is deleted from your calendar. The entries linked to it stay.")
            }
            .alert("Could Not Delete", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: {
                Text(failure ?? "")
            }
    }

    private func delete(_ span: EditSpan) {
        guard let appointment else { return }
        do {
            try AppointmentEditing.delete(appointment, span: span)
            onDeleted()
        } catch {
            failure = error.localizedDescription
        }
    }
}
