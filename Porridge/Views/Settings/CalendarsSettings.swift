import SwiftUI

// Settings › Calendars (owner, 2026-12-02: "Settings: reminders & calendars. Trenne sie in zwei eigene Settings zur
// Auswahl"; until then a part of "Calendars & To-dos"): which calendars show in Today, bowls, widgets and meeting
// alerts (`CalendarVisibility`), Apple's with the access to them, then each CalDAV account's. A CalDAV account is
// added, checked and removed only in Settings › To-dos (it brings to-do lists and calendars alike); here a row leads
// there. What it shows and does is `CalendarsTodosSettingsModel`, as in To-dos.

/// The cards of the area. `showTodos` switches Settings to the To-dos area.
struct CalendarsCards: View {
    let showTodos: () -> Void
    @State private var apple = CalendarsTodosSettingsModel()
    /// The CalDAV accounts' models, by account.
    @State private var others: [String: CalendarsTodosSettingsModel] = [:]
    private let sync = TaskSyncCoordinator.shared

    private var caldavModels: [CalendarsTodosSettingsModel] {
        sync.caldavAccounts.compactMap { others[$0.id] }
    }

    var body: some View {
        SettingsCard(title: "Calendars") {
            CalendarSwitches(model: apple)
        }
        .task { await reload() }
        .onChange(of: sync.caldavAccounts.map(\.id)) { Task { await reload() } }
        // Each CalDAV account's calendars as last read, once this device has its password.
        ForEach(caldavModels, id: \.account) { model in
            SettingsCard(title: model.accountName) {
                if model.needsPassword {
                    SettingsFootnote("Enter its password in To-dos to show its calendars on this device.")
                } else {
                    CalendarSwitches(model: model)
                }
            }
        }
        SettingsCard(title: "CalDAV Accounts") {
            SettingsLinkRow(title: "Manage in To-dos", value: accountsValue, action: showTodos)
                .frame(minHeight: 44)
                .accessibilityIdentifier("CalendarsManageAccounts")
            SettingsFootnote("Servers such as Nextcloud or Fastmail are added and removed in To-dos; their calendars show here.")
        }
    }

    /// "None", "Test Cloud", "2 Accounts".
    private var accountsValue: String {
        let accounts = sync.caldavAccounts
        switch accounts.count {
        case 0: return String(localized: "None")
        case 1: return accounts[0].name
        default: return String(localized: "\(accounts.count) Accounts")
        }
    }

    private func reload() async {
        for account in sync.caldavAccounts where others[account.id] == nil {
            others[account.id] = CalendarsTodosSettingsModel(account: account.id)
        }
        await apple.reload()
        for model in caldavModels { await model.reload() }
    }
}

/// The calendars of an account, each with its switch, or (Apple's) the access to them.
private struct CalendarSwitches: View {
    let model: CalendarsTodosSettingsModel

    var body: some View {
        switch model.calendarAccess {
        case .granted:
            if model.calendars.isEmpty { SettingsFootnote("No calendars found.") }
            ForEach(Array(model.calendars.enumerated()), id: \.element.id) { index, calendar in
                if index > 0 { CardDivider() }
                SettingsToggle(calendar.title, subtitle: calendar.account.isEmpty ? nil : calendar.account, isOn: Binding(
                    get: { calendar.isVisible },
                    set: { model.setCalendar(calendar.id, visible: $0) }
                ))
                .frame(minHeight: 44)
                .accessibilityLabel(Text("Show \(calendar.title)"))
            }
            if model.isApple {
                SettingsFootnote("Appointments of calendars turned off are not shown in Today, bowls, widgets and meeting alerts.")
            }
        case .notDetermined:
            SettingsActionRow(title: "Access to Calendars", subtitle: "Needed to show appointments in Today") {
                Button("Allow Access…") { Task { await model.allowCalendars() } }
            }
        case .denied:
            SettingsFootnote("Porridge has no access to your calendars. Allow it in the Settings app.", isError: true)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PillButtonStyle())
        }
    }
}
