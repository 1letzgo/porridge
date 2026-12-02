import AppKit

/// Calendars, in the sections of the iPhone's area (owner, 2026-12-02: "Settings: reminders & calendars. Trenne sie in
/// zwei eigene Settings zur Auswahl"; until then a part of "Calendars & To-dos"): which calendars show in Today, bowls,
/// widgets and meeting alerts, Apple's with the access to them, then each CalDAV account's. A CalDAV account is added,
/// checked and removed only in To-dos (`TodosSettingsPane`); a button leads there. What it shows and does is
/// `CalendarsTodosSettingsModel`, shared with iPhone and iPad.
final class CalendarsSettingsPane: SettingsPane {
    private let model = CalendarsTodosSettingsModel()

    private let calendarStack = NSStackView.vertical([], spacing: 6)
    private var shownCalendars: [CalendarRow] = []
    private var shownCalendarAccess: CalendarAccess.Status?

    /// Each CalDAV account's calendars under its name.
    private let caldavStack = NSStackView.vertical([], spacing: 14)
    private var caldavModels: [String: CalendarsTodosSettingsModel] = [:]
    private var shownCalDAV: [String]?

    private var orderedCalDAV: [CalendarsTodosSettingsModel] {
        model.sync.caldavAccounts.compactMap { caldavModels[$0.id] }
    }

    override func build() {
        form.section("Calendars")
        form.row("Calendars", calendarStack, top: true)
        form.note("Appointments of calendars turned off are not shown in Today, bowls, widgets and meeting alerts.")

        form.section("CalDAV Accounts")
        form.row("Calendars", caldavStack, top: true)
        form.row("", NSButton.push("Manage Accounts in To-dos…") { SettingsWindowController.shared.show(tab: "todos") })
        form.note("Servers such as Nextcloud or Fastmail are added and removed in To-dos; their calendars show here.")
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        Task { @MainActor [weak self] in await self?.reloadAll() }
    }

    private func reloadAll() async {
        for account in model.sync.caldavAccounts where caldavModels[account.id] == nil {
            caldavModels[account.id] = CalendarsTodosSettingsModel(account: account.id)
        }
        await model.reload()
        for caldav in orderedCalDAV { await caldav.reload() }
        shownCalDAV = nil
        render()
    }

    override func render() {
        var changed = false
        changed = renderCalendars() || changed
        changed = renderCalDAV() || changed
        if changed { contentChanged() }
    }

    // MARK: Apple's calendars

    private func renderCalendars() -> Bool {
        let access = model.calendarAccess
        let calendars = model.calendars
        guard access != shownCalendarAccess || calendars != shownCalendars else { return false }
        shownCalendarAccess = access
        shownCalendars = calendars
        switch access {
        case .granted:
            let boxes: [NSView] = calendars.map { calendar in
                let title = calendar.account.isEmpty ? calendar.title : "\(calendar.title) (\(calendar.account))"
                let box = SettingsCheckbox(title) { [weak self] on in self?.model.setCalendar(calendar.id, visible: on) }
                box.isOn = calendar.isVisible
                box.setAccessibilityLabel(String(localized: "Show \(calendar.title)"))
                return box
            }
            calendarStack.setViews(boxes.isEmpty ? [SettingsForm.footnote(String(localized: "No calendars found."))] : boxes, in: .leading)
        case .notDetermined:
            calendarStack.setViews([NSButton.push("Allow Access…") { [weak self] in Task { @MainActor in await self?.model.allowCalendars() } }], in: .leading)
        case .denied:
            calendarStack.setViews([
                SettingsForm.footnote(String(localized: "Porridge has no access to your calendars. Allow it in System Settings."), color: .brandDangerText),
                NSButton.push("Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                },
            ], in: .leading)
        }
        return true
    }

    // MARK: CalDAV accounts' calendars

    private func renderCalDAV() -> Bool {
        if model.sync.caldavAccounts.contains(where: { caldavModels[$0.id] == nil }) {
            Task { @MainActor [weak self] in await self?.reloadAll() }
        }
        let signature = orderedCalDAV.map { caldav in
            ([caldav.account, caldav.accountName, caldav.needsPassword ? "pw" : ""]
                + caldav.calendars.map { "\($0.id)=\($0.isVisible)" }).joined(separator: "|")
        }
        guard signature != shownCalDAV else { return false }
        shownCalDAV = signature
        var views: [NSView] = orderedCalDAV.map(accountBlock)
        if views.isEmpty { views = [SettingsForm.footnote(String(localized: "No CalDAV accounts."))] }
        caldavStack.setViews(views, in: .leading)
        return true
    }

    private func accountBlock(_ caldav: CalendarsTodosSettingsModel) -> NSView {
        let title = NSTextField.label(caldav.accountName)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var lines: [NSView] = [title]
        if caldav.needsPassword {
            lines.append(SettingsForm.footnote(String(localized: "Enter its password in To-dos to show its calendars on this Mac.")))
        } else if caldav.calendars.isEmpty {
            lines.append(SettingsForm.footnote(String(localized: "No calendars found.")))
        }
        if !caldav.needsPassword {
            for calendar in caldav.calendars {
                let box = SettingsCheckbox(calendar.title) { [weak self] on in
                    caldav.setCalendar(calendar.id, visible: on)
                    self?.shownCalDAV = nil
                    self?.render()
                }
                box.isOn = calendar.isVisible
                box.setAccessibilityLabel(String(localized: "Show \(calendar.title)"))
                lines.append(box)
            }
        }
        return NSStackView.vertical(lines, spacing: 6)
    }
}
