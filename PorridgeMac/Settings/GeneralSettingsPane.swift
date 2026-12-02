import AppKit

/// General, in the sections of the iPhone's: You (the summaries name the user), Sync (iCloud), Bowls (their order),
/// Note Templates, Hints, Export and About (the version, the acknowledgements). Reminders and the to-dos' settings are
/// in To-dos (`TodosSettingsPane`), the calendars in Calendars (`CalendarsSettingsPane`). Switching sync takes effect
/// at the next launch; updates come through TestFlight.
final class GeneralSettingsPane: SettingsPane {
    private lazy var nameField = SettingsTextField(placeholder: "Your Name") { name in
        UserDefaults.standard.set(name, forKey: AppSettings.myNameKey)
    }

    private lazy var iCloudSync = SettingsCheckbox("iCloud Sync") { [weak self] on in
        self?.syncTapped(on ? .iCloud : .off)
    }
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
        // The sections of the iPhone's General, in its order and with its titles: You, Sync, Bowls, Note Templates,
        // Hints, Export, About.
        form.section("You")
        form.row("Your Name", nameField)
        form.note("Summaries call you by this name.")

        form.section("Sync")
        form.row("", iCloudSync)
        // On, but the store could not be set up with iCloud in this run (`AppContainer.syncProblem`).
        if let problem = AppContainer.syncProblem {
            form.note(problem, color: .brandDangerText)
        }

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
        iCloudSync.isOn = SyncSettings.isChosen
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
            UserDefaults.standard.set(target.rawValue, forKey: SyncSettings.key)
            self?.render()
        }
    }
}
