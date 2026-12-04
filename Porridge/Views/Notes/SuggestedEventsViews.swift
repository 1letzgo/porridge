import EventKit
import EventKitUI
import SwiftData
import SwiftUI

/// The appointments of a summary offered for the calendar (`SummaryEvents`), on the summary tab under the suggested
/// to-dos. A tap on one opens the system's "New Event" sheet filled in; the user saves it there (no calendar access is
/// asked for: the sheet runs outside the app). "Add All to Calendar" opens the app's own sheet listing them
/// (`AddAllEventsSheet`); only its "Add to Calendar" writes, after asking once for "add events only" access. Nothing
/// is ever written by itself.
struct SuggestedEventsCard: View {
    let note: Note
    let events: [EventSuggestion]

    @Environment(\.modelContext) private var context
    @State private var showsAll = false
    @State private var editing: EventSuggestion?
    @State private var addingAll = false
    @State private var confirmDismissAll = false

    /// Rows shown before "Show All": a date plan can have dozens.
    private static let collapsedCount = 3

    var body: some View {
        let shown = showsAll ? events : Array(events.prefix(Self.collapsedCount))
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "calendar.badge.plus")
                Text(events.count == 1 ? "Suggested Appointment" : "Suggested Appointments")
            }
            .font(.cardTitle)
            .foregroundStyle(Color.brandNavy)
            .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(shown) { event in row(event) }
            }

            if events.count > Self.collapsedCount {
                Button(showsAll ? "Show Fewer" : "Show All \(events.count)") {
                    withAnimation(.snappy) { showsAll.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brandNavy)
                .frame(minHeight: 44)
                .accessibilityIdentifier("ShowAllAppointments")
            }

            HStack(spacing: Space.m) {
                if events.count > 1 {
                    Button { addAll() } label: {
                        Text("Add All to Calendar")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Space.s)
                            .foregroundStyle(Color.brandNavy)
                            .background(Color.brandNavy.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("AddAllAppointments")
                } else {
                    Spacer(minLength: 0)
                }
                Button("Dismiss") {
                    if events.count > Self.collapsedCount {
                        confirmDismissAll = true
                    } else {
                        withAnimation(.snappy) { SummaryEvents.mark(events, SummaryEvents.dismissed, on: note, in: context) }
                    }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.horizontal, Space.s)
                .frame(minHeight: 44)
            }
        }
        .padding(Space.cardPadding)
        .background(Color.brandNavy.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.brandNavy.opacity(0.25), lineWidth: 1))
        .sheet(item: $editing) { event in
            EventEditSheet(event: event) { saved in
                editing = nil
                if saved { withAnimation(.snappy) { SummaryEvents.mark([event], SummaryEvents.added, on: note, in: context) } }
            }
            .ignoresSafeArea()
            // Only the sheet's own Cancel and Add close it, so the app knows whether it was added.
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $addingAll) {
            AddAllEventsSheet(note: note, events: events)
        }
        .alert("Dismiss \(events.count) Appointments?", isPresented: $confirmDismissAll) {
            Button("Cancel", role: .cancel) {}
            Button("Dismiss All", role: .destructive) {
                withAnimation(.snappy) { SummaryEvents.mark(events, SummaryEvents.dismissed, on: note, in: context) }
            }
        } message: {
            Text("They are not suggested again. Your calendar is not changed.")
        }
    }

    private func row(_ event: EventSuggestion) -> some View {
        Button { editing = event } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Image(systemName: "calendar")
                    .font(.body)
                    .foregroundStyle(Color.brandNavy)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(event.title)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text([SummaryEvents.whenText(event), event.location].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: Space.s)
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .foregroundStyle(Color.brandNavy)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { editing = event } label: { Label("Add to Calendar", systemImage: "calendar.badge.plus") }
            Button { dismiss(event) } label: { Label("Dismiss", systemImage: "xmark") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SummaryEvents.spoken(event))
        .accessibilityHint("Opens Add to Calendar")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { editing = event }
        .accessibilityAction(named: "Dismiss") { dismiss(event) }
        .accessibilityIdentifier("AppointmentSuggestion")
    }

    private func dismiss(_ event: EventSuggestion) {
        withAnimation(.snappy) { SummaryEvents.mark([event], SummaryEvents.dismissed, on: note, in: context) }
    }

    private func addAll() {
        addingAll = true
    }
}

/// The waiting appointments of an Inbox entry as one navy line under its row (owner, 2026-12-04: "Die Vorschläge
/// daraus, müssen in der inbox als Vorschläge angezeigt werden, ohne die Datei manuell zu öffnen"): `calendar.badge.plus`,
/// the first one's title and time, "2 more". A tap opens them (`SuggestedEventsSheet`), where each is added through
/// the system's sheet or dismissed as on the summary tab.
struct EventSuggestionLine: View {
    let events: [EventSuggestion]
    var action: () -> Void

    var body: some View {
        if let line = SummaryEvents.inboxLine(events) {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Image(systemName: "calendar.badge.plus").imageScale(.small)
                    Text(line.text).lineLimit(1)
                    if let more = line.more {
                        Text(more).lineLimit(1).fixedSize().foregroundStyle(.secondary)
                    }
                }
                .font(.rowMeta.weight(.semibold))
                .foregroundStyle(Color.brandNavy.readable)
                .padding(.vertical, Space.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -Space.xs)
            .accessibilityLabel(SummaryEvents.inboxSpoken(events))
            .accessibilityHint("Shows the suggested appointments")
            .accessibilityIdentifier("InboxAppointmentSuggestion")
        }
    }
}

/// The appointments an Inbox entry's summary suggests, from its row (`EventSuggestionLine`), its long press or
/// VoiceOver: the summary tab's card (`SuggestedEventsCard`) with the entry's name above it, without opening the entry.
/// It closes by itself once nothing waits any more.
struct SuggestedEventsSheet: View {
    let note: Note
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let events = note.pendingEventSuggestions
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Label(note.displayTitle, systemImage: note.kindSymbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if !events.isEmpty {
                        SuggestedEventsCard(note: note, events: events)
                    }
                }
                .padding(.horizontal, Space.pageMargin)
                .padding(.vertical, Space.m)
            }
            .navigationTitle(events.count == 1 ? "Suggested Appointment" : "Suggested Appointments")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("SuggestedAppointmentsDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: events.isEmpty) { _, isEmpty in
            guard isEmpty else { return }
            // After the system's sheet or the Add All sheet has gone.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if note.pendingEventSuggestions.isEmpty { dismiss() }
            }
        }
    }
}

/// The system's "New Event" sheet, filled in with the suggestion. The store is a fresh one without any access: since
/// iOS 17 the sheet runs outside the app and saves on its own, so no permission is asked for.
struct EventEditSheet: UIViewControllerRepresentable {
    let event: EventSuggestion
    let done: (_ saved: Bool) -> Void

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let new = EKEvent(eventStore: store)
        new.title = event.title
        new.isAllDay = event.isAllDay
        new.startDate = event.start
        // All day: EventKit's end is the last day, not the day after.
        new.endDate = event.isAllDay ? event.lastDay() : event.end
        new.location = event.location
        new.notes = event.notes
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = new
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            done(action == .saved)
        }
    }
}
