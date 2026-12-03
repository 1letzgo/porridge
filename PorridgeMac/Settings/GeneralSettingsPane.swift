import AppKit

/// General, in the sections of the iPhone's: You (the summaries name the user), Sync (iCloud), Bowls (their order),
/// Note Templates, Hints, Export and About (the version, the acknowledgements). The calendars, Reminders and the
/// to-dos' settings are in Calendars & To-dos (`CalendarsTodosSettingsPane`). Switching sync takes effect
/// at the next launch; updates come through TestFlight.
final class GeneralSettingsPane: SettingsPane {
    private lazy var nameField = SettingsTextField(placeholder: String(localized: "Your Name")) { name in
        UserDefaults.standard.set(name, forKey: AppSettings.myNameKey)
    }

    private lazy var iCloudSync = SettingsCheckbox(String(localized: "iCloud Sync")) { [weak self] on in
        self?.syncTapped(on ? .iCloud : .off)
    }
    /// Sort Bowls By: the order of the sidebar's bowls and the Bowls place (the iPhone has the same setting).
    private lazy var bowlOrder = SettingsPopUp { index in
        guard HomeList.BowlOrder.allCases.indices.contains(index) else { return }
        UserDefaults.standard.set(HomeList.BowlOrder.allCases[index].rawValue, forKey: HomeList.bowlOrderKey)
        Library.shared.setNeedsReload()
    }
    private lazy var dailyHint = SettingsCheckbox(String(localized: "Daily Hint in Today")) { on in
        UserDefaults.standard.set(on, forKey: DailyHint.enabledKey)
        DailyHints.shared.refresh(notes: Library.shared.notes)
    }

    override func build() {
        // The sections of the iPhone's General, in its order and with its titles: You, Sync, Bowls, Note Templates,
        // Hints, Export, About.
        form.section(String(localized: "You"))
        form.row(String(localized: "Your Name"), nameField)

        form.section(String(localized: "Sync"))
        form.row("", iCloudSync)
        // On, but the store could not be set up with iCloud in this run (`AppContainer.syncProblem`).
        if let problem = AppContainer.syncProblem {
            form.note(problem, color: .brandDangerText)
        }

        form.section(String(localized: "Bowls"))
        form.row(String(localized: "Sort Bowls By"), bowlOrder)

        form.section(String(localized: "Note Templates"))
        form.row(String(localized: "Note Templates"), NSButton.push(String(localized: "Edit", comment: "Button and menu item: edits what it stands beside (templates, vocabulary, a smart filter); the menu of the menu bar is menu.edit")) { [weak self] in
            self?.presentSheet(NoteTemplatesSheetController())
        })

        form.section(String(localized: "Hints"))
        form.row("", dailyHint)

        form.section(String(localized: "Export", comment: "Noun: the title of the section or sheet"))
        form.row(String(localized: "Export Everything"), NSButton.push(String(localized: "action.export", defaultValue: "Export", comment: "Verb: the menu item or button that exports; not the title of the section or sheet")) { [weak self] in
            ExportSheetController.export(.everything, title: String(localized: "Export Everything"), in: self?.view.window)
        })

        form.section(String(localized: "About"))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        form.row(String(localized: "Version"), NSTextField.label(version, color: .secondaryLabelColor))
        form.row(String(localized: "Acknowledgements"), NSButton.push(String(localized: "Show")) { [weak self] in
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
