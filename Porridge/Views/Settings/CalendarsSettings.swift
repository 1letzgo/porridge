import SwiftUI

// Settings › Calendars & To-dos › Calendars (owner, 2026-12-03: "Die Settings für Calender und todo sollten auf einer
// seite zusammengefügt sein, aber aufgebaut wie bei todos mit untermenü"; from 2026-12-02 to then an area of its own):
// which calendars show in Today, bowls, widgets and meeting alerts (`CalendarVisibility`). The page's section Calendars
// (`CalendarsTodosCards`) has a row per account, Apple's "Calendar" and each CalDAV account by its name, and each row
// leads to the account's calendars (`CalendarListView`), as the section To-do Lists leads to the account's lists. A
// CalDAV account is added, checked and removed under To-do Lists (it brings to-do lists and calendars alike). What it
// shows and does is `CalendarsTodosSettingsModel`.

/// The page of an account's calendars: Apple's with the access to them, or a CalDAV account's as last read; each with
/// its switch. Without a password on this device a CalDAV account's page leads on to the account's page.
struct CalendarListView: View {
    @State private var model: CalendarsTodosSettingsModel
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Environment(\.openListPage) private var openListPage

    /// Apple's calendars (`SyncAccount.appleID`) or a CalDAV account's, by its id.
    init(account: String = SyncAccount.appleID) {
        _model = State(initialValue: CalendarsTodosSettingsModel(account: account))
    }

    /// "Calendar" for Apple's, the CalDAV account's name.
    private var title: String {
        model.isApple ? String(localized: "Calendar") : model.accountName
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xxxl) {
                SettingsCard(title: "Calendars") {
                    if model.needsPassword {
                        SettingsFootnote("This device has no password for \(model.accountName). Enter it on the account’s page to show its calendars here.")
                        CardDivider()
                        SettingsLinkRow(title: "Enter Password") { openListPage(.taskAccount(model.account)) }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("CalendarsEnterPassword")
                    } else {
                        CalendarSwitches(model: model)
                    }
                }
            }
            .padding(.horizontal, Space.pageMargin)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xxxl)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(Color.appBackground)
        .brandNavigationTitle(title)
        .toolbar(usesSystemBars ? .automatic : .hidden, for: .navigationBar)
        .onAppear { Task { await model.reload() } }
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
            if !model.calendars.isEmpty {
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
