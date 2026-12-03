import AppKit

/// AI in three sections: Summary (the default model, incoming entries, custom templates), Chat (its model) and Models
/// (the list, on-device and cloud alike).
final class AISettingsPane: SettingsPane {
    private let models = ModelManager.shared
    private let failures = FailureWatch()

    private lazy var defaultPopUp = SettingsPopUp { [weak self] index in
        let available = SummaryModel.available
        guard index >= 0, index < available.count else { return }
        SummaryModel.current = available[index]
        self?.render()
    }
    private let noneLabel = NSTextField.label(String(localized: "None added"), color: .secondaryLabelColor)
    /// "Same as Default", then the models of the list: the chat may answer with another model than the summaries.
    private lazy var chatPopUp = SettingsPopUp { [weak self] index in
        let available = SummaryModel.available
        SummaryModel.chatChoice = index > 0 && index <= available.count ? available[index - 1] : nil
        self?.render()
    }
    private var chatHint = NSTextField()
    private let chatNoneLabel = NSTextField.label(String(localized: "None added"), color: .secondaryLabelColor)
    private var chatRows: [NSGridRow] = []
    private var chatNoneRow: NSGridRow?
    private lazy var summarizeIncoming = SettingsCheckbox(String(localized: "Summarize Incoming Entries")) { on in
        UserDefaults.standard.set(on, forKey: AppSettings.summarizeIncomingKey)
        if on { Library.shared.processing.summarizeIncoming() }
    }
    /// "Summary Language": Automatic, then the languages (`SummaryLanguage.settingOptions`).
    private lazy var summaryLanguagePopUp = SettingsPopUp { index in
        let options = SummaryLanguage.settingOptions
        guard index >= 0, index < options.count else { return }
        let code = options[index].code
        if code.isEmpty {
            UserDefaults.standard.removeObject(forKey: SummaryLanguage.settingKey)
        } else {
            UserDefaults.standard.set(code, forKey: SummaryLanguage.settingKey)
        }
    }
    private var popUpRow: NSGridRow?
    private var noneRow: NSGridRow?
    private let list = NSStackView.vertical([], spacing: Space.m)
    /// Hidden while there is no model: the Default Model row in Summary says "None added" then.
    private var listRow: NSGridRow?
    private var rows: [String: ModelStateRow] = [:]
    /// nil until the list is first drawn, so an empty list also hides its row.
    private var listIDs: [String]?
    private var lastLLM: [LocalModel: ModelManager.State] = [:]

    override func build() {
        // The sections of the iPhone's AI: Summary, Chat, Models.
        form.section(String(localized: "Summary"))
        popUpRow = form.row(String(localized: "Default Model"), defaultPopUp)
        noneRow = form.row(String(localized: "Default Model"), noneLabel)
        form.row("", summarizeIncoming)
        form.row(String(localized: "Summary Language"), summaryLanguagePopUp)
        form.row(String(localized: "Summary Templates"), NSButton.push(String(localized: "Edit")) { [weak self] in
            self?.presentSheet(TemplatesSheetController())
        })

        form.section(String(localized: "Chat"))
        chatRows = [form.row(String(localized: "Chat Model"), chatPopUp)]
        let hint = form.note()
        chatHint = hint.label
        chatRows.append(hint.row)
        chatNoneRow = form.row(String(localized: "Chat Model"), chatNoneLabel)

        form.section(String(localized: "Models"))
        listRow = form.row(String(localized: "Models"), list, top: true)
        form.row("", NSButton.push(String(localized: "Add Model")) { [weak self] in
            self?.presentSheet(AddModelSheetController { self?.refreshSummaryModels() })
        })
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        models.refreshLLM()
        refreshSummaryModels()
    }

    /// The default must be something that can be chosen.
    private func refreshSummaryModels() {
        SummaryModel.repairCurrent()
        render()
    }

    override func render() {
        let llm = models.llm
        if llm != lastLLM {
            lastLLM = llm
            if let message = failures.newFailure(Dictionary(uniqueKeysWithValues: llm.map { ($0.key.rawValue, $0.value) })) {
                Alerts.inform(String(localized: "Download Failed"), message: message, in: view.window)
            }
            // A model that arrived or left changes what can be the default.
            DispatchQueue.main.async { SummaryModel.repairCurrent() }
        }

        summarizeIncoming.isOn = AppSettings.summarizeIncoming
        let languages = SummaryLanguage.settingOptions
        summaryLanguagePopUp.set(languages.map(\.name), selected: languages.firstIndex { $0.code == (SummaryLanguage.chosenCode() ?? "") })
        let available = SummaryModel.available
        let current = SummaryModel.current
        let hasModels = !available.isEmpty
        if popUpRow?.isHidden != !hasModels || noneRow?.isHidden != hasModels {
            popUpRow?.isHidden = !hasModels
            noneRow?.isHidden = hasModels
            contentChanged()
        }
        defaultPopUp.set(available.map(\.name), selected: available.firstIndex(of: current))
        chatPopUp.set([String(localized: "Same as Default")] + available.map(\.name), selected: SummaryModel.chatChoice.flatMap { available.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        let hint = SummaryModel.chat.sendsHint(.question) ?? ""
        let showsHint = hasModels && !hint.isEmpty
        chatHint.stringValue = hint
        if chatRows.first?.isHidden != !hasModels || chatRows.last?.isHidden != !showsHint || chatNoneRow?.isHidden != hasModels {
            chatRows.first?.isHidden = !hasModels
            chatRows.last?.isHidden = !showsHint
            chatNoneRow?.isHidden = hasModels
            contentChanged()
        }

        renderList()
    }

    /// Apple's model when the system has it, the local models on the device or on the way, then the cloud models.
    private func renderList() {
        var entries: [(id: String, make: () -> ModelStateRow, state: ModelManager.State)] = []
        if AppleLLM.availability == .available {
            entries.append(("apple", {
                ModelStateRow(title: LocalModel.apple.displayName, subtitle: String(localized: "On this device · built into the system")) {}
            }, .installed))
        }
        for model in addedLocalModels {
            entries.append(("local." + model.rawValue, { [weak self] in
                ModelStateRow(
                    title: model.displayName, subtitle: String(localized: "On this device · \(model.sizeText)"),
                    onDelete: { self?.confirmDelete(model) },
                    onCancel: { Task { await ModelManager.shared.deleteLLM(model) } }
                ) {
                    Task { await ModelManager.shared.downloadLLM(model) }
                }
            }, models.llmState(model)))
        }
        for model in SummaryModel.external {
            entries.append(("external." + model.id, { [weak self] in
                ModelStateRow(title: model.name, subtitle: model.place, onDelete: { self?.confirmRemove(model) }) {}
            }, .installed))
        }

        let ids = entries.map(\.id)
        if ids != listIDs {
            listIDs = ids
            list.arrangedSubviews.forEach { $0.removeFromSuperview() }
            var kept: [String: ModelStateRow] = [:]
            for entry in entries {
                let row = rows[entry.id] ?? entry.make()
                kept[entry.id] = row
                list.addArrangedSubview(row)
            }
            rows = kept
            listRow?.isHidden = entries.isEmpty
            contentChanged()
        }
        for entry in entries { rows[entry.id]?.update(entry.state) }
    }

    /// On the device or on the way there. The others are offered in the Add Model sheet.
    private var addedLocalModels: [LocalModel] {
        LocalModel.downloadable.filter { model in
            switch models.llmState(model) {
            case .installed, .ready, .downloading, .loading: true
            default: false
            }
        }
    }

    private func confirmDelete(_ model: LocalModel) {
        Alerts.confirm(String(localized: "Delete \(model.displayName)?"), message: String(localized: "You can download it again at any time."), action: String(localized: "Delete"), in: view.window) {
            Task { await ModelManager.shared.deleteLLM(model) }
        }
    }

    private func confirmRemove(_ model: SummaryModel) {
        Alerts.confirm(String(localized: "Remove \(model.name)?"), message: String(localized: "You can add it again at any time."), action: String(localized: "Remove"), in: view.window) { [weak self] in
            SummaryModel.remove(model)
            self?.refreshSummaryModels()
        }
    }
}
