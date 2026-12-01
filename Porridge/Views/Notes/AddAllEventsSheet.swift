import SwiftData
import SwiftUI

/// "Add All to Calendar…": every waiting appointment of the summary, each one picked at first and deselectable, the
/// calendar they go into, and "Add to Calendar". Only that button writes, and only then is access asked for, once,
/// as "add events only" (never full access). With full access (Today asked for it) a calendar can be chosen and
/// appointments already in it are skipped; with "add events only" they go into the default calendar.
struct AddAllEventsSheet: View {
    let note: Note
    let events: [EventSuggestion]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var deselected: Set<String> = []
    @State private var access = CalendarAddAccess.current
    @State private var calendars: [CalendarChoice] = []
    @State private var calendarID: String?
    @State private var isAdding = false
    @State private var failure: String?
    @State private var outcome: CalendarAdding.Outcome?

    private var chosen: [EventSuggestion] { CalendarAdding.chosen(events, deselected: deselected) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    calendarRow
                    if access == .denied {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Porridge may not add events to your calendar. You can allow it in Settings, or add each appointment with a tap on it.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                Section {
                    ForEach(events) { event in row(event) }
                } header: {
                    Text(chosen.count == events.count ? "All \(events.count) Appointments" : "\(chosen.count) of \(events.count) Appointments")
                }
            }
            .navigationTitle(chosen.count == 1 ? "Add 1 Appointment" : "Add \(chosen.count) Appointments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            // At the bottom, full width: the title keeps its room, and the one button that writes stands apart.
            .safeAreaInset(edge: .bottom) {
                Button { Task { await add() } } label: {
                    Text("Add to Calendar")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.brandNavy)
                .disabled(chosen.isEmpty || isAdding || access == .denied)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("AddAllConfirm")
            }
            .disabled(isAdding)
            .onAppear(perform: loadCalendars)
            .alert("Not Added", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .alert("Added to Calendar", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(outcome?.message ?? "")
            }
        }
    }

    /// The calendar: a choice with full access, else a line saying where they go.
    @ViewBuilder private var calendarRow: some View {
        if access.canChooseCalendar, !calendars.isEmpty {
            Picker("Calendar", selection: $calendarID) {
                ForEach(calendars) { calendar in
                    Text(calendar.title).tag(Optional(calendar.id))
                }
            }
        } else if access != .denied {
            Label("They are added to your default calendar.", systemImage: "calendar")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ event: EventSuggestion) -> some View {
        let isOn = !deselected.contains(event.key)
        return Button {
            if isOn { deselected.insert(event.key) } else { deselected.remove(event.key) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.brandNavy : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .foregroundStyle(isOn ? .primary : .secondary)
                    Text([SummaryEvents.whenText(event), event.location].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SummaryEvents.spoken(event))
        .accessibilityValue(isOn ? "Selected" : "Not Selected")
        .accessibilityAddTraits([.isButton, .isToggle])
    }

    private func loadCalendars() {
        access = CalendarAddAccess.current
        guard access.canChooseCalendar, let list = EventStoreWriter().calendars() else { return }
        calendars = list.all
        calendarID = list.defaultID ?? list.all.first?.id
    }

    private func add() async {
        isAdding = true
        defer { isAdding = false }
        let writer = EventStoreWriter()
        // Asked once, and only for adding events.
        if access == .notDetermined { access = await writer.requestWriteOnlyAccess() }
        do {
            let result = try CalendarAdding.add(chosen, to: calendarID, access: access, writer: writer)
            CalendarAdding.mark(result, on: note, in: context)
            outcome = result
        } catch let error as CalendarAdding.Failure {
            if error == .denied { access = .denied } else { failure = error.localizedDescription }
        } catch {
            failure = error.localizedDescription
        }
    }
}
