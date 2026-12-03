import AppKit

/// Search or Ask's answer (owner, 2026-12-01: "Chat und Search zu einer einheitlichen Oberfläche verschmelzen", design
/// A): a card above the results under the field, after ⌘↩. "✦ Porridge" with what the chat is about and a close button,
/// the question, the answer (or the model at work, or what went wrong) with the changes it proposes and its sources as
/// pills (a click opens the entry), then Follow-up (the next ⌘↩ asks in this chat), "N Sources" (the entries of the
/// results become exactly the answer's sources, again to undo) and Open Chat (the Chat place with the whole
/// conversation).
@MainActor
final class AnswerCardView: NSView {
    var onFollowUp: () -> Void = {}
    var onSources: () -> Void = {}
    var onOpenChat: () -> Void = {}
    var onClose: () -> Void = {}
    var onOpenSource: (UUID) -> Void = { _ in }
    var onConfirm: (UUID?, UUID) -> Void = { _, _ in }
    var onCancel: (UUID?, UUID) -> Void = { _, _ in }

    private let stack = NSStackView()
    private var sourceIDs: [Int: UUID] = [:]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.5
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: Space.macBoxPadding, left: Space.macBoxPadding, bottom: Space.macBoxPadding, right: Space.macBoxPadding)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Answer"))
        setAccessibilityIdentifier("SearchAnswer")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor
        layer?.borderColor = NSColor.brandSky.withAlphaComponent(0.55).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    /// Shows the chat's last question and its answer.
    func show(entries: [ChatEntry], scope: String, thinking: Bool, status: String, actions: [ChatAction],
              followsUp: Bool, sourcesOnly: Bool, note: (UUID) -> Note?) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        sourceIDs = [:]

        let sparkles = NSImageView(image: .symbol("sparkles", size: 12, weight: .bold))
        sparkles.contentTintColor = .brandNavy.readable
        let title = NSTextField.label(String(localized: "Porridge"), font: MacType.font(.body, weight: .bold), color: .brandNavy.readable)
        let scopeLabel = NSTextField.label(scope, font: MacType.font(.callout), color: .secondaryLabelColor)
        let close = NSButton(image: .symbol("xmark.circle.fill", size: 13, weight: .regular, label: String(localized: "Close Answer")), target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.toolTip = String(localized: "Close Answer")
        close.setAccessibilityIdentifier("AnswerClose")
        add(NSStackView.horizontal([sparkles, title, scopeLabel, NSView(), close], spacing: 6))

        let question = entries.last { $0.role == .user }
        if let question {
            add(NSTextField.label(question.text, font: MacType.font(.callout, weight: .semibold), color: .secondaryLabelColor, lines: 3))
        }
        let answer = entries.last.flatMap { $0.role == .assistant ? $0 : nil }
        if thinking {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            let label = NSTextField.label(status.isEmpty ? String(localized: "Thinking…") : status, color: .secondaryLabelColor)
            add(NSStackView.horizontal([spinner, label], spacing: Space.s))
        } else if let answer {
            if answer.isError {
                add(NSTextField.label("⚠︎ " + answer.text, color: .brandDangerText, lines: 0))
            } else {
                let text = SummaryTextView()
                text.show(answer.text)
                add(text)
                if !actions.isEmpty {
                    let cards = ChatActionCardsView(actions: actions)
                    let entryID = answer.id
                    cards.onConfirm = { [weak self] id in self?.onConfirm(id, entryID) }
                    cards.onCancel = { [weak self] id in self?.onCancel(id, entryID) }
                    add(cards)
                }
            }
            let sources = answer.sources
            if !sources.isEmpty {
                let flow = FlowView()
                flow.translatesAutoresizingMaskIntoConstraints = false
                flow.setViews(sources.enumerated().map { index, source in
                    let entry = note(source.noteID)
                    let pill = PillButton(title: source.title, symbol: entry?.kindSymbol ?? "doc.text", tint: .brandSky, target: self, action: #selector(sourceTapped(_:)))
                    pill.tag = index
                    sourceIDs[index] = source.noteID
                    pill.isEnabled = entry != nil
                    pill.setAccessibilityHelp(entry == nil ? String(localized: "The entry is gone") : String(localized: "Opens the entry"))
                    return pill
                })
                add(flow)
            }
            if let hint = SummaryModel.chat.sendsHint(.question) {
                add(NSTextField.label(hint, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2))
            }
            let followUp = PillButton(title: followsUp ? String(localized: "Following Up") : String(localized: "Follow-up"),
                                      symbol: "arrowshape.turn.up.left", tint: .brandNavy, target: self, action: #selector(followUpTapped))
            followUp.isFilled = followsUp
            followUp.toolTip = String(localized: "Asks the next question (⌘Return) in this chat")
            followUp.setAccessibilityIdentifier("AnswerFollowUp")
            var buttons: [NSView] = [followUp]
            if !sources.isEmpty {
                let count = sources.count
                let filter = PillButton(title: count == 1 ? String(localized: "1 Source") : String(localized: "\(count) Sources"),
                                        symbol: "line.3.horizontal.decrease", tint: .brandNavy, target: self, action: #selector(sourcesTapped))
                filter.isFilled = sourcesOnly
                filter.toolTip = sourcesOnly ? String(localized: "Shows all results again") : String(localized: "Shows only the entries this answer comes from")
                filter.setAccessibilityIdentifier("AnswerSources")
                buttons.append(filter)
            }
            let open = PillButton(title: String(localized: "Open Chat"), symbol: "bubble.left.and.bubble.right", tint: .brandNavy, target: self, action: #selector(openChatTapped))
            open.toolTip = String(localized: "Shows the whole conversation")
            open.setAccessibilityIdentifier("AnswerOpenChat")
            buttons.append(open)
            add(NSStackView.horizontal(buttons + [NSView()], spacing: Space.s))
        }
    }

    private func add(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
    }

    @objc private func closeTapped() { onClose() }
    @objc private func followUpTapped() { onFollowUp() }
    @objc private func sourcesTapped() { onSources() }
    @objc private func openChatTapped() { onOpenChat() }
    @objc private func sourceTapped(_ sender: NSButton) {
        if let id = sourceIDs[sender.tag] { onOpenSource(id) }
    }
}
