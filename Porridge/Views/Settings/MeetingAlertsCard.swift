import SwiftUI

/// Settings › Recording: the notification shortly before a meeting, with Record, and which calendars count.
struct MeetingAlertsCard: View {
    @AppStorage(MeetingAlerts.enabledKey) private var enabled = false
    @State private var calendars: [(id: String, title: String, account: String)] = []
    @State private var excluded = MeetingAlerts.excludedCalendars
    @State private var access = CalendarAccess.status

    var body: some View {
        SettingsCard(title: "Meeting Alerts") {
            SettingsToggle("Alert Before Meetings", isOn: Binding(get: { enabled }, set: { switchTo($0) }))
            SettingsFootnote("A notification a minute before an appointment with other people or a video call, with Record. Porridge only reads your calendars.")
            if enabled {
                switch access {
                case .granted:
                    ForEach(calendars, id: \.id) { calendar in
                        CardDivider()
                        SettingsToggle(calendar.title, subtitle: calendar.account.isEmpty ? nil : calendar.account, isOn: Binding(
                            get: { !excluded.contains(calendar.id) },
                            set: { on in
                                if on { excluded.remove(calendar.id) } else { excluded.insert(calendar.id) }
                                MeetingAlerts.excludedCalendars = excluded
                                MeetingAlertScheduler.shared.refresh()
                            }
                        ))
                    }
                case .denied:
                    CardDivider()
                    SettingsFootnote("Calendar access is off. Allow it in the Settings app to get meeting alerts.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(PillButtonStyle())
                case .notDetermined:
                    EmptyView()
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func switchTo(_ on: Bool) {
        enabled = on
        guard on else {
            MeetingAlertScheduler.shared.disable()
            return
        }
        Task {
            await MeetingAlertScheduler.shared.enable()
            reload()
        }
    }

    private func reload() {
        access = CalendarAccess.status
        #if DEBUG
        // Test runs with seeded appointments: their calendars, as if allowed.
        if !TodayCalendar.shared.testCalendars.isEmpty { access = .granted }
        #endif
        // Calendars of CalDAV accounts alert without EventKit's access (with their account as the second line).
        if CalendarHub.hasCalendars { access = .granted }
        // Only the calendars that show (Settings › Calendars & To-dos): a hidden one is not read, so it never alerts.
        calendars = CalendarAccess.eventCalendars().filter { CalendarVisibilityStore.shared.isVisible($0.id) }
        excluded = MeetingAlerts.excludedCalendars
    }
}
