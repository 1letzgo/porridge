import AppKit

/// "Add CalDAV Account": the server (an address or a domain), the user name, an app password and an optional name;
/// "Check Connection", then Add. The password goes only into the keychain. The Mac form of `AddCalDAVAccountSheet`.
final class AddCalDAVAccountSheetController: NSViewController {
    private let onAdd: () -> Void
    private let sync = TaskSyncCoordinator.shared
    private static let width = SettingsMetrics.sheetWidth.regular

    private var server = ""
    private var username = ""
    private var password = ""
    private var name = ""
    private var checked: [String]?
    private var checking = false
    private var resultLabel: NSTextField?
    private var addButton: NSButton?
    private var checkButton: NSButton?

    init(onAdd: @escaping () -> Void) {
        self.onAdd = onAdd
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "CalDAV Account")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let (form, width) = SettingsSheet.form(width: Self.width)
        let serverField = SettingsTextField(placeholder: "cloud.example.com", width: width) { [weak self] in self?.server = $0; self?.changed() }
        let userField = SettingsTextField(placeholder: String(localized: "Required"), width: width) { [weak self] in self?.username = $0; self?.changed() }
        let passwordField = SettingsSecureField(placeholder: String(localized: "Required"), width: width) { [weak self] in self?.password = $0; self?.changed() }
        let nameField = SettingsTextField(placeholder: String(localized: "Optional"), width: width) { [weak self] in self?.name = $0 }
        form.row(String(localized: "Server"), serverField)
        form.row(String(localized: "User Name"), userField)
        form.row(String(localized: "Password"), passwordField)
        form.row(String(localized: "Name", comment: "Noun: the name of an account"), nameField)
        let check = NSButton.push(String(localized: "Check Connection")) { [weak self] in self?.check() }
        checkButton = check
        form.row("", check)
        let result = form.note()
        result.label.preferredMaxLayoutWidth = width
        resultLabel = result.label

        let cancel = SettingsSheet.cancelButton { [weak self] in self?.dismiss(nil) }
        let add = SettingsSheet.defaultButton(String(localized: "Add")) { [weak self] in self?.add() }
        addButton = add
        let page = SettingsSheet.page(
            title: String(localized: "CalDAV Account"), content: SettingsSheet.formBody(form), footer: SettingsSheet.footer(left: [cancel], right: [add]),
            width: Self.width
        )
        view = page
        changed()
    }

    private var fields: [String] { [server, username, password] }

    private func changed() {
        addButton?.isEnabled = !checking && checked == fields
        checkButton?.isEnabled = !checking && !server.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && !password.isEmpty
    }

    private func show(_ text: String, isError: Bool) {
        resultLabel?.stringValue = text
        resultLabel?.textColor = isError ? .brandDangerText : .secondaryLabelColor
    }

    private func check() {
        checking = true
        changed()
        show(String(localized: "Checking…"), isError: false)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await sync.checkCalDAV(server: server, username: username, password: password)
            checking = false
            switch result {
            case .success:
                checked = fields
                show(String(localized: "Connected."), isError: false)
            case .failure(let error):
                checked = nil
                show(error.message, isError: true)
            }
            changed()
        }
    }

    private func add() {
        checking = true
        changed()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await sync.addCalDAVAccount(name: name, server: server, username: username, password: password)
            checking = false
            switch result {
            case .success:
                onAdd()
                dismiss(nil)
            case .failure(let error):
                checked = nil
                show(error.message, isError: true)
                changed()
            }
        }
    }
}
