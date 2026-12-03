import AppKit

/// The user's own meeting templates: a name and what the summary should look at. The Mac form of
/// `SummaryTemplatesView`.
final class TemplatesSheetController: NSViewController {
    private var templates = SummaryTemplate.custom
    private var list = NSStackView()
    private static let width = SettingsMetrics.sheetWidth.regular

    override func loadView() {
        let (scroll, stack) = SettingsSheet.scrollingStack(spacing: 10)
        list = stack
        let add = NSButton.push(String(localized: "New Template")) { [weak self] in
            self?.edit(SummaryTemplate(id: UUID().uuidString, name: "", focus: "", sections: nil), isNew: true)
        }
        let done = SettingsSheet.defaultButton(String(localized: "Done")) { [weak self] in self?.dismiss(nil) }
        view = SettingsSheet.page(
            title: String(localized: "Summary Templates"), content: scroll, footer: SettingsSheet.footer(left: [add], right: [done]),
            width: Self.width, height: 420
        )
        render()
    }

    private func render() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let width = SettingsSheet.contentWidth(Self.width)
        if templates.isEmpty {
            SettingsSheet.addEmptyMessage(
                to: list, title: String(localized: "No Templates"),
                message: String(localized: "Your own templates tell the summary what to look at, for example “Note every price that is mentioned”."),
                symbol: "doc.text"
            )
        }
        for (index, template) in templates.enumerated() {
            if index > 0 { list.addArrangedSubview(SettingsSheet.hairline(width: width)) }
            list.addArrangedSubview(row(template, width: width))
        }
    }

    private func row(_ template: SummaryTemplate, width: CGFloat) -> NSView {
        let name = NSTextField.label(template.name)
        let focus = NSTextField.label(template.focus, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
        focus.preferredMaxLayoutWidth = width - 70
        let edit = NSButton.symbolButton("pencil", label: String(localized: "Edit \(template.name)")) { [weak self] in self?.edit(template, isNew: false) }
        let delete = NSButton.symbolButton("trash", label: String(localized: "Delete \(template.name)"), tint: .brandDangerText) { [weak self] in
            self?.confirmDelete(template)
        }
        return SettingsSheet.listRow(text: [name, focus], trailing: [edit, delete], width: width)
    }

    private func edit(_ template: SummaryTemplate, isNew: Bool) {
        presentAsSheet(TemplateEditorController(template: template, isNew: isNew) { [weak self] saved in
            guard let self else { return }
            if let index = self.templates.firstIndex(where: { $0.id == saved.id }) {
                self.templates[index] = saved
            } else {
                self.templates.append(saved)
            }
            SummaryTemplate.custom = self.templates
            self.render()
        })
    }

    private func confirmDelete(_ template: SummaryTemplate) {
        Alerts.confirm(String(localized: "Delete \(template.name)?"), message: String(localized: "This cannot be undone."), action: String(localized: "Delete"), in: view.window) { [weak self] in
            guard let self else { return }
            self.templates.removeAll { $0.id == template.id }
            SummaryTemplate.custom = self.templates
            self.render()
        }
    }
}

/// A template's name and focus; Cancel throws the changes away, Save keeps them.
final class TemplateEditorController: NSViewController, NSTextViewDelegate {
    private var template: SummaryTemplate
    private let isNew: Bool
    private let onSave: (SummaryTemplate) -> Void
    private var nameField: SettingsTextField!
    private var saveButton: NSButton!

    init(template: SummaryTemplate, isNew: Bool, onSave: @escaping (SummaryTemplate) -> Void) {
        self.template = template
        self.isNew = isNew
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let width = SettingsMetrics.sheetWidth.regular
        let (form, fieldWidth) = SettingsSheet.form(width: width)
        nameField = SettingsTextField(placeholder: String(localized: "Name"), width: fieldWidth) { [weak self] text in
            self?.template.name = text
            self?.validate()
        }
        nameField.stringValue = template.name

        let scroll = NSTextView.scrollableTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.string = template.focus
            text.font = .systemFont(ofSize: NSFont.systemFontSize)
            text.isRichText = false
            text.allowsUndo = true
            text.delegate = self
            text.setAccessibilityLabel(String(localized: "What should the summary look at?"))
        }
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: fieldWidth),
            scroll.heightAnchor.constraint(equalToConstant: 130),
        ])

        form.row(String(localized: "Name"), nameField)
        form.row(String(localized: "Focus"), scroll, top: true)
        form.note(String(localized: "What should the summary look at?")).label.preferredMaxLayoutWidth = fieldWidth

        let cancel = SettingsSheet.cancelButton { [weak self] in self?.dismiss(nil) }
        saveButton = SettingsSheet.defaultButton(String(localized: "Save")) { [weak self] in
            guard let self else { return }
            self.onSave(self.template)
            self.dismiss(nil)
        }
        view = SettingsSheet.page(
            title: isNew ? String(localized: "New Template") : String(localized: "Edit Template"), content: SettingsSheet.formBody(form),
            footer: SettingsSheet.footer(left: [cancel], right: [saveButton]), width: width
        )
        validate()
    }

    func textDidChange(_ notification: Notification) {
        guard let text = notification.object as? NSTextView else { return }
        template.focus = text.string
        validate()
    }

    private func validate() {
        saveButton?.isEnabled = !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !template.focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
