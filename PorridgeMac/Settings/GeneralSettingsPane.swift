import AppKit

/// General, in the sections of the iPhone's: You (the summaries name the user), Sync (iCloud), Reminders (to-dos in
/// Apple's Reminders), Bowls (their order), Note Templates, Hints, Export and About (the version, the
/// acknowledgements). Switching sync takes effect at the next launch; updates come through TestFlight.
final class GeneralSettingsPane: SettingsPane {
    private lazy var nameField = SettingsTextField(placeholder: "Your Name") { name in
        UserDefaults.standard.set(name, forKey: AppSettings.myNameKey)
    }

    private lazy var iCloudSync = SettingsCheckbox("iCloud Sync") { [weak self] on in
        self?.syncTapped(on ? .iCloud : .off)
    }
    /// To-dos in Apple's Reminders (`ReminderSync`), on this Mac, with how the last run went.
    private lazy var reminders = SettingsCheckbox("Sync To-dos with Reminders") { [weak self] on in
        Task { @MainActor in
            await ReminderSync.shared.setEnabled(on)
            self?.render()
        }
    }
    private var reminderStatus: (row: NSGridRow, label: NSTextField)?
    private var resumeRow: NSGridRow?
    private var reviewRow: NSGridRow?
    private var localOnlyRow: NSGridRow?
    /// The lists of Reminders with what each is to Porridge, each with its switch.
    private let reminderLists = NSStackView.vertical([], spacing: 6)
    private var reminderListRows: [NSGridRow] = []
    private var shownListRows: [ReminderListRow] = []
    /// Sort Bowls By: the order of the sidebar's bowls and the Bowls place (the iPhone has the same setting).
    private lazy var bowlOrder = SettingsPopUp { index in
        guard HomeList.BowlOrder.allCases.indices.contains(index) else { return }
        UserDefaults.standard.set(HomeList.BowlOrder.allCases[index].rawValue, forKey: HomeList.bowlOrderKey)
        Library.shared.setNeedsReload()
    }
    private lazy var dailyHint = SettingsCheckbox("Daily Hint in Today") { on in
        UserDefaults.standard.set(on, forKey: DailyHint.enabledKey)
        DailyHints.shared.refresh(notes: Library.shared.notes)
    }

    override func build() {
        // The sections of the iPhone's General, in its order and with its titles: You, Sync, Reminders, Bowls, Note
        // Templates, Hints, Export, About.
        form.section("You")
        form.row("Your Name", nameField)
        form.note("Summaries call you by this name.")

        form.section("Sync")
        form.row("", iCloudSync)

        form.section("Reminders")
        form.row("", reminders)
        reminderStatus = form.note()
        resumeRow = form.row("", NSButton.push("Resume") { ReminderSync.shared.resume() })
        reviewRow = form.row("", NSButton.push("Review…") { ReminderSync.shared.reviewImport() })
        localOnlyRow = form.note(ReminderSync.localOnlyNote).row
        reminderListRows.append(form.row("Lists", reminderLists, top: true))
        reminderListRows.append(form.note("A list switched off stays in Reminders: nothing of it comes into Porridge, and a bowl's to-dos no longer go there.").row)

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
        let sync = ReminderSync.shared
        reminders.isOn = sync.isEnabled
        reminders.isEnabled = sync.status != .unavailable
        let line = sync.statusLine()
        let hidden = (
            status: line == nil, resume: !sync.canResume, review: !sync.isImportPending,
            localOnly: !(sync.isEnabled && SyncMode.chosen != .iCloud), lists: !(sync.isEnabled && !sync.listRows.isEmpty)
        )
        var changed = reminderStatus?.row.isHidden != hidden.status || resumeRow?.isHidden != hidden.resume
            || reviewRow?.isHidden != hidden.review || localOnlyRow?.isHidden != hidden.localOnly
            || reminderListRows.first?.isHidden != hidden.lists
        reminderStatus?.label.stringValue = line ?? ""
        reminderStatus?.row.isHidden = hidden.status
        resumeRow?.isHidden = hidden.resume
        reviewRow?.isHidden = hidden.review
        localOnlyRow?.isHidden = hidden.localOnly
        reminderListRows.forEach { $0.isHidden = hidden.lists }
        if sync.listRows != shownListRows {
            shownListRows = sync.listRows
            reminderLists.setViews(sync.listRows.map { row in
                let box = SettingsCheckbox("\(row.title) · \(row.detail)") { on in ReminderSync.shared.setList(row, on: on) }
                box.isOn = row.isOn
                return box
            }, in: .top)
            changed = true
        }
        if changed { contentChanged() }
        dailyHint.isOn = DailyHint.isEnabled
        bowlOrder.set(HomeList.BowlOrder.allCases.map(\.title), selected: HomeList.BowlOrder.allCases.firstIndex(of: HomeList.bowlOrder))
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
