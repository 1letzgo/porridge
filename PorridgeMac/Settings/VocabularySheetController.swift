import AppKit

/// The names and terms Porridge should spell the user's way, one per line (`VocabularyStore`). Cancel throws the
/// changes away, Save keeps them. The Mac form of `VocabularyView`.
final class VocabularySheetController: NSViewController, NSTextViewDelegate {
    private let onSave: () -> Void
    private var text = VocabularyStore.shared.text
    private var limitNote: NSTextField?

    init(onSave: @escaping () -> Void) {
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let width = SettingsMetrics.sheetWidth.regular
        let (form, fieldWidth) = SettingsSheet.form(width: width)

        let scroll = NSTextView.scrollableTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .bezelBorder
        if let view = scroll.documentView as? NSTextView {
            view.string = text
            view.font = .systemFont(ofSize: NSFont.systemFontSize)
            view.isRichText = false
            view.allowsUndo = true
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.delegate = self
            view.setAccessibilityLabel("Names and terms, one per line")
        }
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: fieldWidth),
            scroll.heightAnchor.constraint(equalToConstant: 240),
        ])

        form.row("Names and Terms", scroll, top: true)
        form.note("One name or term per line. Porridge spells them this way in transcripts and summaries. The people invited to a meeting and the voices Porridge knows are added by themselves.")
            .label.preferredMaxLayoutWidth = fieldWidth
        // Said only when the list is too long; the line keeps its place so the sheet does not change its height.
        let limit = form.note(" ", color: .brandDangerText).label
        limit.preferredMaxLayoutWidth = fieldWidth
        limitNote = limit
        showLimit()

        let cancel = SettingsSheet.cancelButton { [weak self] in self?.dismiss(nil) }
        let save = SettingsSheet.defaultButton("Save") { [weak self] in
            guard let self else { return }
            VocabularyStore.shared.save(self.text)
            self.onSave()
            self.dismiss(nil)
        }
        view = SettingsSheet.page(
            title: "Vocabulary", content: SettingsSheet.formBody(form),
            footer: SettingsSheet.footer(left: [cancel], right: [save]), width: width
        )
    }

    private func showLimit() {
        limitNote?.stringValue = Vocabulary.isOverLimit(text) ? "Only the first \(Vocabulary.maxTerms) terms are kept." : " "
    }

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? NSTextView else { return }
        text = view.string
        showLimit()
    }
}
