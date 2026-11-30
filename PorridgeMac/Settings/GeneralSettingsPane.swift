import AppKit

/// General, in the sections of the iPhone's: You (the summaries name the user), Sync (iCloud), Reminders (a one-time
/// import of open reminders into the Inbox), To-dos (the switch of the to-dos' reminders, Today's Day Ends At and
/// Evening Review), Bowls (their order), Note Templates, Hints, Export and About (the version, the
/// acknowledgements). Switching sync takes effect at the next launch; updates come through TestFlight.
final class GeneralSettingsPane: SettingsPane {
    private lazy var nameField = SettingsTextField(placeholder: "Your Name") { name in
        UserDefaults.standard.set(name, forKey: AppSettings.myNameKey)
    }

    private lazy var iCloudSync = SettingsCheckbox("iCloud Sync") { [weak self] on in
        self?.syncTapped(on ? .iCloud : .off)
    }
    /// "Import from Reminders" (`ReminderImporter`): open reminders Porridge does not have become to-dos in the Inbox,
    /// once; under it how the last run went, the progress, or why it cannot run.
    private lazy var importReminders = NSButton.push("Import") { [weak self] in self?.importTapped() }
    private var reminderStatus: (row: NSGridRow, label: NSTextField)?
    /// Sort Bowls By: the order of the sidebar's bowls and the Bowls place (the iPhone has the same setting).
    private lazy var bowlOrder = SettingsPopUp { index in
        guard HomeList.BowlOrder.allCases.indices.contains(index) else { return }
        UserDefaults.standard.set(HomeList.BowlOrder.allCases[index].rawValue, forKey: HomeList.bowlOrderKey)
        Library.shared.setNeedsReload()
    }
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
    private lazy var dailyHint = SettingsCheckbox("Daily Hint in Today") { on in
        UserDefaults.standard.set(on, forKey: DailyHint.enabledKey)
        DailyHints.shared.refresh(notes: Library.shared.notes)
    }

    override func build() {
        // The sections of the iPhone's General, in its order and with its titles: You, Sync, Reminders, To-dos, Bowls, Note
        // Templates, Hints, Export, About.
        form.section("You")
        form.row("Your Name", nameField)
        form.note("Summaries call you by this name.")

        form.section("Sync")
        form.row("", iCloudSync)
        // On, but the store could not be set up with iCloud in this run (`AppContainer.syncProblem`).
        if let problem = AppContainer.syncProblem {
            form.note(problem, color: .brandDangerText)
        }

        form.section("Reminders")
        form.row("Import from Reminders", importReminders)
        reminderStatus = form.note()

        form.section("To-dos")
        form.row("", todoReminders)
        openNotificationsRow = form.row("", openNotifications)
        todoRemindersNote = form.note()
        form.row("Day Ends At", dayEndsAt)
        form.row("", eveningReview)
        form.note("Two hours before the day ends, Today shows what is still open with Move to Tomorrow. On this Mac.")

        form.section("Bowls")
        form.row("Sort Bowls By", bowlOrder)
        form.note("Pinned bowls are always shown first.")

        form.section("Note Templates")
        form.row("Note Templates", NSButton.push("Edit…") { [weak self] in
            self?.presentSheet(NoteTemplatesSheetController())
        })
        form.note("Start notes and to-dos from a template, or insert one into a note.")

        form.section("Hints")
        form.row("", dailyHint)
        form.note("At most one a day, across your devices. Hints you leave alone go quiet for a while.")

        form.section("Export")
        form.row("Export Everything", NSButton.push("Export…") { [weak self] in
            ExportSheetController.export(.everything, title: String(localized: "Export Everything"), in: self?.view.window)
        })
        form.note("A Markdown file for each entry with its attachments and recordings next to it, and all data as JSON, in a folder.")

        form.section("About")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        form.row("Version", NSTextField.label(version, color: .secondaryLabelColor))
        form.row("Acknowledgements", NSButton.push("Show…") { [weak self] in
            self?.presentSheet(AcknowledgementsSheetController())
        })
    }

    override func render() {
        nameField.show(UserDefaults.standard.string(forKey: AppSettings.myNameKey) ?? "")
        iCloudSync.isOn = SyncMode.chosen == .iCloud
        let importer = ReminderImporter.shared
        importReminders.isEnabled = importer.canImport
        let line = importer.statusLine
        let changed = reminderStatus?.row.isHidden != (line == nil) || reminderStatus?.label.stringValue != (line ?? "")
        reminderStatus?.label.stringValue = line ?? ""
        reminderStatus?.label.textColor = importer.statusIsError ? .brandDangerText : .secondaryLabelColor
        reminderStatus?.row.isHidden = line == nil
        if changed { contentChanged() }
        dailyHint.isOn = DailyHint.isEnabled
        todoReminders.isOn = TodoReminders.isEnabled
        let denied = TodoReminders.isEnabled && TodoReminderScheduler.shared.permission == .denied
        let reminderLine = denied ? String(localized: "Notifications are off for Porridge. Allow them in System Settings to be reminded.")
            : String(localized: "A notification at the time you chose with Remind Me, with Mark as Done and Tomorrow.")
        if todoRemindersNote?.label.stringValue != reminderLine || openNotificationsRow?.isHidden == denied {
            todoRemindersNote?.label.stringValue = reminderLine
            todoRemindersNote?.label.textColor = denied ? .brandDangerText : .secondaryLabelColor
            openNotificationsRow?.isHidden = !denied
            contentChanged()
        }
        bowlOrder.set(HomeList.BowlOrder.allCases.map(\.title), selected: HomeList.BowlOrder.allCases.firstIndex(of: HomeList.bowlOrder))
        let today = TodaySettings.current
        dayEndsAt.set(TodaySettings.dayEndChoices.map { TodaySettings.timeTitle($0) }, selected: TodaySettings.dayEndChoices.firstIndex(of: today.dayEndsAt))
        eveningReview.isOn = today.eveningReview
    }

    /// "Import": runs at once, or after "Import N Reminders?" when there are many.
    private func importTapped() {
        Task { @MainActor [weak self] in
            guard case .confirm(let count) = await ReminderImporter.shared.prepare() else { return }
            Alerts.confirm(
                ReminderImporter.confirmTitle(count), message: ReminderImporter.confirmMessage, action: String(localized: "Import"),
                isDestructive: false, in: self?.view.window
            ) {
                Task { await ReminderImporter.shared.confirm() }
            }
        }
    }

    /// Asks before switching sync; the checkbox shows the stored mode until the user confirms.
    private func syncTapped(_ target: SyncMode) {
        render()
        Alerts.confirm(
            target.confirmTitle, message: target.confirmMessage, action: target.confirmAction,
            isDestructive: target == .off, in: view.window
        ) { [weak self] in
            UserDefaults.standard.set(target.rawValue, forKey: SyncMode.key)
            self?.render()
        }
    }
}
