import AppKit

/// Calendars & To-dos, in the sections of the iPhone's page (owner, 2026-12-03: "Die Settings für Calender und todo
/// sollten auf einer seite zusammengefügt sein, aber aufgebaut wie bei todos mit untermenü"; two tabs from 2026-12-02).
/// The iPhone's rows lead to an account's page; a tab of the Mac's settings has no pages, so each account's rows are
/// right in the tab, in the same order: Calendars (Apple's with the access to them, then each CalDAV account's under
/// its name), Reminders (access, which list goes into which bowl with the preview before a list's first run, the
/// bowl's list for new to-dos), CalDAV Accounts (added, checked and removed here), each with its sync's status and
/// Review of paused deletions under its lists, and the to-dos' own settings. The sync runs by itself once a list goes
/// into a bowl or the Inbox (owner, 2026-12-02: no "Sync" section and no Sync Now any more). What it shows and does is
/// `CalendarsTodosSettingsModel`, shared with iPhone and iPad.
final class CalendarsTodosSettingsPane: SettingsPane {
    private let model = CalendarsTodosSettingsModel()

    private let calendarStack = NSStackView.vertical([], spacing: 6)
    private var shownCalendars: [CalendarRow] = []
    private var shownCalendarAccess: CalendarAccess.Status?
    /// Each CalDAV account's calendars under its name.
    private let caldavCalendarStack = NSStackView.vertical([], spacing: 14)
    private var caldavCalendarsRow: NSGridRow?
    private var shownCalDAVCalendars: [String]?

    private let remindersAccess = NSStackView.vertical([], spacing: 6)
    /// Hidden with access: the row would hold nothing, the lists follow at once.
    private var remindersAccessRow: NSGridRow?
    private let listStack = NSStackView.vertical([], spacing: Space.s)
    private var listsRow: NSGridRow?
    private var shownLists: [TodoListRow] = []
    private var shownPrimaries: [PrimaryListRow] = []
    private var shownReminderAccess: ReminderAccess?

    private var syncStatus: (row: NSGridRow, label: NSTextField)?
    private var heldNote: (row: NSGridRow, label: NSTextField)?
    private let pauseStack = NSStackView.vertical([], spacing: 6)
    private var pauseRow: NSGridRow?
    private var shownPauses: [PauseRow] = []

    /// "To-do Reminders" (`TodoReminders.enabledKey`, on by default): the notifications of to-dos with a reminder.
    private lazy var todoReminders = SettingsCheckbox(String(localized: "To-do Reminders")) { on in
        TodoReminderScheduler.shared.setEnabled(on)
    }
    private var todoRemindersNote: (row: NSGridRow, label: NSTextField)?
    private lazy var openNotifications = NSButton.push(String(localized: "Open System Settings")) { ReminderPicker.openNotificationSettings() }
    private var openNotificationsRow: NSGridRow?
    /// Today's evening on this Mac (`TodaySettings`): when the day ends (18:00–23:30) and whether "Still Open Today"
    /// shows two hours before.
    private lazy var dayEndsAt = SettingsPopUp { index in
        guard TodaySettings.dayEndChoices.indices.contains(index) else { return }
        TodaySettings.setDayEndsAt(TodaySettings.dayEndChoices[index])
    }
    private lazy var eveningReview = SettingsCheckbox(String(localized: "Evening Review")) { on in
        TodaySettings.setEveningReview(on)
    }

    private var bowls: [BowlChoice] { BowlChoice.available(Library.shared.projects) }

    /// The CalDAV accounts: each with its server, its lists and what can be done with it.
    private let caldavStack = NSStackView.vertical([], spacing: 14)
    private var caldavModels: [String: CalendarsTodosSettingsModel] = [:]
    /// nil until the accounts are first drawn: with none, an empty signature still draws "Add CalDAV Account".
    private var shownCalDAV: [String]?
    private var passwords: [String: String] = [:]
    private var problems: [String: String] = [:]
    /// Each CalDAV account's status lines and pauses inside its block, filled by `renderCalDAVStatus` (without
    /// building the block again when only the status changed).
    private var caldavStatusStacks: [String: NSStackView] = [:]
    private var shownCalDAVStatus: [String: [String]] = [:]

    private var orderedCalDAV: [CalendarsTodosSettingsModel] {
        model.sync.caldavAccounts.compactMap { caldavModels[$0.id] }
    }

    override func build() {
        form.section(String(localized: "Calendars"))
        form.row(String(localized: "Calendars"), calendarStack, top: true)
        caldavCalendarsRow = form.row("CalDAV", caldavCalendarStack, top: true)
        caldavCalendarsRow?.isHidden = true

        form.section(String(localized: "Reminders"))
        remindersAccessRow = form.row("", remindersAccess, top: true)
        listsRow = form.row(String(localized: "To-do Lists"), listStack, top: true)
        syncStatus = form.note()
        heldNote = form.note()
        pauseRow = form.row("", pauseStack, top: true)
        pauseRow?.isHidden = true
        heldNote?.row.isHidden = true

        form.section(String(localized: "CalDAV Accounts"))
        form.row(String(localized: "Accounts"), caldavStack, top: true)

        form.section(String(localized: "To-dos"))
        form.row("", todoReminders)
        openNotificationsRow = form.row("", openNotifications)
        todoRemindersNote = form.note()
        form.row(String(localized: "Day Ends At"), dayEndsAt)
        form.row("", eveningReview)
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
        shownCalDAVCalendars = nil
        render()
    }

    override func render() {
        var changed = false
        changed = renderCalendars() || changed
        changed = renderCalDAVCalendars() || changed
        changed = renderReminders() || changed
        changed = renderLists() || changed
        changed = renderCalDAV() || changed
        changed = renderCalDAVStatus() || changed
        changed = renderSync() || changed
        changed = renderTodos() || changed
        if changed { contentChanged() }
    }

    // MARK: Calendars

    /// Apple's calendars, each with its checkbox, or the access to them.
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
            calendarStack.setViews([NSButton.push(String(localized: "Allow Access")) { [weak self] in Task { @MainActor in await self?.model.allowCalendars() } }], in: .leading)
        case .denied:
            calendarStack.setViews([
                SettingsForm.footnote(String(localized: "Porridge has no access to your calendars. Allow it in System Settings."), color: .brandDangerText),
                NSButton.push(String(localized: "Open System Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                },
            ], in: .leading)
        }
        return true
    }

    /// Each CalDAV account's calendars under its name; the row is hidden while there is no CalDAV account.
    private func renderCalDAVCalendars() -> Bool {
        let signature = orderedCalDAV.map { caldav in
            ([caldav.account, caldav.accountName, caldav.needsPassword ? "pw" : ""]
                + caldav.calendars.map { "\($0.id)=\($0.isVisible)" }).joined(separator: "|")
        }
        guard signature != shownCalDAVCalendars else { return false }
        shownCalDAVCalendars = signature
        caldavCalendarStack.setViews(orderedCalDAV.map(calendarBlock), in: .leading)
        caldavCalendarsRow?.isHidden = signature.isEmpty
        return true
    }

    private func calendarBlock(_ caldav: CalendarsTodosSettingsModel) -> NSView {
        let title = NSTextField.label(caldav.accountName)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var lines: [NSView] = [title]
        if caldav.needsPassword {
            lines.append(SettingsForm.footnote(String(localized: "Enter its password under CalDAV Accounts to show its calendars on this Mac.")))
        } else if caldav.calendars.isEmpty {
            lines.append(SettingsForm.footnote(String(localized: "No calendars found.")))
        } else {
            for calendar in caldav.calendars {
                let box = SettingsCheckbox(calendar.title) { [weak self] on in
                    caldav.setCalendar(calendar.id, visible: on)
                    self?.shownCalDAVCalendars = nil
                    self?.render()
                }
                box.isOn = calendar.isVisible
                box.setAccessibilityLabel(String(localized: "Show \(calendar.title)"))
                lines.append(box)
            }
        }
        return NSStackView.vertical(lines, spacing: 6)
    }

    // MARK: Reminders

    private func renderReminders() -> Bool {
        let access = model.remindersAccess
        guard access != shownReminderAccess else { return false }
        shownReminderAccess = access
        switch access {
        case .granted:
            remindersAccess.setViews([], in: .leading)
        case .notDetermined:
            remindersAccess.setViews([
                NSButton.push(String(localized: "Allow Access")) { [weak self] in Task { @MainActor in await self?.model.allowReminders() } },
            ], in: .leading)
        case .denied:
            remindersAccess.setViews([
                SettingsForm.footnote(String(localized: "Porridge has no access to Reminders. Allow it in System Settings › Privacy & Security › Reminders."), color: .brandDangerText),
                NSButton.push(String(localized: "Open System Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
                },
            ], in: .leading)
        }
        listsRow?.isHidden = access != .granted
        remindersAccessRow?.isHidden = access == .granted
        return true
    }

    // MARK: Lists

    private func renderLists() -> Bool {
        let rows = model.listRows
        let primaries = model.primaryRows(bowls: bowls)
        guard rows != shownLists || primaries != shownPrimaries else { return false }
        shownLists = rows
        shownPrimaries = primaries
        var views: [NSView] = []
        if rows.isEmpty { views.append(SettingsForm.footnote(String(localized: "No lists found in Reminders."))) }
        let bowls = bowls
        for row in rows {
            let options = model.targetOptions(bowls: bowls, current: row.target)
            let popUp = SettingsPopUp { [weak self] index in
                guard options.indices.contains(index) else { return }
                self?.choose(options[index].value, for: row.list)
            }
            popUp.set(options.map(\.title), selected: options.firstIndex { $0.value == row.target })
            popUp.setAccessibilityLabel(row.list.title)
            let title = row.list.sourceTitle.map { "\(row.list.title) (\($0))" } ?? row.list.title
            let label = NSTextField.label(title)
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            views.append(NSStackView.horizontal([label, popUp]))
        }
        for primary in primaries {
            let popUp = SettingsPopUp { [weak self] index in
                guard primary.lists.indices.contains(index) else { return }
                self?.model.setPrimary(primary.lists[index].id, forBowl: primary.bowl)
            }
            popUp.set(primary.lists.map(\.title), selected: primary.lists.firstIndex { $0.id == primary.selected })
            let label = NSTextField.label(String(localized: "New to-dos in “\(primary.bowlName)” go to"), color: .secondaryLabelColor)
            views.append(NSStackView.horizontal([label, popUp]))
        }
        listStack.setViews(views, in: .leading)
        return true
    }

    /// A list's menu was set: a list not synced yet asks with its preview first.
    private func choose(_ target: String, for list: RemoteList) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await model.choose(target, for: list, bowls: bowls)
            guard let pending = model.pending else {
                shownLists = []
                render()
                return
            }
            Alerts.confirm(
                pending.title, message: pending.message, action: String(localized: "Sync"), isDestructive: false,
                in: view.window, cancelled: { [weak self] in
                    self?.model.cancelPending()
                    self?.shownLists = []
                    self?.render()
                }
            ) { [weak self] in
                Task { @MainActor in
                    await self?.model.confirmPending()
                    self?.shownLists = []
                    self?.render()
                }
            }
        }
    }

    // MARK: CalDAV

    private func renderCalDAV() -> Bool {
        let ids = model.sync.caldavAccounts.map(\.id)
        if ids.contains(where: { caldavModels[$0] == nil }) {
            Task { @MainActor [weak self] in await self?.reloadAll() }
        }
        let signature = orderedCalDAV.map { caldav in
            ([caldav.account, caldav.accountName, caldav.serverLine ?? "", caldav.needsPassword ? "pw" : "", problems[caldav.account] ?? ""]
                + caldav.listRows.map { "\($0.list.id)=\($0.target)" }).joined(separator: "|")
        }
        guard signature != shownCalDAV else { return false }
        shownCalDAV = signature
        caldavStatusStacks = [:]
        shownCalDAVStatus = [:]
        var views: [NSView] = orderedCalDAV.map(accountBlock)
        views.append(NSButton.push(String(localized: "Add CalDAV Account")) { [weak self] in
            self?.presentSheet(AddCalDAVAccountSheetController { Task { @MainActor [weak self] in await self?.reloadAll() } })
        })
        caldavStack.setViews(views, in: .leading)
        return true
    }

    private func accountBlock(_ caldav: CalendarsTodosSettingsModel) -> NSView {
        let title = NSTextField.label(caldav.accountName)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var lines: [NSView] = [title]
        if let server = caldav.serverLine { lines.append(SettingsForm.footnote(server)) }
        if caldav.needsPassword {
            lines.append(SettingsForm.footnote(String(localized: "This Mac has no password for \(caldav.accountName). Enter the app password to sync it here.")))
            let field = SettingsSecureField(placeholder: String(localized: "App Password"), width: 220) { [weak self] in self?.passwords[caldav.account] = $0 }
            let save = NSButton.push(String(localized: "Save Password")) { [weak self] in
                guard let self else { return }
                let password = passwords[caldav.account] ?? ""
                Task { @MainActor in
                    self.problems[caldav.account] = await caldav.savePassword(password)
                    self.shownCalDAV = nil
                    self.render()
                }
            }
            lines.append(NSStackView.horizontal([field, save]))
        } else {
            let bowls = bowls
            if caldav.listRows.isEmpty {
                lines.append(SettingsForm.footnote(caldav.statusLine ?? String(localized: "No to-do lists found on the server.")))
            }
            for row in caldav.listRows {
                let options = caldav.targetOptions(bowls: bowls, current: row.target)
                let popUp = SettingsPopUp { [weak self] index in
                    guard options.indices.contains(index) else { return }
                    self?.choose(options[index].value, for: row.list, in: caldav)
                }
                popUp.set(options.map(\.title), selected: options.firstIndex { $0.value == row.target })
                popUp.setAccessibilityLabel(row.list.title)
                lines.append(NSStackView.horizontal([NSTextField.label(row.list.title), popUp]))
            }
            for primary in caldav.primaryRows(bowls: bowls) {
                let popUp = SettingsPopUp { index in
                    guard primary.lists.indices.contains(index) else { return }
                    caldav.setPrimary(primary.lists[index].id, forBowl: primary.bowl)
                }
                popUp.set(primary.lists.map(\.title), selected: primary.lists.firstIndex { $0.id == primary.selected })
                lines.append(NSStackView.horizontal([NSTextField.label(String(localized: "New to-dos in “\(primary.bowlName)” go to"), color: .secondaryLabelColor), popUp]))
            }
            if !caldav.listRows.isEmpty {
                let status = NSStackView.vertical([], spacing: 6)
                caldavStatusStacks[caldav.account] = status
                lines.append(status)
            }
        }
        if let problem = problems[caldav.account] { lines.append(SettingsForm.footnote(problem, color: .brandDangerText)) }
        let check = NSButton.push(String(localized: "Check Connection")) { [weak self] in
            Task { @MainActor in
                let result = await caldav.checkConnection()
                self?.problems[caldav.account] = result
                self?.shownCalDAV = nil
                self?.render()
            }
        }
        let remove = NSButton.push(String(localized: "Remove Account")) { [weak self] in
            Alerts.confirm(
                String(localized: "Remove “\(caldav.accountName)”?"),
                message: String(localized: "Its lists stop syncing. The tasks on the server and the to-dos in Porridge both stay as they are."),
                action: String(localized: "Remove"), in: self?.view.window
            ) {
                caldav.removeAccount()
                self?.caldavModels[caldav.account] = nil
                self?.shownCalDAV = nil
                self?.render()
            }
        }
        lines.append(NSStackView.horizontal(caldav.needsPassword ? [remove] : [check, remove]))
        return NSStackView.vertical(lines, spacing: 6)
    }

    /// A list's menu of a CalDAV account was set: as for Reminders, the preview first for a list not synced yet.
    private func choose(_ target: String, for list: RemoteList, in caldav: CalendarsTodosSettingsModel) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await caldav.choose(target, for: list, bowls: bowls)
            guard let pending = caldav.pending else {
                shownCalDAV = nil
                render()
                return
            }
            Alerts.confirm(
                pending.title, message: pending.message, action: String(localized: "Sync"), isDestructive: false,
                in: view.window, cancelled: { [weak self] in
                    caldav.cancelPending()
                    self?.shownCalDAV = nil
                    self?.render()
                }
            ) { [weak self] in
                Task { @MainActor in
                    await caldav.confirm(pending)
                    self?.shownCalDAV = nil
                    self?.render()
                }
            }
        }
    }

    // MARK: Sync

    /// What is wrong with the sync of Apple's lists, under them: no access, a failed run, another device syncing them,
    /// pauses with Review; nothing while no list of Reminders is synced. A run that goes on or went well says nothing
    /// (owner, 2026-12-03: "settings calenders, hinweis zeile unter Reminder: Synced now entfernen").
    private func renderSync() -> Bool {
        var changed = false
        let synced = !model.sync.syncedLists(account: model.account).isEmpty
        let line = synced ? (remindersProblem ?? "") : ""
        if syncStatus?.label.stringValue != line || syncStatus?.row.isHidden != line.isEmpty {
            syncStatus?.label.stringValue = line
            syncStatus?.label.textColor = .brandDangerText
            syncStatus?.row.isHidden = line.isEmpty
            changed = true
        }
        let held = synced ? model.heldNote : nil
        if heldNote?.row.isHidden != (held == nil) || heldNote?.label.stringValue != (held ?? "") {
            heldNote?.label.stringValue = held ?? ""
            heldNote?.row.isHidden = held == nil
            changed = true
        }
        let pauses = synced ? model.pauseRows : []
        if pauses != shownPauses {
            shownPauses = pauses
            pauseStack.setViews(pauseViews(pauses, in: model), in: .leading)
            pauseRow?.isHidden = pauses.isEmpty
            changed = true
        }
        return changed
    }

    /// No access to Reminders, or why the last run failed (also while the next one runs).
    private var remindersProblem: String? {
        if model.remindersAccess == .denied { return model.statusLine }
        if case .failed(let error) = model.status?.outcome { return CalendarsTodosSettingsModel.problem(error, name: model.accountName) }
        return nil
    }

    /// The status of each CalDAV account's lists, in its block under them.
    private func renderCalDAVStatus() -> Bool {
        var changed = false
        for caldav in orderedCalDAV {
            guard let stack = caldavStatusStacks[caldav.account] else { continue }
            let synced = !caldav.sync.syncedLists(account: caldav.account).isEmpty
            let line = synced ? (caldav.statusLine ?? String(localized: "Not synced yet.")) : nil
            let held = synced ? caldav.heldNote : nil
            let pauses = synced ? caldav.pauseRows : []
            let failing = Self.isFailing(caldav)
            let signature = [line ?? "", held ?? "", failing ? "!" : ""] + pauses.map(\.text)
            guard signature != shownCalDAVStatus[caldav.account] else { continue }
            shownCalDAVStatus[caldav.account] = signature
            var views: [NSView] = []
            if let line { views.append(SettingsForm.footnote(line, color: failing ? .brandDangerText : .secondaryLabelColor)) }
            if let held { views.append(SettingsForm.footnote(held)) }
            views += pauseViews(pauses, in: caldav)
            stack.setViews(views, in: .leading)
            stack.isHidden = views.isEmpty
            changed = true
        }
        return changed
    }

    private static func isFailing(_ item: CalendarsTodosSettingsModel) -> Bool {
        if case .failed = item.status?.outcome { return true }
        return item.isApple && item.remindersAccess == .denied
    }

    private func pauseViews(_ pauses: [PauseRow], in item: CalendarsTodosSettingsModel) -> [NSView] {
        pauses.map { row in
            let label = SettingsForm.footnote(row.text, color: .brandDangerText)
            let review = NSButton.push(String(localized: "Review")) { [weak self] in self?.review(row, in: item) }
            return NSStackView.vertical([label, review], spacing: Space.xs)
        }
    }

    /// Review of a paused list: what would be deleted, then Keep All or Delete.
    private func review(_ row: PauseRow, in item: CalendarsTodosSettingsModel) {
        var lines: [String] = [String(localized: "Several items of “\(row.listTitle)” were deleted at once, so the sync stopped before deleting their counterparts.")]
        if !row.toTrash.isEmpty {
            lines.append(String(localized: "Deleted in Reminders, these to-dos would go to Recently Deleted:") + "\n" + row.toTrash.map { "• " + $0.title }.joined(separator: "\n"))
        }
        if !row.toDelete.isEmpty {
            lines.append(String(localized: "Deleted in Porridge, these reminders would be deleted:") + "\n" + row.toDelete.map { "• " + $0.title }.joined(separator: "\n"))
        }
        Alerts.choose(
            row.text, message: lines.joined(separator: "\n\n"), primary: String(localized: "Keep All"), destructive: String(localized: "Delete"),
            in: view.window
        ) { [weak self] delete in
            if delete { item.deletePaused(row) } else { item.keepPaused(row) }
        }
    }

    // MARK: To-dos

    private func renderTodos() -> Bool {
        todoReminders.isOn = TodoReminders.isEnabled
        let denied = TodoReminders.isEnabled && TodoReminderScheduler.shared.permission == .denied
        // Only while notifications are off: the line says so, in red.
        let reminderLine = denied ? String(localized: "Notifications are off for Porridge. Allow them in System Settings to be reminded.") : ""
        var changed = false
        if todoRemindersNote?.label.stringValue != reminderLine || openNotificationsRow?.isHidden == denied || todoRemindersNote?.row.isHidden == denied {
            todoRemindersNote?.label.stringValue = reminderLine
            todoRemindersNote?.label.textColor = .brandDangerText
            todoRemindersNote?.row.isHidden = !denied
            openNotificationsRow?.isHidden = !denied
            changed = true
        }
        let today = TodaySettings.current
        dayEndsAt.set(TodaySettings.dayEndChoices.map { TodaySettings.timeTitle($0) }, selected: TodaySettings.dayEndChoices.firstIndex(of: today.dayEndsAt))
        eveningReview.isOn = today.eveningReview
        return changed
    }
}
