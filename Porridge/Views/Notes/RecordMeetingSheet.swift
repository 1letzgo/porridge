import SwiftUI

/// Today's appointments; picking one starts a recording named after it. the "New Meeting" card on top starts one without.
struct RecordMeetingSheet: View {
    var onPick: (CalendarAppointment) -> Void
    var onNew: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var status = CalendarAccess.status
    @State private var appointments: [CalendarAppointment] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Space.l) {
                    newMeetingCard
                    switch status {
                    case .granted:
                        if appointments.isEmpty {
                            Text("No appointments in your calendars today.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.top, Space.s)
                        } else {
                            ForEach(appointments) { appointment in
                                row(appointment)
                            }
                        }
                    case .denied:
                        VStack(spacing: Space.m) {
                            Text("Calendar access is off. Allow Porridge to read your calendars to see today's appointments here.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Open Settings", action: openSettings)
                                .buttonStyle(PillButtonStyle())
                        }
                        .padding(.top, Space.s)
                    case .notDetermined:
                        ProgressView().padding(.top, Space.xxl)
                    }
                }
                .padding(Space.pageMargin)
            }
            .background(Color.appGroupedBackground)
            .brandNavigationTitle(String(localized: "Record Meeting"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    /// For meetings that are not in the calendar; on top of the list, in light blue.
    private var newMeetingCard: some View {
        Button {
            dismiss()
            onNew()
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(Color.brandNavy)
                Text("New Meeting")
                    .font(.headline)
                    .foregroundStyle(Color.brandNavy)
                Spacer(minLength: Space.s)
            }
            .chunkyCard(fill: Color.brandSky.opacity(0.35))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Meeting")
    }

    private func load() async {
        if status == .notDetermined {
            _ = await CalendarAccess.requestAccess()
            status = CalendarAccess.status
        }
        // Calendars of CalDAV accounts are read without EventKit's access.
        if CalendarHub.hasCalendars { status = .granted }
        if status == .granted {
            appointments = CalendarAccess.todaysAppointments()
        }
    }

    private func row(_ appointment: CalendarAppointment) -> some View {
        Button {
            dismiss()
            onPick(appointment)
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(appointment.title)
                        .font(.headline)
                        .foregroundStyle(Color.brandNavy)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: Space.s) {
                        if appointment.isAllDay {
                            Text("All day")
                        } else {
                            Text(appointment.start, format: .dateTime.hour().minute())
                            Text("–")
                            Text(appointment.end, format: .dateTime.hour().minute())
                        }
                        Text("·")
                        Text(appointment.calendarName).lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.opacity(0.6))
                }
                Spacer(minLength: Space.s)
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(Color.brandSkyText)
            }
            .chunkyCard()
        }
        .buttonStyle(.plain)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
