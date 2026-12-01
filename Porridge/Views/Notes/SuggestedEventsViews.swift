import EventKit
import EventKitUI
import QuickLook
import SwiftData
import SwiftUI

/// The appointments of a summary offered for the calendar (`SummaryEvents`), on the summary tab under the suggested
/// to-dos. A tap on one opens the system's "New Event" sheet filled in; the user saves it there (no calendar access is
/// asked for: the sheet runs outside the app). "Add All to Calendar…" hands an .ics file of all of them to the
/// system's preview, whose own "Add All" picks the calendar. Nothing is written to a calendar by the app.
struct SuggestedEventsCard: View {
    let note: Note
    let events: [EventSuggestion]

    @Environment(\.modelContext) private var context
    @State private var showsAll = false
    @State private var editing: EventSuggestion?
    /// The .ics preview closed: whether the user added them can only be asked.
    @State private var askAddedAll: [EventSuggestion] = []
    @State private var confirmDismissAll = false

    /// Rows shown before "Show All": a date plan can have dozens.
    private static let collapsedCount = 3

    var body: some View {
        let shown = showsAll ? events : Array(events.prefix(Self.collapsedCount))
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "calendar.badge.plus")
                Text(events.count == 1 ? "Suggested Appointment" : "Suggested Appointments")
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.brandNavy)
            .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 4) {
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

            HStack(spacing: 12) {
                if events.count > 1 {
                    Button { addAll() } label: {
                        Text("Add All to Calendar…")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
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
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
            }
        }
        .padding(14)
        .background(Color.brandNavy.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.brandNavy.opacity(0.25), lineWidth: 1))
        .sheet(item: $editing) { event in
            EventEditSheet(event: event) { saved in
                editing = nil
                if saved { withAnimation(.snappy) { SummaryEvents.mark([event], SummaryEvents.added, on: note, in: context) } }
            }
            .ignoresSafeArea()
        }
        .confirmationDialog(
            askAddedAll.count == 1 ? "Did you add the appointment to your calendar?" : "Did you add the \(askAddedAll.count) appointments to your calendar?",
            isPresented: Binding(get: { !askAddedAll.isEmpty }, set: { if !$0 { askAddedAll = [] } }),
            titleVisibility: .visible
        ) {
            Button("Mark as Added") {
                let added = askAddedAll
                withAnimation(.snappy) { SummaryEvents.mark(added, SummaryEvents.added, on: note, in: context) }
                askAddedAll = []
            }
            Button("Keep Suggestions", role: .cancel) { askAddedAll = [] }
        }
        .confirmationDialog("Dismiss \(events.count) Appointments?", isPresented: $confirmDismissAll, titleVisibility: .visible) {
            Button("Dismiss All", role: .destructive) {
                withAnimation(.snappy) { SummaryEvents.mark(events, SummaryEvents.dismissed, on: note, in: context) }
            }
        } message: {
            Text("They are not suggested again. Your calendar is not changed.")
        }
    }

    private func row(_ event: EventSuggestion) -> some View {
        Button { editing = event } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "calendar")
                    .font(.body)
                    .foregroundStyle(Color.brandNavy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text([SummaryEvents.whenText(event), event.location].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .foregroundStyle(Color.brandNavy)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { editing = event } label: { Label("Add to Calendar…", systemImage: "calendar.badge.plus") }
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
        let all = events
        guard let url = try? SummaryEvents.icsFile(all, entryID: note.id, name: note.displayTitle.isEmpty ? "Appointments" : note.displayTitle) else { return }
        // The preview says nothing about what the user did there: asked when it closes.
        ICSPreview.present(url) { askAddedAll = all }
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

/// The .ics in the system's preview (Quick Look), which lists the appointments and adds them to a calendar the user
/// picks. Presented by UIKit itself, so the preview has its own bar with Done and its buttons.
@MainActor
final class ICSPreview: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private static var current: ICSPreview?
    private let url: URL
    private let closed: () -> Void

    private init(url: URL, closed: @escaping () -> Void) {
        self.url = url
        self.closed = closed
    }

    static func present(_ url: URL, closed: @escaping () -> Void) {
        guard let top = ExportPresenter.topViewController() else { return }
        let presenter = ICSPreview(url: url, closed: closed)
        current = presenter
        let preview = QLPreviewController()
        preview.dataSource = presenter
        preview.delegate = presenter
        top.present(preview, animated: true)
    }

    nonisolated func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    nonisolated func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        MainActor.assumeIsolated { url as NSURL }
    }

    nonisolated func previewControllerDidDismiss(_ controller: QLPreviewController) {
        MainActor.assumeIsolated {
            closed()
            ICSPreview.current = nil
        }
    }
}
