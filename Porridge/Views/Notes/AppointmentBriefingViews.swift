import SwiftUI

/// The appointment page's section "Briefing" (`AppointmentPage`), built as a note's Summary tab
/// (`NoteDetailView.summaryTab`; owner, 2026-12-02: "Briefing nicht per Popup erstellen sondern per Button im
/// Appointment ähnlich dem Summarize in Notes etc."): without a briefing the sparkles, a line what it does and
/// "Prepare Briefing" as "Summarize"; while it is written the summaries' waiting card (`SummarizingCard`) with the
/// model's state and Cancel; then the briefing's text, selectable, with its options (Update Briefing, Copy) where a
/// summary has its own, and a grey line under it: "Saved in the appointment's notes", or why it could not be with
/// "Copy" and "Save as Note", or that it is kept as a note. Its failure is said by the page ("Briefing Failed").
struct AppointmentBriefingSection: View {
    let appointment: CalendarAppointment
    let run: AppointmentBriefingRun
    /// The linked entries it is written from.
    let sourceCount: Int
    /// The briefing in the appointment's notes (`BriefingBlock`).
    let savedText: String?
    /// The briefing note linked to it ("Save as Note"), where nothing is in its notes.
    let note: Note?
    /// Prepare Briefing / Update Briefing may run (something linked to write it from).
    let canPrepare: Bool
    var onPrepare: () -> Void
    var onSaveAsNote: (String) -> Void

    @State private var copied = false

    private var model: SummaryModel { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListHeader(title: String(localized: "Briefing"), tint: .brandNavy)
            content
                .padding(.vertical, Space.s)
        }
        // `.contain`: the section keeps its own identifier without covering those of its parts (the button, the
        // waiting card, the text, the options), which UI tests and VoiceOver reach one by one.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("AppointmentBriefingSection")
        .onChange(of: run.phase) { copied = false }
    }

    @ViewBuilder
    private var content: some View {
        if case .writing(let status) = run.phase {
            VStack(spacing: Space.s) {
                SummarizingCard(message: writingMessage, status: status, model: model.label)
                    .padding(.bottom, -Space.l)
                Button(String(localized: "Cancel"), role: .cancel) { run.cancel() }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.readable)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("BriefingCancel")
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("BriefingWriting")
        } else if let result = run.result {
            briefing(result.text) {
                if result.isSaved {
                    caption(AppointmentBriefing.savedLine)
                } else {
                    if let reason = result.reason { caption(reason) }
                    fallbackActions(result.text)
                }
                caption(String(localized: "Created with \(result.model)"))
            }
        } else if let savedText {
            briefing(savedText) { caption(AppointmentBriefing.savedLine) }
        } else if let note, !note.text.isEmpty {
            briefing(note.text) { caption(AppointmentBriefing.noteLine) }
        } else {
            empty
        }
    }

    private var writingMessage: String {
        sourceCount == 1
            ? String(localized: "Writing a briefing for “\(appointment.title)” from 1 linked entry.")
            : String(localized: "Writing a briefing for “\(appointment.title)” from \(sourceCount) linked entries.")
    }

    /// As a note's Summary tab before its first summary.
    private var empty: some View {
        VStack(spacing: Space.l) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundStyle(Color.brandSkyText)
                .accessibilityHidden(true)
            Text("Let AI prepare a briefing for this appointment from its linked entries.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onPrepare) {
                // Longer than "Summarize": at the largest text sizes it takes two lines rather than being cut
                // ("Prepare Br…"); the style's one line (`ChunkyButtonStyle`) stays for the shorter buttons.
                Label(AppointmentBriefing.actionTitle(updating: false), systemImage: "sparkles")
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(ChunkyButtonStyle())
            .disabled(!canPrepare)
            .accessibilityIdentifier("AppointmentBriefingButton")
            if let hint = model.sendsHint(String(localized: "text of the linked entries", comment: "What a cloud model is sent: “The … goes to your server.”")) {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.l)
    }

    /// The text with its options beside it, as a summary's, and the lines under it.
    private func briefing(_ text: String, @ViewBuilder lines: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("AppointmentBriefingText")
                Menu {
                    if canPrepare {
                        Button(action: onPrepare) {
                            Label(AppointmentBriefing.actionTitle(updating: true), systemImage: "sparkles")
                        }
                    }
                    Button { copy(text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(Color.brandNavy)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Briefing Options")
                .accessibilityIdentifier("BriefingOptions")
            }
            VStack(alignment: .leading, spacing: Space.xs) { lines() }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Where it could not go into the appointment's notes: two small actions under the reason.
    private func fallbackActions(_ text: String) -> some View {
        WrapLayout(spacing: Space.l, lineSpacing: Space.xs) {
            Button { copy(text) } label: {
                Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .accessibilityIdentifier("BriefingCopy")
            Button { onSaveAsNote(text) } label: {
                Label("Save as Note", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("BriefingSaveAsNote")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.brandSkyText)
        .buttonStyle(.plain)
        .frame(minHeight: 44)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copied = true
    }
}
