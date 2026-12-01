import AppKit

/// Calendars & To-dos, in the sections of the iPhone's area: the account of Reminders and Calendar (access, which list
/// goes into which bowl with the preview before a list's first run, the bowl's list for new to-dos, the calendars that
/// show), the sync's status with Review of paused deletions, and the to-dos' own settings. What it shows and does is
/// `CalendarsTodosSettingsModel`, shared with iPhone and iPad.
final class CalendarsTodosSettingsPane: SettingsPane {
    private let model = CalendarsTodosSettingsModel()

    private let remindersAccess = NSStackView.vertical([], spacing: 6)
    private let listStack = NSStackView.vertical([], spacing: 8)
    private var listsRow: NSGridRow?
    private let calendarStack = NSStackView.vertical([], spacing: 6)
    private var shownLists: [TodoListRow] = []
    private var shownPrimaries: [PrimaryListRow] = []
    private var shownCalendars: [CalendarRow] = []
    private var shownReminderAccess: ReminderAccess?
    private var shownCalendarAccess: CalendarAccess.Status?

    private var syncStatus: (row: NSGridRow, label: NSTextField)?
    private var heldNote: (row: NSGridRow, label: NSTextField)?
    private let pauseStack = NSStackView.vertical([], spacing: 6)
    private var pauseRow: NSGridRow?
    private var syncNowRow: NSGridRow?
    private var shownPauses: [PauseRow] = []

    /// "To-do Reminders" (`TodoReminders.enabledKey`, on by default): the notifications of to-dos with a reminder.
    private lazy var todoReminders = SettingsCheckbox("To-do Reminders") { on in
        TodoReminderScheduler.shared.setEnabled(on)
    }
    private var todoRemindersNote: (row: NSGridRow, label: NSTextField)?
    private lazy var openNotifications = NSButton.push("Open System Settings…") { ReminderPicker.openNotificationSettings() }
    private var openNotificationsRow: NSGridRow?
    /// Today's evening on this Mac (`TodaySettings`): when the day ends (18:00–23:30) and whether "Still Open Today"
    /// shows two hours before.
    private lazy var dayEndsAt = SettingsPopUp { index in
        guard TodaySettings.dayEndChoices.indices.contains(index) else { return }
        TodaySettings.setDayEndsAt(TodaySettings.dayEndChoices[index])
    }
    private lazy var eveningReview = SettingsCheckbox("Evening Review") { on in
        TodaySettings.setEveningReview(on)
    }

    private var bowls: [BowlChoice] { BowlChoice.available(Library.shared.projects) }

    override func build() {
        form.section("Reminders & Calendar")
        form.row("Reminders", remindersAccess, top: true)
        listsRow = form.row("To-do Lists", listStack, top: true)
        form.row("Calendars", calendarStack, top: true)
        form.note("Appointments of calendars turned off are not shown in Today, bowls, widgets and meeting alerts.")

        form.section("Sync")
        syncStatus = form.note()
        heldNote = form.note()
        pauseRow = form.row("", pauseStack, top: true)
        pauseRow?.isHidden = true
        heldNote?.row.isHidden = true
        syncNowRow = form.row("", NSButton.push("Sync Now") { [weak self] in
            Task { @MainActor in await self?.model.syncNow() }
        })

        form.section("To-dos")
        form.row("", todoReminders)
        openNotificationsRow = form.row("", openNotifications)
        todoRemindersNote = form.note()
        form.row("Day Ends At", dayEndsAt)
        form.row("", eveningReview)
        form.note("Two hours before the day ends, Today shows what is still open with Move to Tomorrow. On this Mac.")
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        Task { @MainActor [weak self] in await self?.model.reload() }
    }

    override func render() {
        var changed = false
        changed = renderReminders() || changed
        changed = renderLists() || changed
        changed = renderCalendars() || changed
        changed = renderSync() || changed
        changed = renderTodos() || changed
        if changed { contentChanged() }
    }

    // MARK: Reminders

    private func renderReminders() -> Bool {
        let access = model.remindersAccess
        guard access != shownReminderAccess else { return false }
        shownReminderAccess = access
        switch access {
        case .granted:
            remindersAccess.setViews([SettingsForm.footnote(String(localized: "To-dos of a bowl stay in step with the list you choose for it, both ways. Lists left on Not Synced stay as they are."))], in: .leading)
        case .notDetermined:
            remindersAccess.setViews([
                NSButton.push("Allow Access…") { [weak self] in Task { @MainActor in await self?.model.allowReminders() } },
                SettingsForm.footnote(String(localized: "Needed to sync to-dos with your lists.")),
            ], in: .leading)
        case .denied:
            remindersAccess.setViews([
                SettingsForm.footnote(String(localized: "Porridge has no access to Reminders. Allow it in System Settings › Privacy & Security › Reminders."), color: .brandDangerText),
                NSButton.push("Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
                },
            ], in: .leading)
        }
        listsRow?.isHidden = access != .granted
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

    // MARK: Calendars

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

    // MARK: Sync

    private func renderSync() -> Bool {
        var changed = false
        let synced = !model.sync.syncedLists(account: CalendarsTodosSettingsModel.account).isEmpty
        let line = synced ? (model.statusLine ?? String(localized: "Not synced yet.")) : String(localized: "Choose a list for a bowl or the Inbox to sync its to-dos.")
        if syncStatus?.label.stringValue != line {
            syncStatus?.label.stringValue = line
            syncStatus?.label.textColor = model.remindersAccess == .denied && synced ? .brandDangerText : .secondaryLabelColor
            changed = true
        }
        let held = model.heldNote
        if heldNote?.row.isHidden != (held == nil) || heldNote?.label.stringValue != (held ?? "") {
            heldNote?.label.stringValue = held ?? ""
            heldNote?.row.isHidden = held == nil
            changed = true
        }
        if syncNowRow?.isHidden == synced {
            syncNowRow?.isHidden = !synced
            changed = true
        }
        let pauses = model.pauseRows
        if pauses != shownPauses {
            shownPauses = pauses
            pauseStack.setViews(pauses.map { row in
                let label = SettingsForm.footnote(row.text, color: .brandDangerText)
                let review = NSButton.push("Review…") { [weak self] in self?.review(row) }
                return NSStackView.vertical([label, review], spacing: 4)
            }, in: .leading)
            pauseRow?.isHidden = pauses.isEmpty
            changed = true
        }
        return changed
    }

    /// Review of a paused list: what would be deleted, then Keep All or Delete.
    private func review(_ row: PauseRow) {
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
            if delete { self?.model.deletePaused(row) } else { self?.model.keepPaused(row) }
        }
    }

    // MARK: To-dos

    private func renderTodos() -> Bool {
        todoReminders.isOn = TodoReminders.isEnabled
        let denied = TodoReminders.isEnabled && TodoReminderScheduler.shared.permission == .denied
        let reminderLine = denied ? String(localized: "Notifications are off for Porridge. Allow them in System Settings to be reminded.")
            : String(localized: "A notification at the time you chose with Remind Me, with Mark as Done and Tomorrow.")
        var changed = false
        if todoRemindersNote?.label.stringValue != reminderLine || openNotificationsRow?.isHidden == denied {
            todoRemindersNote?.label.stringValue = reminderLine
            todoRemindersNote?.label.textColor = denied ? .brandDangerText : .secondaryLabelColor
            openNotificationsRow?.isHidden = !denied
            changed = true
        }
        let today = TodaySettings.current
        dayEndsAt.set(TodaySettings.dayEndChoices.map { TodaySettings.timeTitle($0) }, selected: TodaySettings.dayEndChoices.firstIndex(of: today.dayEndsAt))
        eveningReview.isOn = today.eveningReview
        return changed
    }
}
