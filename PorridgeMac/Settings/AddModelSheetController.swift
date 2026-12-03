import AppKit

/// Adds a summary model: one of the on-device models that is not downloaded yet, or one from a cloud service
/// (its key, once for all its models, and the model). The Mac form of `AddModelSheet`.
final class AddModelSheetController: NSViewController {
    private let onChange: () -> Void
    private let models = ModelManager.shared
    private var observers: [Observing] = []
    private let container = NSView()

    // The list page.
    private var localList = NSStackView()
    private var localRows: [LocalModel: ModelStateRow] = [:]
    private var localIDs: [LocalModel] = []

    // The page of a service.
    private var provider: AIProvider?
    private var customURLField: SettingsTextField?
    private var keyField: SettingsSecureField?
    private var modelPopUp: SettingsPopUp?
    private var modelPopUpRow: NSGridRow?
    private var modelField: SettingsTextField?
    private var errorLabel: NSTextField?
    private var addButton: NSButton?
    private var fetched: [String] = []
    private var loadTask: Task<Void, Never>?

    private static let width = SettingsMetrics.sheetWidth.regular
    private static let height: CGFloat = 540

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Add Model")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        container.translatesAutoresizingMaskIntoConstraints = false
        view = container
        showList()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        observers.cancelAll()
        loadTask?.cancel()
        onChange()
    }

    /// Shows a page; the open sheet takes its height (the list is fixed, a service's form as high as it is).
    private func setPage(_ page: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        container.addSubview(page)
        page.pinEdges(to: container)
        guard let window = view.window else {
            container.setFrameSize(page.fittingSize)
            return
        }
        let target = window.frameRect(forContentRect: NSRect(origin: .zero, size: page.fittingSize))
        guard abs(target.height - window.frame.height) > 0.5 else { return }
        var frame = window.frame
        frame.origin.y += frame.height - target.height
        frame.size = target.size
        window.setFrame(frame, display: true, animate: true)
    }

    // MARK: - List

    private var notDownloaded: [LocalModel] {
        LocalModel.downloadable.filter { model in
            switch models.llmState(model) {
            case .installed, .ready: false
            default: true
            }
        }
    }

    private func showList() {
        observers.cancelAll()
        provider = nil
        loadTask?.cancel()
        let contentWidth = SettingsSheet.contentWidth(Self.width)
        let (scroll, stack) = SettingsSheet.scrollingStack(spacing: 14)
        stack.addArrangedSubview(SettingsSheet.sectionHead(String(localized: "On This Device"), width: contentWidth))
        switch AppleLLM.availability {
        case .available, .unsupported:
            break
        case .notEnabled:
            stack.addArrangedSubview(valueRow(LocalModel.apple.displayName, String(localized: "Turned off in system settings"), width: contentWidth))
        case .notReady:
            stack.addArrangedSubview(valueRow(LocalModel.apple.displayName, String(localized: "System is preparing it"), width: contentWidth))
        }
        localList = NSStackView.vertical([], spacing: Space.m)
        localRows = [:]
        localIDs = []
        stack.addArrangedSubview(localList)
        stack.setCustomSpacing(26, after: localList)

        stack.addArrangedSubview(SettingsSheet.sectionHead(String(localized: "Cloud Service"), width: contentWidth))
        for (index, provider) in AIProvider.allCases.enumerated() {
            if index > 0 { stack.addArrangedSubview(SettingsSheet.hairline(width: contentWidth)) }
            let button = ActionButton(title: provider.label, symbol: "chevron.right") { [weak self] in self?.showProvider(provider) }
            button.image = .symbol("chevron.right", size: 11, weight: .semibold)
            button.imagePosition = .imageTrailing
            button.isBordered = false
            button.alignment = .left
            button.contentTintColor = .labelColor
            button.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
            button.setAccessibilityLabel(provider.label)
            stack.addArrangedSubview(button)
        }

        let done = SettingsSheet.defaultButton(String(localized: "Done")) { [weak self] in self?.dismiss(nil) }
        setPage(SettingsSheet.page(
            title: String(localized: "Add Model"), content: scroll, footer: SettingsSheet.footer(right: [done]), width: Self.width, height: Self.height
        ))
        observers.append(Observing { [weak self] in self?.renderList() })
    }

    private func renderList() {
        let list = notDownloaded
        if list != localIDs {
            localIDs = list
            localList.arrangedSubviews.forEach { $0.removeFromSuperview() }
            var kept: [LocalModel: ModelStateRow] = [:]
            for model in list {
                let row = localRows[model] ?? ModelStateRow(
                    title: model.displayName,
                    subtitle: model == .recommended ? String(localized: "Recommended for this device · \(model.sizeText)") : model.sizeText,
                    width: SettingsSheet.contentWidth(Self.width),
                    onCancel: { Task { await ModelManager.shared.deleteLLM(model) } }
                ) { [weak self] in
                    Task {
                        await ModelManager.shared.downloadLLM(model)
                        self?.onChange()
                    }
                }
                kept[model] = row
                localList.addArrangedSubview(row)
            }
            localRows = kept
            if list.isEmpty, AppleLLM.availability == .available {
                localList.addArrangedSubview(SettingsForm.footnote(String(localized: "All on-device models are added.")))
            }
        }
        for model in list { localRows[model]?.update(models.llmState(model)) }
    }

    private func valueRow(_ title: String, _ value: String, width: CGFloat) -> NSView {
        let valueLabel = NSTextField.label(value, color: .secondaryLabelColor)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView.horizontal([NSTextField.label(title), spacer, valueLabel])
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }

    // MARK: - A cloud service

    private func showProvider(_ provider: AIProvider) {
        observers.cancelAll()
        self.provider = provider
        fetched = []
        let (form, fieldWidth) = SettingsSheet.form(width: Self.width)
        if provider == .custom {
            let field = SettingsTextField(placeholder: String(localized: "Server address, e.g. http://192.168.1.5:11434/v1"), width: fieldWidth) { [weak self] text in
                UserDefaults.standard.set(text, forKey: AppSettings.customBaseURLKey)
                self?.renderProvider()
            }
            field.stringValue = UserDefaults.standard.string(forKey: AppSettings.customBaseURLKey) ?? ""
            customURLField = field
            form.row(String(localized: "Server"), field)
        } else {
            customURLField = nil
        }
        let key = SettingsSecureField(
            placeholder: provider.requiresKey ? String(localized: "\(provider.label) API Key") : String(localized: "API Key (optional)"), width: fieldWidth
        ) { [weak self] _ in
            self?.keyChanged()
        }
        key.stringValue = provider.apiKey
        keyField = key
        form.row(String(localized: "API Key"), key)
        let popUp = SettingsPopUp { [weak self] index in
            guard let self, index >= 0 else { return }
            let options = self.options
            guard index < options.count else { return }
            self.modelField?.stringValue = options[index].value
            self.renderProvider()
        }
        modelPopUp = popUp
        modelPopUpRow = form.row(String(localized: "Model"), popUp)
        let modelID = SettingsTextField(placeholder: String(localized: "Model ID"), width: fieldWidth) { [weak self] _ in self?.renderProvider() }
        modelID.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        modelID.stringValue = provider.suggestedModels.first?.id ?? ""
        modelField = modelID
        form.row(String(localized: "Model ID"), modelID)
        let error = form.note(color: .brandDangerText)
        error.label.preferredMaxLayoutWidth = fieldWidth
        errorLabel = error.label

        let back = SettingsSheet.cancelButton(String(localized: "Back")) { [weak self] in self?.showList() }
        let add = SettingsSheet.defaultButton(String(localized: "Add Model")) { [weak self] in self?.add() }
        addButton = add

        setPage(SettingsSheet.page(
            title: provider.label, content: SettingsSheet.formBody(form), footer: SettingsSheet.footer(left: [back], right: [add]),
            width: Self.width
        ))
        view.window?.makeFirstResponder(provider == .custom ? customURLField : key)
        renderProvider()
        keyChanged()
    }

    #if DEBUG
    /// The sheet open on the page of a service (`DebugDriver`'s `settings-sheet add-model-<provider>`).
    static func debugProvider(_ provider: AIProvider) -> AddModelSheetController {
        let controller = AddModelSheetController {}
        _ = controller.view
        controller.showProvider(provider)
        return controller
    }
    #endif

    private var trimmedKey: String { (keyField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedModel: String { (modelField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canAdd: Bool {
        guard let provider, !trimmedModel.isEmpty else { return false }
        if provider == .custom { return !(customURLField?.stringValue ?? "").isEmpty }
        return !trimmedKey.isEmpty
    }

    private var options: [(value: String, title: String)] {
        guard let provider else { return [] }
        var list = fetched.isEmpty
            ? provider.suggestedModels.map { (value: $0.id, title: $0.name) }
            : fetched.map { (value: $0, title: $0) }
        if !trimmedModel.isEmpty, !list.contains(where: { $0.value == trimmedModel }) {
            list.append((value: trimmedModel, title: trimmedModel))
        }
        return list
    }

    private func renderProvider() {
        guard let provider else { return }
        let options = options
        // A server of your own has no list: there the field is all there is.
        modelPopUpRow?.isHidden = fetched.isEmpty && provider.suggestedModels.isEmpty
        modelPopUp?.set(options.map(\.title), selected: options.firstIndex { $0.value == trimmedModel })
        addButton?.isEnabled = canAdd
    }

    /// The list of models of the service, a moment after the key stopped changing.
    private func keyChanged() {
        renderProvider()
        loadTask?.cancel()
        fetched = []
        errorLabel?.stringValue = ""
        guard let provider, provider.canListModels, !trimmedKey.isEmpty else { return }
        let key = trimmedKey
        loadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            do {
                let list = try await CloudLLM.models(provider: provider, apiKey: key)
                guard !Task.isCancelled, let self else { return }
                self.fetched = list
                if !list.isEmpty, !list.contains(self.trimmedModel) {
                    let preferred = ["haiku", "flash", "mini", "luna", "small"]
                    self.modelField?.stringValue = list.first { id in preferred.contains { id.lowercased().contains($0) } } ?? list[0]
                }
                self.renderProvider()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorLabel?.stringValue = error.localizedDescription
            }
        }
    }

    private func add() {
        guard let provider, canAdd else { return }
        Keychain.set(trimmedKey, for: provider.keyAccount)
        SummaryModel.add(.cloud(provider, trimmedModel))
        SummaryModel.repairCurrent()
        onChange()
        dismiss(nil)
    }
}
