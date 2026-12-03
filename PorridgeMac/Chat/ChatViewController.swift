import AppKit
import SwiftData

/// One chat with the bowls, read in the Chat place (owner, 2026-12-01, design A: the Chat place is the history; asking is
/// Search or Ask's ⌘↩, the one field): its questions and the answers with their changes and the notes they come from
/// (a click opens one). A chat is about all bowls, the Inbox or one bowl, changeable at any time (it holds from the next
/// question on; earlier answers keep their sources). "Follow-up" at the bottom puts the next question to this chat
/// through Search or Ask; without a chat, "Ask in Search" starts one there.
final class ChatViewController: NSViewController {
    private let state: WindowState
    private let library = Library.shared
    private var service: ChatService { .shared }
    private var token: UUID?
    private var observers: [Observing] = []

    private let scroll = NSScrollView()
    private let transcript = NSStackView()
    /// A conversation from the top; the intro of an empty chat in the middle of the visible room.
    private var transcriptAtTop: NSLayoutConstraint!
    private var transcriptInMiddle: NSLayoutConstraint!
    private let scope = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Where the answers go when the chat's model is not on this Mac (`SummaryModel.sendsHint`).
    private let hintLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
    /// Which model answers, and a quick way to choose another: the same choice as "Chat Model" in Settings.
    private let modelPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Follow-up (with a chat) or Ask in Search (without): the way to the one field.
    private let followUp = PillButton(title: "", symbol: "arrowshape.turn.up.left", tint: .brandNavy, target: nil, action: nil)
    private var shownEntries: [UUID] = []
    private var shownThread: UUID?
    private var shownThinking = false
    private var shownActions: [UUID: [ChatAction]] = [:]
    private var hasRendered = false

    init(state: WindowState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        transcript.orientation = .vertical
        transcript.alignment = .leading
        transcript.spacing = 14
        transcript.edgeInsets = NSEdgeInsets(top: 14, left: Space.macDetailMargin, bottom: 14, right: Space.macDetailMargin)
        transcript.translatesAutoresizingMaskIntoConstraints = false
        // The transcript keeps the height of what it holds: with the stack view's low default hugging it stretched to
        // the visible height, which met "centered" as well, and the intro stood at its top.
        transcript.setHuggingPriority(.init(760), for: .vertical)
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(transcript)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        scope.target = self
        scope.action = #selector(scopeChosen)
        scope.controlSize = .small
        scope.setAccessibilityLabel(String(localized: "Chat About"))
        let folder = NSImageView(image: .symbol("folder.fill", size: 11, weight: .bold))
        folder.contentTintColor = .brandProject
        let scopeRow = NSStackView.horizontal([folder, scope], spacing: 6)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        modelPopUp.target = self
        modelPopUp.action = #selector(modelChosen)
        modelPopUp.controlSize = .small
        modelPopUp.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        modelPopUp.setAccessibilityLabel(String(localized: "Chat Model"))
        modelPopUp.translatesAutoresizingMaskIntoConstraints = false

        followUp.target = self
        followUp.action = #selector(followUpTapped)
        followUp.setAccessibilityIdentifier("ChatFollowUp")
        let inputRow = NSStackView.horizontal([followUp, NSView()], spacing: 10)

        let root = NSView()
        root.addSubview(scopeRow)
        root.addSubview(modelPopUp)
        root.addSubview(hintLabel)
        root.addSubview(scroll)
        root.addSubview(inputRow)
        NSLayoutConstraint.activate([
            scopeRow.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: Space.m),
            scopeRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.macDetailMargin),
            modelPopUp.centerYAnchor.constraint(equalTo: scopeRow.centerYAnchor),
            modelPopUp.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.macDetailMargin),
            modelPopUp.leadingAnchor.constraint(greaterThanOrEqualTo: scopeRow.trailingAnchor, constant: Space.m),
            hintLabel.topAnchor.constraint(equalTo: scopeRow.bottomAnchor, constant: Space.xs),
            hintLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.macDetailMargin),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -Space.macDetailMargin),
            scroll.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: Space.xs),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            inputRow.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: Space.s),
            inputRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.xl),
            inputRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.xl),
            inputRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            transcript.topAnchor.constraint(greaterThanOrEqualTo: document.topAnchor),
            transcript.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            transcript.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            transcript.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor),
            // At least the visible height, else as tall as the transcript: the intro of an empty chat stands in its
            // middle, a conversation starts at the top.
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        // The document is as tall as the visible room, or the transcript where that is taller (the required "at least"
        // above and the transcript's own top/bottom inside it). Before, the wish was "as tall as the transcript"
        // (priority 250): the visible room shrank to the intro's height by stretching the scope row (a stack view
        // that hugs at 250), so the pop-ups stood a third down and the intro sat right above the field.
        let fillsVisibleRoom = document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        fillsVisibleRoom.priority = .defaultLow
        fillsVisibleRoom.isActive = true
        // The rows above and below the transcript keep their own height; only the scroll view takes the room left.
        scopeRow.setHuggingPriority(.defaultHigh, for: .vertical)
        inputRow.setHuggingPriority(.defaultHigh, for: .vertical)
        hintLabel.setContentHuggingPriority(.defaultHigh, for: .vertical)
        transcriptAtTop = transcript.topAnchor.constraint(equalTo: document.topAnchor)
        transcriptInMiddle = transcript.centerYAnchor.constraint(equalTo: document.centerYAnchor)
        transcriptInMiddle.priority = .defaultHigh
        transcriptAtTop.isActive = true
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        token = library.observe { [weak self] in self?.render() }
        observers.append(Observing { [weak self] in
            guard let self else { return }
            _ = (self.state.chatID, self.state.chatScope, self.service.thinking, self.service.status, self.service.actions)
            self.render()
        })
    }

    override func removeFromParent() {
        library.stopObserving(token)
        observers.cancelAll()
        // Left: the model the chat loaded gives its memory back.
        service.release()
        super.removeFromParent()
    }

    private var thread: ChatThread? {
        guard let id = state.chatID else { return nil }
        return library.threads.first { $0.id == id }
    }

    private var entries: [ChatEntry] {
        guard let id = thread?.id else { return [] }
        let descriptor = FetchDescriptor<ChatEntry>(predicate: #Predicate { $0.threadID == id }, sortBy: [SortDescriptor(\.createdAt)])
        return (try? library.context.fetch(descriptor)) ?? []
    }

    private var isThinking: Bool { thread != nil && service.thinking == thread?.id }

    // MARK: Rendering

    /// "Same as Default (<name>)", then the models of the list; hidden when there is none.
    private func renderModel() {
        let models = SummaryModel.available
        modelPopUp.isHidden = models.isEmpty
        let titles = [String(localized: "Same as Default (\(SummaryModel.current.name))")] + models.map(\.menuTitle)
        if modelPopUp.itemTitles != titles {
            modelPopUp.removeAllItems()
            modelPopUp.addItems(withTitles: titles)
        }
        let chosen = SummaryModel.chatChoice.flatMap { models.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        if modelPopUp.indexOfSelectedItem != chosen { modelPopUp.selectItem(at: chosen) }
        let hint = SummaryModel.chat.sendsHint(.question)
        modelPopUp.toolTip = hint ?? String(localized: "Answers on this device")
        hintLabel.stringValue = hint ?? ""
        hintLabel.isHidden = hint == nil
    }

    @objc private func modelChosen() {
        let models = SummaryModel.available
        let index = modelPopUp.indexOfSelectedItem
        SummaryModel.chatChoice = index > 0 && index <= models.count ? models[index - 1] : nil
        renderModel()
    }

    private func render() {
        // What the chat is about: changeable at any time.
        let projects = library.projects
        let current = thread?.projectID ?? state.chatScope
        scope.removeAllItems()
        scope.addItem(withTitle: String(localized: "All Bowls"))
        scope.lastItem?.representedObject = nil
        scope.addItem(withTitle: String(localized: "Inbox"))
        scope.lastItem?.representedObject = SearchAsk.inboxKey
        for project in projects where !project.isArchived || Projects.key(project) == current {
            scope.addItem(withTitle: project.name)
            scope.lastItem?.representedObject = Projects.key(project)
        }
        if let current, let index = scope.itemArray.firstIndex(where: { $0.representedObject as? String == current }) {
            scope.selectItem(at: index)
        } else {
            scope.selectItem(at: 0)
        }

        renderModel()

        let entries = entries
        let ids = entries.map(\.id)
        let thinking = isThinking
        let actions = Dictionary(ids.compactMap { id in service.actions[id].map { (id, $0) } }, uniquingKeysWith: { first, _ in first })
        followUp.title = thread == nil ? String(localized: "Ask in Search") : String(localized: "Follow-up in Search")
        followUp.toolTip = thread == nil ? String(localized: "Asks a new question in Search or Ask (⌘K)") : String(localized: "Asks the next question in this chat through Search or Ask (⌘K)")
        guard !hasRendered || ids != shownEntries || thread?.id != shownThread || thinking != shownThinking || thinking || actions != shownActions else {
            return
        }
        // Only a card changed: the place in the transcript stays.
        let onlyCards = hasRendered && ids == shownEntries && thread?.id == shownThread && thinking == shownThinking && !thinking
        hasRendered = true
        shownEntries = ids
        shownThread = thread?.id
        shownThinking = thinking
        shownActions = actions
        transcript.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Only the intro: centered, across and up and down.
        let introOnly = entries.isEmpty && !thinking
        transcriptAtTop.isActive = !introOnly
        transcriptInMiddle.isActive = introOnly
        transcript.alignment = introOnly ? .centerX : .leading
        if entries.isEmpty { addIntro() }
        for entry in entries { addBubble(entry) }
        if thinking {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            let label = NSTextField.label(service.status.isEmpty ? String(localized: "Thinking…") : service.status, color: .secondaryLabelColor)
            transcript.addArrangedSubview(NSStackView.horizontal([spinner, label], spacing: 10))
        }
        // The newest message stays in view; an empty chat starts at the top.
        let scrollPosition = scroll.contentView.bounds.origin
        DispatchQueue.main.async { [weak self] in
            guard let self, !entries.isEmpty else { return }
            if onlyCards {
                self.scroll.contentView.scroll(to: scrollPosition)
                return
            }
            self.scroll.documentView?.scroll(NSPoint(x: 0, y: max(0, (self.scroll.documentView?.frame.height ?? 0) - self.scroll.contentSize.height)))
        }
    }

    private func addIntro() {
        let empty = EmptyMessageView()
        empty.show(
            title: String(localized: "No Chat Open"),
            message: String(localized: "Pick a chat in the list, or ask in Search or Ask (⌘K): ⌘Return puts what you typed to Porridge."),
            symbol: "bubble.left.and.text.bubble.right"
        )
        transcript.addArrangedSubview(empty)
        empty.heightAnchor.constraint(equalToConstant: 200).isActive = true
        empty.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -48).isActive = true
    }

    private func addBubble(_ entry: ChatEntry) {
        switch entry.role {
        case .user:
            let text = NSTextField(wrappingLabelWithString: entry.text)
            text.font = .preferredFont(forTextStyle: .body)
            text.isSelectable = true
            text.translatesAutoresizingMaskIntoConstraints = false
            let bubble = BubbleView(content: text, tint: .brandSky)
            let row = NSStackView.horizontal([NSView(), bubble], spacing: 0)
            transcript.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -48),
                bubble.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.82),
            ])
        case .assistant:
            var parts: [NSView] = []
            if entry.isError {
                let label = NSTextField.label("⚠︎ " + entry.text, color: .brandDangerText, lines: 0)
                parts.append(label)
            } else {
                let text = SummaryTextView()
                text.show(entry.text)
                parts.append(text)
                // The changes the answer proposes, to confirm.
                let actions = service.actions(for: entry.id)
                if !actions.isEmpty {
                    let cards = ChatActionCardsView(actions: actions)
                    let entryID = entry.id
                    cards.onConfirm = { [weak self] id in
                        guard let self else { return }
                        self.service.confirm(id.map { [$0] }, in: entryID, context: self.library.context)
                    }
                    cards.onCancel = { [weak self] id in
                        self?.service.cancel(id.map { [$0] }, in: entryID)
                    }
                    parts.append(cards)
                }
            }
            let sources = entry.sources
            if !sources.isEmpty {
                let flow = FlowView()
                flow.translatesAutoresizingMaskIntoConstraints = false
                flow.setViews(sources.map { source in
                    // The source wears the symbol of its kind, as in the lists.
                    let symbol = library.note(source.noteID)?.kindSymbol ?? "doc.text"
                    let pill = PillButton(title: source.title, symbol: symbol, tint: .brandSky, target: self, action: #selector(openSource(_:)))
                    pill.identifier = .init(source.noteID.uuidString)
                    // Gone since (deleted, or a copy of a bowl that was left): shown, not opened.
                    let isGone = library.note(source.noteID) == nil
                    pill.isEnabled = !isGone
                    pill.setAccessibilityHelp(isGone ? String(localized: "The note is gone") : String(localized: "Opens the note"))
                    return pill
                })
                parts.append(flow)
            }
            let column = NSStackView.vertical(parts, spacing: Space.m)
            transcript.addArrangedSubview(column)
            column.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -72).isActive = true
            for part in parts { part.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
        }
    }

    // MARK: Actions

    /// Another scope: a new chat starts with it, a running one asks the next question about it.
    @objc private func scopeChosen() {
        let key = scope.selectedItem?.representedObject as? String
        state.chatScope = key
        if let thread, thread.projectID != key {
            thread.projectID = key
            library.save()
        }
    }

    /// Follow-up in Search (this chat), or Ask in Search (a new chat about what the place chose).
    @objc private func followUpTapped() {
        guard let controller = view.window?.windowController as? MainWindowController else { return }
        if let id = thread?.id {
            controller.followUp(in: id)
        } else {
            controller.askNew(about: state.chatScope)
        }
    }

    @objc private func openSource(_ sender: NSButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }), let note = library.note(id) else { return }
        state.reveal(note)
    }
}

/// A rounded tint around a view: the questions of a chat.
final class BubbleView: NSView {
    private let tint: NSColor

    init(content: NSView, tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        addSubview(content)
        content.pinEdges(to: self, insets: NSEdgeInsets(top: Space.macBoxPadding, left: Space.macBoxPadding, bottom: Space.macBoxPadding, right: Space.macBoxPadding))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = tint.withAlphaComponent(0.16).resolved(for: self)
    }
}
