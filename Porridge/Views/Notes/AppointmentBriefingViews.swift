import SwiftData
import SwiftUI

/// "Prepare Briefing" / "Update Briefing" of an appointment (`AppointmentBriefing`), from its page, its ⋯ More and its
/// row's menu: the sheet waits for the model (Cancel stops it), then shows the briefing; only "Save to Appointment"
/// writes it into the appointment's notes. Where the appointment cannot be changed the sheet offers Copy and Save as
/// Note instead; the note opens once the sheet is gone.
struct AppointmentBriefingFlow: ViewModifier {
    let appointment: CalendarAppointment
    /// Every entry: those linked to the appointment are found among them when it runs.
    let notes: [Note]
    /// Where a briefing note goes when the appointment has no bowl (the bowl open; nil: the Inbox).
    let fallbackBowl: String?
    @Binding var isAsked: Bool
    /// Saved to the appointment: the appointment as it is now.
    var onSaved: (CalendarAppointment) -> Void

    @Environment(\.openNote) private var openNote
    @State private var made: UUID?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isAsked, onDismiss: {
                guard let made else { return }
                self.made = nil
                openNote(made)
            }) {
                AppointmentBriefingSheet(appointment: appointment, notes: notes, fallbackBowl: fallbackBowl,
                                         onSaved: onSaved, onNote: { made = $0 })
            }
    }
}

extension View {
    func appointmentBriefing(_ appointment: CalendarAppointment, notes: [Note], fallbackBowl: String?, isAsked: Binding<Bool>,
                             onSaved: @escaping (CalendarAppointment) -> Void) -> some View {
        modifier(AppointmentBriefingFlow(appointment: appointment, notes: notes, fallbackBowl: fallbackBowl, isAsked: isAsked, onSaved: onSaved))
    }
}

/// The briefing's sheet: while it is written the summaries' waiting card (`SummarizingCard`) with the model's state;
/// then the briefing to read (selectable) with "Save to Appointment" (with a line when it replaces the briefing saved
/// before, and one when invited people may see the notes), or, where Porridge may not change the appointment, a line
/// why, "Copy" and "Save as Note". Cancel in the bar throughout; a failure is said in the sheet.
struct AppointmentBriefingSheet: View {
    let appointment: CalendarAppointment
    let notes: [Note]
    let fallbackBowl: String?
    var onSaved: (CalendarAppointment) -> Void
    var onNote: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var status: String?
    @State private var failure: String?
    @State private var briefing: String?
    @State private var copied = false
    /// Read from the calendar once, as the sheet opens.
    @State private var editability: AppointmentEditability = .notFound
    @State private var isUpdate = false
    private let model = SummaryModel.current

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let failure {
                        failureView(failure)
                    } else if let briefing {
                        preview(briefing)
                    } else {
                        waiting
                    }
                }
                .padding(.horizontal, Space.pageMargin)
                .padding(.bottom, Space.l)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Color.appBackground)
            .navigationTitle(isUpdate ? String(localized: "Update Briefing") : String(localized: "Prepare Briefing"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(failure == nil ? String(localized: "Cancel") : String(localized: "Done")) { dismiss() }
                        .accessibilityIdentifier("BriefingCancel")
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(failure == nil)
        .accessibilityIdentifier("BriefingSheet")
        // Ends with the sheet: Cancel stops the model.
        .task { await run() }
    }

    private var linked: [Note] { AppointmentLinks.shared.notes(for: appointment, among: notes) }

    private var waiting: some View {
        let count = AppointmentBriefing.sourceNotes(linked).count
        return VStack(spacing: Space.m) {
            SummarizingCard(
                message: count == 1
                    ? String(localized: "Writing a briefing for “\(appointment.title)” from 1 linked entry.")
                    : String(localized: "Writing a briefing for “\(appointment.title)” from \(count) linked entries."),
                status: status, model: model.menuTitle
            )
            if let hint = model.sendsHint("text of the linked entries") {
                Text(hint).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: Space.l) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(Color.brandNavy.readable)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl)
        .accessibilityIdentifier("BriefingFailure")
    }

    @ViewBuilder
    private func preview(_ text: String) -> some View {
        let canSave = editability.canEdit
        ListHeader(title: appointment.title, tint: .brandNavy)
        Text(text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("BriefingText")
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(hints(canSave: canSave), id: \.self) { hint in
                Label(hint, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, Space.s)
        if canSave {
            Button { save(text) } label: {
                Label("Save to Appointment", systemImage: "calendar.badge.checkmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(ChunkyButtonStyle())
            .accessibilityIdentifier("BriefingSave")
        } else {
            Button {
                UIPasteboard.general.string = text
                copied = true
            } label: {
                Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ChunkyButtonStyle())
            .accessibilityIdentifier("BriefingCopy")
            Button { saveAsNote(text) } label: {
                Label("Save as Note", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
            }
            .buttonStyle(ChunkyButtonStyle())
            .accessibilityIdentifier("BriefingSaveAsNote")
        }
    }

    private func hints(canSave: Bool) -> [String] {
        guard canSave else { return [AppointmentBriefing.whyNotSaved(editability)].compactMap { $0 } }
        var hints: [String] = []
        hints.append(isUpdate
            ? String(localized: "Replaces the briefing in the appointment's notes. The rest of its notes stays as it is.")
            : String(localized: "Goes into the appointment's notes in your calendar, after what they say now."))
        if let shared = AppointmentBriefing.sharedNotesHint(appointment) { hints.append(shared) }
        return hints
    }

    private func run() async {
        editability = AppointmentEditing.editor.editability(of: appointment)
        isUpdate = editability.canEdit && AppointmentBriefing.saved(in: appointment) != nil
        do {
            let text = try await AppointmentBriefing.write(for: appointment, linked: linked, model: model) { status = $0 }
            guard !Task.isCancelled else { return }
            briefing = text
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            failure = ChatService.message(for: error, model: model)
        }
    }

    private func save(_ text: String) {
        do {
            let updated = try AppointmentBriefing.save(text, to: appointment)
            onSaved(updated)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func saveAsNote(_ text: String) {
        // The links as they are now (an entry linked meanwhile, a briefing note made on another device).
        let current = (try? context.fetch(FetchDescriptor<Note>())) ?? notes
        let note = AppointmentBriefing.store(text, for: appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: current),
                                             fallbackBowl: fallbackBowl, in: context)
        onNote(note.id)
        dismiss()
    }
}

/// The briefing saved in the appointment's notes, on its page under "Briefing" (selectable, to copy from).
struct AppointmentBriefingSection: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListHeader(title: String(localized: "Briefing"), tint: .brandNavy)
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.s)
                .accessibilityIdentifier("AppointmentBriefingText")
        }
    }
}
