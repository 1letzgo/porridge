import AppKit
import AVFoundation
import PDFKit
import SwiftData

private enum NoteTab: Int {
    case summary, note, transcript, article
}

/// One note: its head stays in place (title, link, the meta line, files, state), below it the
/// tab that is chosen scrolls on its own: the summary, the text, the transcript or the article. A meeting's
/// recording plays from the bar at the bottom; the microphone dictates into the text.
final class NoteDetailViewController: NSViewController, NSTextFieldDelegate {
    let note: Note
    private let state: WindowState
    private let startsRecording: Bool
    private let library = Library.shared
    private var processing: ProcessingService { library.processing }

    private let player = AudioPlayback()
    private let dictation = InlineDictation()
    private var dictationStart = 0
    private var liveText = ""
    private var tab = NoteTab.note
    private var observers: [Observing] = []
    private var libraryToken: UUID?
    /// Pages of the document's PDF, once counted (for the meta line).
    private var pageCount: Int?
    private var shownErrors = Set<String>()
    private var isFetchingAudio = false
    private var fetchAudioError: String?
    private var fetchTask: Task<Void, Never>?

    // Head
    private let todoBox = TodoCheckboxButton()
    private let titleField = WrappingTitleField()
    /// Typed in the title since it was last confirmed (`confirmTitle`).
    private var titleEdited = false
    private let sourcePill = PillButton(title: "", symbol: "arrow.turn.up.left", tint: .brandSky, target: nil, action: nil)
    private let linkButton = NSButton()
    /// Facts and set values; a click on a value opens Details at its section.
    private let meta = MetaLineView()
    private let deletedBanner = NSStackView()
    /// In a bowl shared with me to view only.
    private let readOnlyBanner = NSStackView()
    /// "New from Anna", "Changed by Ben", as it was when the note was opened (a value of the meta line).
    private var openedActivity: String?
    private let attachments = AttachmentStripView()
    private let statusPanel = PanelView()
    /// Direction 3: the tabs on the pale blue surface, at most 320 pt wide.
    private let tabs = StripSegmentedControl()
    private var tabOrder: [NoteTab] = []

    // Content
    private let content = NSView()
    private var editor: NoteEditorView!
    private let addSubtask = ActionButton(title: String(localized: "Add Subtask"), symbol: "plus.circle") {}
    private let taskBar = TaskDetectionBarView()
    private let dictationPreview = NSTextView()
    private let dictationPreviewScroll = NSScrollView()
    private let dictationStatus = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .controlAccentColor)
    private let summaryScroll = NSScrollView()
    private let summaryStack = NSStackView()
    private let summaryText = SummaryTextView()
    private let suggestedTodos = SuggestedTodosView()
    private let suggestedEvents = SuggestedEventsView()
    private let madeTodos = MadeTodosView()
    private let summaryModelLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
    private let summaryEmpty = NSStackView()
    private let summaryEmptyMessage = NSTextField.label(color: .secondaryLabelColor, lines: 0)
    private let summarizeButton = PillButton(title: String(localized: "Summarize"), symbol: "sparkles", tint: .brandSky, target: nil, action: nil)
    private let summarizing = NSStackView()
    private let summarizingMessage = NSTextField.label(color: .secondaryLabelColor, lines: 0)
    private let summarizingDetail = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
    private let summaryMenuButton = NSPopUpButton(frame: .zero, pullsDown: true)
    /// Edit Summary: the summary's text while it is edited in place of the Summary tab (no sheet); nil otherwise.
    private var summaryDraft: String?
    private var summaryEditor: NoteEditorView!
    /// The editor with Cancel (Esc) and Done (⌘Return) under it, in the place of the summary's page.
    private let summaryEditing = NSView()
    private let transcript = TranscriptView()
    private let articleScroll = NSScrollView()
    private let articleText = NSTextView()
    private let articleMessage = NSTextField.label(color: .secondaryLabelColor, lines: 0)

    // Bottom
    private lazy var playerBar = PlayerBarView(player: player)
    private let fetchBar = NSStackView()
    private let fetchButton = PillButton(title: String(localized: "Download Recording"), symbol: "arrow.down.circle", tint: .brandSky, target: nil, action: nil)
    private let fetchMessage = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .brandDangerText)
    /// A recording on the device it was made on only (`AudioRetention`): said quietly, nothing to do.
    private let elsewhereHint = NSTextField.label(
        AudioRetention.elsewhereHint, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
    private let micButton = MicButton()
    private let micTime = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .brandNavy)
    private var micTimer: Timer?

    init(note: Note, state: WindowState, startsRecording: Bool) {
        self.note = note
        self.state = state
        self.startsRecording = startsRecording
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Building

    override func loadView() {
        let root = NSView()
        let page = NSView()
        page.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(page)

        // Title, with the to-do's box before it.
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = MacType.font(.title1, weight: .bold)
        titleField.textColor = .brandNavy
        titleField.lineBreakMode = .byWordWrapping
        titleField.usesSingleLineMode = false
        titleField.cell?.wraps = true
        titleField.cell?.isScrollable = false
        titleField.delegate = self
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.setAccessibilityLabel(String(localized: "Title"))
        todoBox.target = self
        todoBox.action = #selector(toggleDone)
        todoBox.translatesAutoresizingMaskIntoConstraints = false
        let titleRow = NSStackView.horizontal([todoBox, titleField], spacing: 10, alignment: .top)

        sourcePill.target = self
        sourcePill.action = #selector(openSource)
        linkButton.isBordered = false
        linkButton.imagePosition = .imageLeading
        linkButton.target = self
        linkButton.action = #selector(openLink)
        linkButton.contentTintColor = .brandLinkText

        let recover = ActionButton(title: String(localized: "Recover")) { [weak self] in self?.recover() }
        let deletedLabel = NSTextField.label(String(localized: "In Recently Deleted"), font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .brandDangerText)
        let deletedIcon = NSImageView(image: .symbol("trash", size: 13, label: nil))
        deletedIcon.contentTintColor = .brandDangerText
        deletedBanner.setViews([deletedIcon, deletedLabel, NSView(), recover], in: .leading)
        deletedBanner.orientation = .horizontal
        deletedBanner.spacing = 8
        let readOnlyLabel = NSTextField.label(String(localized: "Shared with you to view only"), font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .secondaryLabelColor)
        let readOnlyIcon = NSImageView(image: .symbol("eye", size: 13, label: nil))
        readOnlyIcon.contentTintColor = .secondaryLabelColor
        readOnlyBanner.setViews([readOnlyIcon, readOnlyLabel, NSView()], in: .leading)
        readOnlyBanner.orientation = .horizontal
        readOnlyBanner.spacing = 8
        readOnlyBanner.isHidden = true

        meta.onOpen = { [weak self] section in self?.openDetails(at: section) }
        meta.onFile = { [weak self] bowl in
            guard let self else { return }
            Undoable.move([self.note], toBowl: Projects.key(bowl), named: bowl.name, in: self.library.context)
        }
        attachments.onRemove = { [weak self] in self?.removeAttachment($0) }

        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        tabs.target = self
        tabs.action = #selector(tabChosen)
        tabs.setAccessibilityLabel(String(localized: "Show", comment: "Verb: what the tabs do, they show the summary, the note or the transcript"))

        let head = NSStackView.vertical(
            [titleRow, sourcePill, linkButton, meta, deletedBanner, readOnlyBanner, attachments, statusPanel, tabs],
            spacing: 10
        )
        head.setCustomSpacing(4, after: titleRow)
        head.setCustomSpacing(4, after: linkButton)
        head.setCustomSpacing(14, after: meta)

        content.translatesAutoresizingMaskIntoConstraints = false
        buildContent()

        fetchButton.target = self
        fetchButton.action = #selector(fetchRecording)
        fetchBar.setViews([fetchButton, fetchMessage], in: .leading)
        fetchBar.orientation = .vertical
        fetchBar.alignment = .centerX
        fetchBar.spacing = 6
        playerBar.onDelete = { [weak self] in self?.confirmDeleteRecording() }
        elsewhereHint.setAccessibilityIdentifier("RecordingElsewhere")
        elsewhereHint.alignment = .center
        let bottom = NSStackView.vertical([playerBar, fetchBar, elsewhereHint], spacing: Space.s, alignment: .leading)

        page.addSubview(head)
        page.addSubview(content)
        page.addSubview(bottom)

        micButton.target = self
        micButton.action = #selector(toggleDictationAction)
        micTime.wantsLayer = true
        micTime.isHidden = true
        root.addSubview(micButton)
        root.addSubview(micTime)

        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 14),
            page.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Space.m),
            page.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            page.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: Space.macDetailMargin),
            page.widthAnchor.constraint(lessThanOrEqualToConstant: 820),
            {
                let wide = page.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.macDetailMargin)
                wide.priority = .defaultHigh
                return wide
            }(),
            head.topAnchor.constraint(equalTo: page.topAnchor),
            head.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            head.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            titleRow.widthAnchor.constraint(equalTo: head.widthAnchor),
            meta.widthAnchor.constraint(equalTo: head.widthAnchor),
            attachments.widthAnchor.constraint(equalTo: head.widthAnchor),
            statusPanel.widthAnchor.constraint(equalTo: head.widthAnchor),
            deletedBanner.widthAnchor.constraint(equalTo: head.widthAnchor),
            readOnlyBanner.widthAnchor.constraint(equalTo: head.widthAnchor),
            todoBox.widthAnchor.constraint(equalToConstant: 28),
            todoBox.heightAnchor.constraint(equalToConstant: 28),
            content.topAnchor.constraint(equalTo: head.bottomAnchor, constant: Space.m),
            content.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            bottom.topAnchor.constraint(equalTo: content.bottomAnchor, constant: Space.s),
            bottom.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            playerBar.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            fetchBar.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            elsewhereHint.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            micButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            micButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            micTime.trailingAnchor.constraint(equalTo: micButton.leadingAnchor, constant: -10),
            micTime.centerYAnchor.constraint(equalTo: micButton.centerYAnchor),
        ])
        view = root
    }

    private func buildContent() {
        // Note: the editor, the dictation's preview while it runs.
        let note = note
        editor = NoteEditorView(get: { note.text }, set: { [weak self] text in self?.setText(text) })
        editor.controller.attachImage = { [weak self] url in
            guard let self else { return nil }
            return NoteImageAttaching.attach(url, to: note, context: self.library.context, processing: self.processing)
        }
        editor.controller.hasAttachment = { name in note.attachments.contains { $0.fileName == name } }
        editor.controller.noteTitle = { note.title }
        // Typed text and title are stored at the latest 1.5 s after they reached the note, and at once when the app
        // resigns active or ends (`NoteEditorController.scheduleStore`).
        editor.controller.store = { [weak self] in
            guard let self, note.modelContext != nil else { return }
            self.library.save()
        }
        // "[[" links another entry; a click on a link opens it.
        editor.controller.linkCandidates = { [weak self] query in
            guard let self else { return [] }
            return EntryLinks.candidates(for: query, among: self.library.notes, excluding: note.id)
        }
        editor.controller.openEntry = { [weak self] id in
            guard let self, let other = self.library.note(id), !other.isDeleted else { return }
            self.editor.flush()
            self.state.reveal(other)
        }
        // "Make To-do" in the text's context menu over a line or a selection (`LineTodos`).
        editor.controller.lineTodoMaker = LineTodoMaker(note: note, context: library.context)
        addSubtask.setHandler { [weak self] in self?.editor.appendChecklistItem() }
        addSubtask.isBordered = false
        addSubtask.contentTintColor = .brandTaskText
        addSubtask.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        // Lines that read like tasks, offered as to-dos under the text (never on links or saved files).
        taskBar.beforeChange = { [weak self] in self?.editor.flush() }
        taskBar.afterChange = { [weak self] in
            self?.editor.reloadIfChanged()
            self?.library.save()
        }
        editor.footer = NSStackView.vertical([addSubtask, taskBar], spacing: Space.xs)

        dictationPreview.isEditable = false
        dictationPreview.isSelectable = false
        dictationPreview.drawsBackground = false
        dictationPreview.textContainerInset = NSSize(width: 0, height: 6)
        dictationPreview.textContainer?.lineFragmentPadding = 0
        dictationPreview.isVerticallyResizable = true
        dictationPreview.autoresizingMask = [.width]
        dictationPreviewScroll.documentView = dictationPreview
        dictationPreviewScroll.hasVerticalScroller = true
        dictationPreviewScroll.drawsBackground = false
        dictationPreviewScroll.translatesAutoresizingMaskIntoConstraints = false

        // Summary: the text with its menu, or what is being done, or the offer to write one.
        summaryText.onToggleTask = { [weak self] line in
            guard let self else { return }
            SummaryTasks.toggleLine(line, of: self.note, in: self.library.context)
        }
        summaryMenuButton.isBordered = false
        summaryMenuButton.addItem(withTitle: "")
        summaryMenuButton.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: String(localized: "Summary Options"))
        summaryMenuButton.setAccessibilityLabel(String(localized: "Summary Options"))
        summaryMenuButton.toolTip = String(localized: "Summary Options")
        let menu = summaryMenuButton.menu!
        menu.add(String(localized: "Edit Summary"), symbol: "pencil") { [weak self] in self?.perform(.editSummary) }
        menu.add(String(localized: "Insert into Note"), symbol: "text.insert") { [weak self] in self?.perform(.insertSummary) }
        menu.add(String(localized: "Copy"), symbol: "doc.on.doc") { [weak self] in self?.perform(.copySummary) }
        menu.addItem(.separator())
        menu.add(String(localized: "Delete Summary"), symbol: "trash", isDestructive: true) { [weak self] in self?.perform(.deleteSummary) }
        let summaryHead = NSStackView.horizontal([summaryText, summaryMenuButton], spacing: Space.m, alignment: .top)
        summaryText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        summaryText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        summarizeButton.target = self
        summarizeButton.action = #selector(requestSummaryAction)
        let sparkles = NSImageView(image: .symbol("sparkles", size: 36, weight: .light))
        sparkles.contentTintColor = .brandSkyText
        summaryEmptyMessage.alignment = .center
        summaryEmpty.setViews([sparkles, summaryEmptyMessage, summarizeButton], in: .center)
        summaryEmpty.orientation = .vertical
        summaryEmpty.spacing = 14
        summaryEmpty.edgeInsets = NSEdgeInsets(top: Space.xxl, left: 0, bottom: Space.xxl, right: 0)

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.startAnimation(nil)
        let pulse = NSImageView(image: .symbol("sparkles", size: 36, weight: .light))
        pulse.contentTintColor = .brandSkyText
        pulse.addSymbolEffect(.pulse)
        summarizingMessage.alignment = .center
        summarizingDetail.alignment = .center
        summarizing.setViews([pulse, summarizingMessage, spinner, summarizingDetail], in: .center)
        summarizing.orientation = .vertical
        summarizing.spacing = 14
        summarizing.edgeInsets = NSEdgeInsets(top: Space.xxl, left: 0, bottom: Space.xxl, right: 0)

        madeTodos.onOpen = { [weak self] todo in self?.state.reveal(todo) }
        summaryStack.setViews([suggestedTodos, suggestedEvents, summaryHead, summaryModelLabel, madeTodos, summarizing, summaryEmpty], in: .top)
        summaryStack.setCustomSpacing(16, after: suggestedTodos)
        summaryStack.setCustomSpacing(16, after: suggestedEvents)
        summaryStack.setCustomSpacing(18, after: summaryModelLabel)
        summaryStack.orientation = .vertical
        summaryStack.alignment = .leading
        summaryStack.spacing = 12
        summaryStack.translatesAutoresizingMaskIntoConstraints = false
        let summaryDocument = FlippedView()
        summaryDocument.translatesAutoresizingMaskIntoConstraints = false
        summaryDocument.addSubview(summaryStack)
        summaryScroll.documentView = summaryDocument
        summaryScroll.hasVerticalScroller = true
        summaryScroll.autohidesScrollers = true
        summaryScroll.drawsBackground = false
        summaryScroll.translatesAutoresizingMaskIntoConstraints = false

        // Edit Summary: the notes' editor on the summary's text, in place.
        summaryEditor = NoteEditorView(get: { [weak self] in self?.summaryDraft ?? "" }, set: { [weak self] text in
            // The editor hands over its last typing when editing ends: after Done or Cancel it is not taken.
            guard let self, self.summaryDraft != nil else { return }
            self.summaryDraft = text
        })
        summaryEditor.placeholderText = String(localized: "Summary")
        summaryEditor.controller.onCancel = { [weak self] in self?.cancelEditingSummary() }
        let cancelSummary = ActionButton(title: String(localized: "Cancel")) { [weak self] in self?.cancelEditingSummary() }
        cancelSummary.keyEquivalent = "\u{1b}"
        cancelSummary.toolTip = String(localized: "Cancel (Esc)")
        cancelSummary.setAccessibilityIdentifier("SummaryCancel")
        let doneSummary = ActionButton(title: String(localized: "Done")) { [weak self] in self?.finishEditingSummary() }
        doneSummary.keyEquivalent = "\r"
        doneSummary.keyEquivalentModifierMask = .command
        doneSummary.toolTip = String(localized: "Done (⌘Return)")
        doneSummary.setAccessibilityIdentifier("SummaryDone")
        let summaryButtons = NSStackView.horizontal([cancelSummary, doneSummary], spacing: 10, alignment: .centerY)
        summaryButtons.translatesAutoresizingMaskIntoConstraints = false
        summaryEditing.translatesAutoresizingMaskIntoConstraints = false
        summaryEditing.addSubview(summaryEditor)
        summaryEditing.addSubview(summaryButtons)
        NSLayoutConstraint.activate([
            summaryEditor.topAnchor.constraint(equalTo: summaryEditing.topAnchor),
            summaryEditor.leadingAnchor.constraint(equalTo: summaryEditing.leadingAnchor),
            summaryEditor.trailingAnchor.constraint(equalTo: summaryEditing.trailingAnchor),
            summaryButtons.topAnchor.constraint(equalTo: summaryEditor.bottomAnchor, constant: 10),
            summaryButtons.trailingAnchor.constraint(equalTo: summaryEditing.trailingAnchor),
            summaryButtons.bottomAnchor.constraint(equalTo: summaryEditing.bottomAnchor, constant: -Space.s),
        ])
        summaryEditing.isHidden = true

        // Article: the page's text, selectable.
        articleText.isEditable = false
        articleText.isSelectable = true
        articleText.drawsBackground = false
        articleText.font = .preferredFont(forTextStyle: .body)
        articleText.textColor = .labelColor
        articleText.textContainerInset = NSSize(width: 0, height: 4)
        articleText.textContainer?.lineFragmentPadding = 0
        articleText.isVerticallyResizable = true
        articleText.autoresizingMask = [.width]
        articleText.usesFindBar = true
        articleText.setAccessibilityLabel(String(localized: "Article"))
        articleScroll.documentView = articleText
        articleScroll.hasVerticalScroller = true
        articleScroll.autohidesScrollers = true
        articleScroll.drawsBackground = false
        articleScroll.translatesAutoresizingMaskIntoConstraints = false

        transcript.onPlay = { [weak self] segment in
            self?.player.seek(to: segment.start)
            self?.player.play()
        }
        transcript.onAssign = { [weak self] segment, speaker in self?.reassign(segment, to: speaker) }
        // A click on a name: who the speaker is, or only this line to another one.
        transcript.onSpeaker = { [weak self] segment, speaker, anchor in
            guard let self, !self.isLocked else { return }
            SpeakerMenu.make(for: speaker, in: self.note, segment: segment, window: self.view.window)
                .popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
        }

        for view in [editor!, dictationPreviewScroll, summaryScroll, summaryEditing, transcript, articleScroll, dictationStatus] as [NSView] {
            content.addSubview(view)
        }
        content.addSubview(articleMessage)
        for view in [editor!, summaryScroll, summaryEditing, transcript, articleScroll] as [NSView] {
            view.pinEdges(to: content)
        }
        NSLayoutConstraint.activate([
            dictationStatus.topAnchor.constraint(equalTo: content.topAnchor),
            dictationStatus.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            dictationPreviewScroll.topAnchor.constraint(equalTo: dictationStatus.bottomAnchor, constant: Space.s),
            dictationPreviewScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            dictationPreviewScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            dictationPreviewScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            articleMessage.topAnchor.constraint(equalTo: content.topAnchor, constant: Space.s),
            articleMessage.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            articleMessage.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
            summaryDocument.topAnchor.constraint(equalTo: summaryScroll.contentView.topAnchor),
            summaryDocument.leadingAnchor.constraint(equalTo: summaryScroll.contentView.leadingAnchor),
            summaryDocument.widthAnchor.constraint(equalTo: summaryScroll.contentView.widthAnchor),
            summaryStack.topAnchor.constraint(equalTo: summaryDocument.topAnchor),
            summaryStack.leadingAnchor.constraint(equalTo: summaryDocument.leadingAnchor),
            summaryStack.trailingAnchor.constraint(equalTo: summaryDocument.trailingAnchor, constant: -Space.xs),
            summaryStack.bottomAnchor.constraint(equalTo: summaryDocument.bottomAnchor, constant: -Space.m),
            summaryHead.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            suggestedTodos.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            suggestedEvents.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            madeTodos.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            summaryEmpty.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            summarizing.widthAnchor.constraint(equalTo: summaryStack.widthAnchor),
            summaryEmptyMessage.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            summarizingMessage.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    // MARK: Life

    override func viewDidLoad() {
        super.viewDidLoad()
        tab = opensOnSummary || isSummarizing ? .summary : .note
        if let name = note.audioFileName, note.hasLocalAudio { player.load(AudioStore.url(for: name)) }
        // A recording in iCloud is downloaded when its note is opened, then it plays.
        fetchRecordingIfNeeded()
        // Load the speech model right away so the first piece is transcribed without delay.
        Task { try? await ModelManager.shared.ensureASR() }
        dictation.onLiveText = { [weak self] text in
            self?.liveText = text
            self?.renderDictationPreview()
        }
        dictation.onStopRequested = { [weak self] in Task { await self?.finishDictation() } }
        // What someone else added or changed: said once more here, and seen from now on.
        openedActivity = BowlSharing.shared.activityLine(for: note)
        OpenedActivity.remember(openedActivity, for: note.id)
        BowlSharing.shared.markSeen(note)
        countPages()
        observers.append(Observing { [weak self] in self?.render() })
        taskBar.schedule(for: note, immediately: true)
        // Other notes count too: the to-dos made from this one, its bowls.
        libraryToken = library.observe { [weak self] in
            guard let self else { return }
            // Deleted for good (here or on another device): the window closes it; reading it now would trap.
            guard self.note.modelContext == nil || self.library.note(self.note.id) != nil else { return }
            self.render()
        }
        // The appointment (a value of the meta line) changes here and on other devices.
        observers.append(Observing { [weak self] in
            _ = AppointmentLinks.shared.ledger
            self?.renderMeta()
        })
        observers.append(Observing { [weak self] in
            guard let self else { return }
            let time = self.player.isPlaying ? self.player.currentTime : nil
            if self.tab == .transcript { self.transcript.highlight(time: time) }
        })
        observers.append(Observing { [weak self] in
            // The recording was replaced by the joined one.
            guard let self else { return }
            _ = self.note.audioFileName
            self.player.stop()
            if let name = self.note.audioFileName, self.note.hasLocalAudio { self.player.load(AudioStore.url(for: name)) }
            self.fetchAudioError = nil
            self.fetchRecordingIfNeeded()
        })
        // The undo toast (or ⌘Z) takes an enhance back: typing still on its way would otherwise be written over the
        // original text afterwards. With it handed over the text is no longer the enhanced one, and the undo rightly
        // does nothing.
        NotificationCenter.default.addObserver(self, selector: #selector(willUndoEnhance(_:)), name: ProcessingService.willUndoEnhance, object: nil)
    }

    @objc private func willUndoEnhance(_ notification: Notification) {
        guard notification.object as? UUID == note.id else { return }
        editor?.flush()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard startsRecording else { return }
        // A new note that should record right away (Settings: "Record new notes").
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .denied else { return }
        state.draftStartsRecording = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if self.dictation.phase == .idle { await self.toggleDictation() }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        // Leaving the page while the summary is edited keeps what was typed, as closing the old sheet did.
        finishEditingSummary(rendering: false)
        player.stop()
        if dictation.phase == .recording { Task { await finishDictation() } }
        flushEditing()
    }

    override func removeFromParent() {
        finishEditingSummary(rendering: false)
        flushEditing()
        observers.cancelAll()
        library.stopObserving(libraryToken)
        playerBar.stopObserving()
        editor.stop()
        summaryEditor.stop()
        taskBar.stop()
        micTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        super.removeFromParent()
    }

    /// The last letters typed go to the note, and the note is stored.
    func flushEditing() {
        editor?.flush()
        // Leaving the page from the title confirms it too.
        confirmTitle()
        if note.modelContext != nil { library.save() }
    }

    func focusTitle() {
        view.window?.makeFirstResponder(titleField)
    }

    /// The keyboard into the entry: its text where it shows one, else its title (Return in the Inbox rail).
    func focusEntry() {
        if let editor, editor.window != nil, !editor.isHiddenOrHasHiddenAncestor {
            editor.focus()
        } else {
            focusTitle()
        }
    }

    // MARK: State of the note

    private var opensOnSummary: Bool { note.isRecording || note.isLink || note.isStored }
    /// In a bowl shared with me to view only: nothing of the entry can be changed here.
    private var isReadOnly: Bool { !note.isDeleted && BowlSharing.shared.isReadOnly(note) }
    /// Nothing can be changed: the note is in Recently Deleted, or in a bowl I may only see.
    private var isLocked: Bool { note.isDeleted || isReadOnly }
    private var isSummarizing: Bool { processing.summarizing.contains(note.id) }
    private var isEnhancing: Bool { processing.enhancing.contains(note.id) }
    private var stage: String? { processing.stages[note.id] }

    private var canSummarize: Bool {
        stage == nil && !(note.text.isEmpty && note.title.isEmpty && note.segments.isEmpty && (note.pageText ?? "").isEmpty)
    }

    private var canEnhance: Bool {
        stage == nil && !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A recording that is only on another device (not in iCloud) could not be joined with the new part.
    private var canContinueRecording: Bool {
        stage == nil && note.status == .ready && note.pendingAudioFileName == nil && (note.audioFileName == nil || note.hasAudio)
    }

    private func computeTabs() -> [(NoteTab, String)] {
        var list: [(NoteTab, String)] = []
        if opensOnSummary { list.append((.summary, String(localized: "Summary"))) }
        // The tab stays while it is open, even when its text was just cleared.
        if !opensOnSummary || !note.text.isEmpty || tab == .note { list.append((.note, String(localized: "Note"))) }
        if note.isRecording { list.append((.transcript, String(localized: "Transcript"))) }
        if note.isLink {
            list.append((.article, String(localized: "Article")))
        } else if note.attachmentsData != nil, !(note.pageText ?? "").isEmpty {
            list.append((.article, String(localized: "tab.text", defaultValue: "Text", comment: "Noun, a tab: the text read out of the note’s images and PDFs")))
        }
        if !opensOnSummary, note.summary != nil || isSummarizing || tab == .summary { list.append((.summary, String(localized: "Summary"))) }
        return list
    }

    // MARK: Rendering

    private func render() {
        let note = note
        let isTodo = TodoBridge.isTodo(note)
        let isDone = TodoBridge.isDone(note)

        // Head
        todoBox.isHidden = !isTodo
        todoBox.isDone = isDone
        todoBox.isEnabled = !isLocked
        titleField.placeholderString = isTodo ? String(localized: "To-do") : String(localized: "Title")
        if titleField.currentEditor() == nil, titleField.stringValue != note.title { titleField.stringValue = note.title }
        titleField.toolTip = note.title.isEmpty ? nil : note.title
        titleField.isEditable = !isLocked
        titleField.textColor = isDone ? .secondaryLabelColor : .brandNavy
        if let source = TodoBridge.source(of: note) {
            sourcePill.isHidden = false
            sourcePill.title = source.displayTitle
            sourcePill.image = .symbol(source.kindSymbol, size: 11, weight: .semibold)
            sourcePill.setAccessibilityLabel(String(localized: "From \(source.displayTitle)"))
        } else {
            sourcePill.isHidden = true
        }
        if let domain = note.domain, note.linkURL != nil {
            linkButton.isHidden = false
            linkButton.image = .symbol("link", size: 12, weight: .semibold)
            linkButton.attributedTitle = NSAttributedString(string: domain + "  ↗", attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), .foregroundColor: NSColor.brandLinkText,
            ])
            linkButton.setAccessibilityLabel(String(localized: "Open \(domain)"))
        } else {
            linkButton.isHidden = true
        }
        renderMeta()
        deletedBanner.isHidden = !note.isDeleted
        readOnlyBanner.isHidden = !isReadOnly
        // Images shown in the note's text are not listed again.
        let listed = note.attachmentsData == nil ? [] : note.stripAttachments
        attachments.isHidden = listed.isEmpty
        if !listed.isEmpty { attachments.show(listed, canRemove: !isLocked) }
        renderStatus()
        // Tabs
        let list = computeTabs()
        if !list.contains(where: { $0.0 == tab }), let first = list.first { tab = first.0 }
        if list.map(\.0) != tabOrder {
            tabOrder = list.map(\.0)
            tabs.segmentCount = list.count
            for (index, entry) in list.enumerated() {
                tabs.setLabel(entry.1, forSegment: index)
            }
        }
        tabs.isHidden = list.count < 2
        if let index = tabOrder.firstIndex(of: tab) { tabs.selectedSegment = index }

        // Content of the tab
        let dictating = dictation.phase != .idle
        editor.isHidden = tab != .note || dictating
        dictationPreviewScroll.isHidden = tab != .note || !dictating
        dictationStatus.isHidden = tab != .note || !dictating
        // A summary being written meanwhile ends editing in place, keeping what was typed.
        if summaryDraft != nil, isSummarizing || isLocked { finishEditingSummary(rendering: false) }
        summaryScroll.isHidden = tab != .summary || summaryDraft != nil
        summaryEditing.isHidden = tab != .summary || summaryDraft == nil
        transcript.isHidden = tab != .transcript
        articleScroll.isHidden = true
        articleMessage.isHidden = true
        editor.isEditable = !isLocked && !isEnhancing
        editor.placeholderText = isTodo ? String(localized: "Notes and subtasks") : String(localized: "Start typing or dictate")
        addSubtask.isHidden = !(isTodo && !isLocked && !isEnhancing && EditorCommands.available)
        editor.reloadIfChanged()
        if dictating { renderDictationPreview() }

        switch tab {
        case .summary: renderSummary()
        case .transcript:
            transcript.canAssign = !isLocked
            transcript.show(
                note.segments, speakers: note.speakers,
                emptyMessage: note.status == .ready ? String(localized: "No speech was detected.") : String(localized: "The transcript appears here once processing is done."),
                canPlay: note.hasLocalAudio
            )
        case .article: renderArticle()
        case .note: break
        }

        // Bottom
        playerBar.isHidden = !(note.hasLocalAudio && tab != .note)
        fetchBar.isHidden = !(!note.hasLocalAudio && (isFetchingAudio || fetchAudioError != nil || note.canFetchAudio) && tab != .note)
        fetchButton.isEnabled = !isFetchingAudio
        fetchButton.title = isFetchingAudio ? String(localized: "Downloading Recording…") : String(localized: "Download Recording")
        fetchMessage.stringValue = fetchAudioError ?? ""
        fetchMessage.isHidden = fetchAudioError == nil
        elsewhereHint.isHidden = !(fetchBar.isHidden && playerBar.isHidden && note.recordingIsElsewhere && tab != .note)
        renderMic()

        showErrors()
        (view.window?.windowController as? NoteWindowController)?.window?.title = note.displayTitle
    }

    /// What the head and Details read: the live state, with the activity as it was when the note was opened.
    private var entryContext: EntryContext {
        var context = EntryContext.live(for: note, bowls: library.projects, processing: processing)
        if !note.isDeleted { context.activityLine = context.activityLine ?? openedActivity }
        context.pageCount = pageCount
        return context
    }

    private func renderMeta() {
        let context = entryContext
        let items = EntryMeta.items(for: note, context: context)
        meta.show(facts: items.facts, values: items.values, suggestion: EntryMeta.suggestion(for: note, context: context))
    }

    /// The pages of the document's PDF, when its file is here.
    private func countPages() {
        guard let pdf = DocumentFiles.pdf(of: note), AttachmentStore.exists(pdf) else { return }
        pageCount = PDFDocument(url: AttachmentStore.url(for: pdf))?.pageCount
    }

    /// Details of this note: the inspector of the main window at the section, or a popover in a window of its own.
    func openDetails(at section: EntryDetails.Section.Kind?) {
        if let main = view.window?.windowController as? MainWindowController {
            main.split.showDetails(at: section)
            return
        }
        let details = DetailsInspectorViewController(note: note)
        details.preferredContentSize = NSSize(width: 300, height: 460)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = details
        popover.show(relativeTo: meta.bounds, of: meta, preferredEdge: .maxY)
        details.scroll(to: section)
    }

    private func renderStatus() {
        if let stage, !isSummarizing {
            var detail: String?
            if case .downloading(let progress) = ModelManager.shared.asr {
                detail = AppSettings.speechEngine.downloadText(progress)
            }
            statusPanel.show(symbol: nil, spinning: true, text: stage, detail: detail, tint: .brandSky, action: nil)
            statusPanel.isHidden = false
        } else if note.status == .ready, note.isRecording, let message = note.errorMessage, note.speakerMode == .none {
            statusPanel.show(symbol: "person.2.slash", text: message, tint: .systemGray, action: note.hasAudio ? (String(localized: "Detect Speakers Again"), { [weak self] in
                guard let self else { return }
                self.processing.enqueue(.transcript(self.note.id))
            }) : nil)
            statusPanel.isHidden = false
        } else if note.status == .failed {
            var retry: (() -> Void)?
            let note = note
            let processing = processing
            if note.isLink {
                retry = { note.status = .recorded; processing.enqueue(.link(note.id, summarize: false)) }
            } else if note.attachmentsData != nil, !note.isRecording {
                retry = { processing.enqueue(.attachment(note.id)) }
            } else if AudioStore.exists(note.pendingAudioFileName) {
                retry = { processing.enqueue(.note(note.id)) }
            } else if note.hasAudio {
                retry = { processing.enqueue(.transcript(note.id)) }
            }
            statusPanel.show(symbol: "exclamationmark.triangle.fill", text: note.errorMessage ?? String(localized: "Transcription failed"), tint: .systemRed, action: retry.map { (String(localized: "Try Again"), $0) })
            statusPanel.isHidden = false
        } else {
            statusPanel.isHidden = true
        }
    }

    private var summarizeMessage: String {
        note.isRecording
            ? String(localized: "Let AI summarize this meeting – including decisions and action items.")
            : note.isLink ? String(localized: "Let AI summarize this page.") : note.isImage ? String(localized: "Let AI summarize this image.") : note.isFile ? String(localized: "Let AI summarize this file.") : String(localized: "Let AI summarize this note.")
    }

    private func renderSummary() {
        let summarizingNow = isSummarizing
        summarizing.isHidden = !summarizingNow
        if summarizingNow {
            summarizingMessage.stringValue = summarizeMessage
            summarizingDetail.stringValue = [stage, processing.summaryModels[note.id]?.label ?? SummaryService.modelLabel].compactMap { $0 }.joined(separator: "\n")
        }
        let summary = summarizingNow ? nil : note.summary
        if summary == nil {
            suggestedTodos.isHidden = true
            suggestedEvents.isHidden = true
            madeTodos.isHidden = true
        }
        summaryText.superview?.isHidden = summary == nil
        summaryModelLabel.isHidden = summary == nil || note.summaryModel == nil
        summaryEmpty.isHidden = summarizingNow || summary != nil
        if let summary {
            let interactive = !(isLocked || note.isSaved)
            summaryText.onToggleTask = interactive ? { [weak self] line in
                guard let self else { return }
                SummaryTasks.toggleLine(line, of: self.note, in: self.library.context)
            } : nil
            // The tasks of the summary offered as to-dos, and what became of them; never from a saved page or file.
            let made = TodoBridge.madeFrom(note)
            let states = TodoSuggestions.states(note.todoSuggestionsRaw)
            summaryText.isTakenTask = note.isSaved ? nil : { text in
                TodoSuggestions.isTaken(text, states: states, madeTitles: made.map(\.title))
            }
            let pending = isLocked ? [] : note.pendingTodoSuggestions(made: made)
            suggestedTodos.isHidden = pending.isEmpty
            if !pending.isEmpty { suggestedTodos.show(pending, of: note) }
            // The appointments of the summary, opened with Calendar to add; never from a web page.
            let events = isLocked ? [] : note.pendingEventSuggestions
            suggestedEvents.isHidden = events.isEmpty
            if !events.isEmpty { suggestedEvents.show(events, of: note) }
            madeTodos.isHidden = made.isEmpty
            if !made.isEmpty { madeTodos.show(made) }
            // The tasks the card above or the to-dos below show are left out of the summary: each once.
            summaryText.show(note.summaryShown(offered: pending, made: made) ?? summary)
            summaryMenuButton.isHidden = isLocked
            summaryModelLabel.stringValue = note.summaryModel.map { String(localized: "Created with \($0)") } ?? ""
        } else {
            summaryEmptyMessage.stringValue = summarizeMessage
            summarizeButton.isHidden = isLocked
            summarizeButton.isEnabled = canSummarize
        }
    }

    private func renderArticle() {
        if let text = note.pageText, !text.isEmpty {
            articleScroll.isHidden = false
            if articleText.string != text { articleText.string = text }
        } else {
            articleMessage.isHidden = false
            if (stage != nil && !isSummarizing) || note.pageText == nil, note.status != .failed {
                articleMessage.stringValue = String(localized: "The text of the page appears here once it is loaded.")
            } else if note.status != .failed {
                articleMessage.stringValue = note.linkURL != nil
                    ? String(localized: "There is no readable text on this page. Open it in the browser with the link above.")
                    : String(localized: "There is no readable text on this page.")
            } else {
                articleMessage.stringValue = ""
            }
        }
    }

    private func renderMic() {
        let shows = tab == .note && stage == nil && !isLocked
        micButton.isHidden = !shows
        micButton.phase = dictation.phase
        micTime.isHidden = !(shows && dictation.phase == .recording)
        if dictation.phase == .recording {
            if micTimer == nil {
                micTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.micTime.stringValue = self.dictation.recorder.elapsed.clockString
                        self.micButton.level = CGFloat(self.dictation.recorder.levels.max() ?? 0)
                    }
                }
            }
        } else {
            micTimer?.invalidate()
            micTimer = nil
            micButton.level = 0
        }
        // What the dictation is doing, above its preview.
        switch dictation.phase {
        case .polishing:
            dictationStatus.stringValue = String(localized: "Polishing…")
        case .recording:
            if case .downloading = ModelManager.shared.asr {
                dictationStatus.stringValue = String(localized: "Downloading speech model…")
            } else {
                switch dictation.live.phase {
                case .idle, .preparing, .downloading: dictationStatus.stringValue = String(localized: "Starting…")
                case .running: dictationStatus.stringValue = String(localized: "Listening…")
                case .unavailable: dictationStatus.stringValue = String(localized: "No live preview – the text appears when you stop")
                }
            }
        case .idle:
            dictationStatus.stringValue = ""
        }
    }

    /// The note while dictating: the live text in the accent color where it will go.
    private func renderDictationPreview() {
        let text = note.text
        let split = text.index(text.startIndex, offsetBy: min(dictationStart, text.count))
        let before = String(text[..<split])
        let after = String(text[split...])
        let live = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = !live.isEmpty && !before.isEmpty && before.last?.isWhitespace == false ? " " : ""
        let font = NSFont.preferredFont(forTextStyle: .body)
        let result = NSMutableAttributedString(string: before, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        result.append(NSAttributedString(string: lead + live, attributes: [.font: font, .foregroundColor: NSColor.controlAccentColor]))
        result.append(NSAttributedString(string: "▍", attributes: [.font: font, .foregroundColor: NSColor.controlAccentColor]))
        result.append(NSAttributedString(string: after, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        dictationPreview.textStorage?.setAttributedString(result)
        dictationPreview.scrollToEndOfDocument(nil)
    }

    /// Errors of the queue and the dictation, each told once.
    private func showErrors() {
        if let error = processing.summaryErrors[note.id], !shownErrors.contains("summary" + error) {
            shownErrors.insert("summary" + error)
            Alerts.inform(String(localized: "Summary Failed"), message: error, in: view.window)
            processing.clearSummaryError(note.id)
        }
        if let error = processing.enhanceErrors[note.id], !shownErrors.contains("enhance" + error) {
            shownErrors.insert("enhance" + error)
            Alerts.inform(String(localized: "Enhance Failed"), message: error, in: view.window)
            processing.clearEnhanceError(note.id)
        }
        if let error = dictation.errorMessage, dictation.phase == .idle {
            Alerts.inform(String(localized: "Can't Dictate"), message: error, in: view.window)
            dictation.dismissError()
        }
    }

    // MARK: Editing

    private func setText(_ text: String) {
        let old = note.text
        guard text != old else { return }
        note.text = text
        note.updatedAt = Date()
        // A box ticked in the editor, a subtask added: the to-do follows.
        TodoBridge.follow(note, from: old)
        saveIfFilled()
        // A box ticked in the editor is stored at once (typing waits for the system's own saving).
        if editor?.controller.takeSaveRequest() == true, note.modelContext != nil { library.save() } else { editor?.controller.scheduleStore() }
        taskBar.schedule(for: note)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === titleField else { return }
        note.title = titleField.stringValue
        titleField.invalidateIntrinsicContentSize()
        note.titleIsCustom = true
        note.updatedAt = Date()
        titleEdited = true
        saveIfFilled()
        editor?.controller.scheduleStore()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === titleField else { return }
        confirmTitle()
    }

    /// Return or leaving the title after typing in it: a to-do takes a day typed at its end or start as its due day
    /// ("Call Mom tomorrow", `Undoable.dueFromTitle`, with the undo toast and ⌘Z).
    private func confirmTitle() {
        guard titleEdited else { return }
        titleEdited = false
        guard !isLocked, Undoable.dueFromTitle(note, in: library.context) else { return }
        if titleField.currentEditor() == nil { titleField.stringValue = note.title }
        titleField.invalidateIntrinsicContentSize()
        render()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Return in the title goes on in the text.
        if control === titleField, commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if tab == .note, !editor.isHidden { editor.focus() } else { view.window?.makeFirstResponder(nil) }
            return true
        }
        return false
    }

    /// Stores a new note the first time it has a title or text.
    private func saveIfFilled() {
        guard NoteEditing.insertIfFilled(note, into: library.context) else { return }
        library.save()
    }

    private func addTag() {
        Alerts.ask(String(localized: "New Tag"), placeholder: String(localized: "Tag"), action: String(localized: "Add"), in: view.window) { [weak self] text in
            guard let self else { return }
            let tag = Note.cleanTag(text)
            guard !tag.isEmpty, !self.note.tags.contains(where: { $0.lowercased() == tag.lowercased() }) else { return }
            self.note.labels.append(tag)
            self.saveIfFilled()
            self.library.save()
        }
    }

    /// Takes a file off the note (`NoteEditing.removeAttachment`: the file goes after a grace period).
    private func removeAttachment(_ attachment: Attachment) {
        NoteEditing.removeAttachment(attachment, from: note, processing: processing)
        library.save()
    }

    private func reassign(_ segment: TranscriptSegment, to speaker: Speaker) {
        NoteEditing.reassign(segment, to: speaker, in: note)
        library.save()
    }

    @objc private func toggleDone() {
        // What the box showed when it was clicked, before the typing that is handed over now moves it.
        let done = !TodoBridge.isDone(note)
        // A commit still pending would otherwise write the unticked subtasks back over "done".
        editor.flush()
        TodoBridge.setDone(done, note)
    }

    @objc private func openSource() {
        guard let source = TodoBridge.source(of: note) else { return }
        state.reveal(source)
    }

    @objc private func openLink() {
        if let url = note.linkURL { NSWorkspace.shared.open(url) }
    }

    @objc private func tabChosen() {
        guard tabs.selectedSegment >= 0, tabs.selectedSegment < tabOrder.count else { return }
        show(tabOrder[tabs.selectedSegment])
    }

    private func show(_ next: NoteTab) {
        guard computeTabs().contains(where: { $0.0 == next }) || next == .summary || next == .note else { return }
        if tab == .note { editor.flush() }
        // Another tab: the summary edited in place keeps what was typed.
        if tab == .summary, next != .summary { finishEditingSummary(rendering: false) }
        tab = next
        render()
    }

    private func recover() {
        NoteStore.restore(note, in: library.context)
        state.selection.removeAll { $0 == note.id }
    }

    @objc private func requestSummaryAction() { perform(.summarize) }

    // MARK: Edit Summary (in place)

    /// The summary's text turns into the editor where it stood, the cursor in it.
    private func startEditingSummary() {
        guard !isLocked, !isSummarizing, summaryDraft == nil else { return }
        editor.flush()
        // A summary begun from nothing: the empty text keeps the automatic one away meanwhile, as before.
        summaryDraft = NoteEditing.beginSummaryEdit(note, reservesSummary: true)
        summaryEditor.reload()
        tab = .summary
        render()
        DispatchQueue.main.async { [weak self] in self?.summaryEditor.focus() }
    }

    /// Done (⌘Return), another tab, leaving the page: the edited text is the summary (an emptied one is removed).
    private func finishEditingSummary(rendering: Bool = true) {
        guard summaryDraft != nil else { return }
        summaryEditor.flush()
        let text = summaryDraft ?? ""
        summaryDraft = nil
        NoteEditing.finishSummaryEdit(note, text: text)
        library.save()
        endSummaryEditor(rendering: rendering)
    }

    /// Cancel (Esc): the summary stays as it was.
    private func cancelEditingSummary() {
        guard summaryDraft != nil else { return }
        summaryDraft = nil
        // One begun from nothing is nothing again.
        NoteEditing.cancelSummaryEdit(note, reservedSummary: true)
        endSummaryEditor(rendering: true)
    }

    /// The editor gives up the keyboard focus (its last typing is not taken any more) and the summary shows again.
    private func endSummaryEditor(rendering: Bool) {
        if let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: summaryEditor) {
            view.window?.makeFirstResponder(nil)
        }
        if rendering { render() }
    }

    // MARK: Recording

    private func confirmDeleteRecording() {
        Alerts.confirm(
            String(localized: "Delete Recording?"),
            message: AudioStore.deleteRecordingMessage(for: note.audioFileName),
            action: String(localized: "Delete Recording"), in: view.window
        ) { [weak self] in
            guard let self else { return }
            self.player.stop()
            AudioStore.delete(self.note.audioFileName)
            self.note.audioFileName = nil
            self.library.save()
        }
    }

    /// Downloads the recording when it is in iCloud and not here yet (after the container was found at launch).
    private func fetchRecordingIfNeeded() {
        guard fetchTask == nil, note.audioFileName != nil, !note.hasLocalAudio else { return }
        fetchTask = Task { @MainActor [weak self] in
            _ = await AudioStore.remoteStore()
            guard let self else { return }
            self.fetchTask = nil
            if let name = self.note.audioFileName, self.note.hasLocalAudio {
                self.player.load(AudioStore.url(for: name))
                self.render()
            } else if self.note.canFetchAudio, self.fetchAudioError == nil {
                self.fetchRecording()
            } else {
                self.render()
            }
        }
    }

    @objc private func fetchRecording() {
        guard let name = note.audioFileName, !isFetchingAudio else { return }
        isFetchingAudio = true
        fetchAudioError = nil
        render()
        Task { @MainActor [weak self] in
            var failure: String?
            do {
                try await AudioStore.download(name)
            } catch {
                failure = error.localizedDescription
            }
            guard let self else { return }
            self.isFetchingAudio = false
            self.fetchAudioError = failure
            if failure == nil, self.note.audioFileName == name { self.player.load(AudioStore.url(for: name)) }
            self.render()
        }
    }

    // MARK: Dictation

    @objc private func toggleDictationAction() {
        Task { await toggleDictation() }
    }

    private func toggleDictation() async {
        switch dictation.phase {
        case .idle:
            // The text appears where the cursor was.
            if tab != .note { tab = .note }
            editor.flush()
            dictationStart = editor.controller.cursorOffset
            liveText = ""
            view.window?.makeFirstResponder(nil)
            await dictation.start(title: note.title.isEmpty ? String(localized: "Note") : note.title)
            render()
        case .recording:
            await finishDictation()
        case .polishing:
            break
        }
    }

    /// Stops recording and puts the final transcript of the whole recording into the note.
    private func finishDictation() async {
        guard let result = await dictation.stop() else { return }
        insertDictated(result.text)
        liveText = ""
        saveIfFilled()
        // The words are in the stored note first; then the recording goes (or stays: Keep Audio, nothing recognized).
        let context = library.context
        NoteEditing.finishDictationRecording(result.fileName, dictated: result.text, in: note, save: { try context.save() })
        if note.modelContext != nil { library.save() }
        render()
    }

    /// Inserts the dictated text where the dictation started.
    private func insertDictated(_ dictated: String) {
        guard let text = NoteEditing.inserting(dictated, into: note.text, at: dictationStart) else { return }
        setText(text)
        editor.reloadIfChanged()
    }

    // MARK: Commands (menu bar, More menu)

    func perform(_ command: NoteCommand) {
        switch command {
        case .summarize:
            editor.flush()
            NoteSheets.summaryOptions(for: note, in: self)
        case .enhance:
            editor.flush()
            NoteSheets.enhanceOptions(for: note, in: self)
        case .undoEnhance:
            // Typing still on its way would otherwise be written over the original text afterwards. With it
            // handed over the text is no longer the enhanced one, and the undo rightly does nothing.
            editor.flush()
            processing.undoEnhance(note)
        case .editSummary:
            startEditingSummary()
        case .insertSummary:
            guard let summary = note.summary else { return }
            // The typing of the last moment first: a pending commit would drop the summary again.
            editor.flush()
            setText(note.text.isEmpty ? summary : note.text + "\n\n" + summary)
            editor.reloadIfChanged()
            library.save()
        case .copySummary:
            guard let summary = note.summary else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(summary, forType: .string)
        case .deleteSummary:
            Alerts.confirm(String(localized: "Delete Summary?"), message: String(localized: "Your edits and check marks in it are lost. You can write a new one at any time."), action: String(localized: "Delete Summary"), in: view.window) { [weak self] in
                guard let self else { return }
                SummaryService.removeSummary(self.note)
                self.library.save()
            }
        case .continueRecording:
            if note.summary == nil {
                NoteSheets.continueRecording(note, in: self)
            } else {
                Alerts.confirm(String(localized: "Continue Recording?"), message: String(localized: "The new part is added to the meeting. The summary is removed and can be written again."), action: String(localized: "Continue"), isDestructive: false, in: view.window) { [weak self] in
                    guard let self else { return }
                    NoteSheets.continueRecording(self.note, in: self)
                }
            }
        case .splitIntoBowl:
            editor.flush()
            presentAsSheet(SplitNoteViewController(note: note) { [weak self] change in
                guard let self else { return }
                self.library.setNeedsReload()
                self.render()
                BowlMaking.offerUndo(change, in: self.library.context)
            })
        case .merge:
            NoteSheets.merge(note, in: self)
        case .export:
            if note.isRecording, !note.isLink {
                NoteSheets.export(note, in: self)
            } else {
                exportAsText()
            }
        case .deleteRecording:
            confirmDeleteRecording()
        case .loadPageAgain:
            guard note.isLink else { return }
            note.status = .recorded
            processing.enqueue(.link(note.id, summarize: false))
        case .dictate:
            toggleDictationAction()
        case .addTag:
            addTag()
        case .toggleTodo:
            toggleDone()
        case .convertTodo:
            TodoBridge.setTodo(!TodoBridge.isTodo(note), note)
        case .suggestTodos:
            // The tasks of the summary as to-dos again, dismissed ones included.
            TodoSuggestions.suggestAgain(note, in: library.context)
            show(.summary)
        case .showSummary: show(.summary)
        case .showNote: show(.note)
        case .showTranscript: show(.transcript)
        case .showArticle: show(.article)
        case .removeAppointment:
            AppointmentLinks.shared.link(note, to: nil, in: nil)
        case .setSender:
            Alerts.ask(
                String(localized: "Sender"), message: String(localized: "Leave it empty to remove the sender."), placeholder: String(localized: "Company, office or person"),
                value: note.documentInfo?.correspondent ?? "", action: String(localized: "Set"), validate: { _ in true }, in: view.window
            ) { [weak self] sender in
                guard let self else { return }
                Undoable.apply(.sender(sender), to: [self.note], in: self.library.context)
            }
        case .editDocument:
            DocumentInfoSheet.edit(note, in: view.window)
        case .editPages:
            PDFPageEditorController.open(note, in: view.window)
        case .addPagesFromFile:
            PDFPageEditorController.open(note, in: view.window, addingFromFile: true)
        case .openInBrowser:
            openLink()
        case .copyLink:
            guard let url = note.linkURL else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        case .saveAsTemplate:
            editor.flush()
            NoteTemplateActions.saveAsTemplate(note, in: view.window)
        case .copyText:
            editor.flush()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(EntryMenus.copyText(for: note), forType: .string)
        case .copyAsMarkdown:
            editor.flush()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(EntryMenus.markdownText(for: note), forType: .string)
        }
    }

    /// Whether a command applies now; sets the item's title where it depends on the note.
    func validate(_ command: NoteCommand, item: NSMenuItem) -> Bool {
        // Nothing changes on a note in Recently Deleted, or in a bowl shared with me to view only.
        let deleted = isLocked
        switch command {
        case .summarize:
            item.title = note.summary == nil ? String(localized: "Summarize with AI") : String(localized: "Summarize Again with AI")
            return !deleted && !isSummarizing && canSummarize
        case .enhance:
            return !deleted && !opensOnSummary && canEnhance
        case .undoEnhance:
            return !deleted && processing.canUndoEnhance(note)
        case .editSummary:
            return !deleted && !isSummarizing
        case .copySummary:
            return note.summary != nil && !note.isDeleted
        case .insertSummary:
            return note.summary != nil && !deleted
        case .deleteSummary:
            return note.summary != nil && !deleted
        case .continueRecording:
            return !deleted && note.isRecording && !note.isLink && canContinueRecording
        case .splitIntoBowl:
            return !deleted && stage == nil && NoteSplitter.canSplit(note)
        case .merge:
            return !deleted && !note.segments.isEmpty && stage == nil && note.status == .ready
        case .export:
            return true
        case .deleteRecording:
            return !deleted && note.hasAudio
        case .loadPageAgain:
            return !deleted && note.isLink && stage == nil
        case .dictate:
            item.title = dictation.phase == .recording ? String(localized: "Stop Dictation") : String(localized: "Dictate")
            return !deleted && stage == nil && dictation.phase != .polishing
        case .addTag:
            return !deleted
        case .toggleTodo:
            item.title = TodoBridge.isDone(note) ? String(localized: "Mark as Not Done") : String(localized: "Mark as Done")
            return !deleted && TodoBridge.isTodo(note)
        case .convertTodo:
            item.title = TodoBridge.isTodo(note) ? String(localized: "Convert to Note") : String(localized: "Convert to To-do")
            item.isHidden = !TodoBridge.available
            return !deleted && TodoBridge.canBeTodo(note)
        case .suggestTodos:
            return !deleted && note.summary != nil && !note.isSaved && !note.isTodo && !isSummarizing
        case .showSummary: return computeTabs().contains { $0.0 == .summary }
        case .showNote: return computeTabs().contains { $0.0 == .note }
        case .showTranscript: return computeTabs().contains { $0.0 == .transcript }
        case .showArticle: return computeTabs().contains { $0.0 == .article }
        case .removeAppointment:
            return !deleted && AppointmentLinks.shared.appointment(for: note.id) != nil
        case .setSender, .editDocument:
            return !deleted && note.isStored && !note.attachments.isEmpty
        case .editPages, .addPagesFromFile:
            return !deleted && stage == nil && DocumentFiles.pdf(of: note) != nil
        case .openInBrowser, .copyLink:
            return note.linkURL != nil && !note.isDeleted
        case .saveAsTemplate:
            return !note.isDeleted && !note.isLink && !note.isStored
        case .copyText:
            return !note.isDeleted
        case .copyAsMarkdown:
            return !note.isDeleted && !note.isLink && !note.isStored
        }
    }

    /// Notes, links and files leave as a text file.
    private func exportAsText() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (note.displayTitle.isEmpty ? "Note" : note.displayTitle) + ".md"
        panel.allowedContentTypes = [.plainText]
        guard let window = view.window else { return }
        let text = note.exportText
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    #if DEBUG
    /// The body's editor, for the debug driver's `ed-…` commands (`DebugEditorDriver`).
    var debugEditor: NoteEditorView { editor }

    func debugSuggestions(_ command: String) {
        suggestedTodos.debug(command)
    }

    func debugEvents(_ command: String) {
        suggestedEvents.debug(command)
    }

    /// ✦ of the format bar as a click on it does; what it showed (`DebugDriver`, `rewrite-bar`).
    func debugRewriteFromBar() -> String { editor.performRewriteFromBar() }

    func debugType(title: String? = nil, body: String? = nil) {
        if let title {
            titleField.stringValue = title
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: titleField))
        }
        if let body {
            editor.flush()
            setText(note.text.isEmpty ? body : note.text + "\n" + body)
            editor.reloadIfChanged()
        }
    }
    #endif
}

/// A view whose origin is at the top, for documents of scroll views.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A flat panel with a symbol or a spinner, a line of text and maybe a button: the state of a note.
final class PanelView: NSView {
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let label = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), lines: 0)
    private let detail = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
    private let button = ActionButton(title: "") {}
    private var tint: NSColor = .brandSky
    private var row = NSStackView()
    /// The button's own line under the text, used while the panel is narrower than `stackedBelowWidth`.
    private let actionRow = NSStackView()
    /// Below this width the button leaves the text's line for a line of its own, so the text keeps the panel's whole
    /// width (the Inbox's bundle card at the list's narrowest, 260 pt: four lines beside "Review", now two). 0: never.
    var stackedBelowWidth: CGFloat = 0
    private var isStacked = false
    /// The wash of the tint (direction 3: the Inbox's bundle hint 15 % with a corner of 8).
    var washAlpha: CGFloat = 0.12
    var cornerRadius: CGFloat = 12 { didSet { layer?.cornerRadius = cornerRadius } }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Wrapping, not one truncated line (a truncating line break mode makes a text field single-line).
        label.lineBreakMode = .byWordWrapping
        detail.lineBreakMode = .byWordWrapping
        let text = NSStackView.vertical([label, detail], spacing: Space.xxs)
        row = NSStackView.horizontal([icon, spinner, text, NSView(), button], spacing: 10)
        actionRow.orientation = .horizontal
        actionRow.isHidden = true
        let column = NSStackView.vertical([row, actionRow], spacing: Space.s)
        addSubview(column)
        column.pinEdges(to: self, insets: NSEdgeInsets(top: Space.macBoxPadding, left: Space.macBoxPadding, bottom: Space.macBoxPadding, right: Space.macBoxPadding))
        row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = tint.withAlphaComponent(washAlpha).resolved(for: self)
    }

    /// The text wraps at the width the panel leaves it (a narrow list column), instead of being cut off.
    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let stacked = stackedBelowWidth > 0 && !button.isHidden && bounds.width < stackedBelowWidth
        if stacked != isStacked {
            isStacked = stacked
            if stacked {
                row.removeView(button)
                actionRow.addArrangedSubview(button)
                // Under the text, not under the symbol.
                actionRow.edgeInsets = NSEdgeInsets(top: 0, left: icon.isHidden ? 0 : icon.fittingSize.width + 10, bottom: 0, right: 0)
            } else {
                actionRow.removeView(button)
                row.addArrangedSubview(button)
            }
            actionRow.isHidden = !stacked
        }
        // The panel's insets and the parts beside the text, each with the row's spacing.
        var others: CGFloat = 12 + 12
        for view in [icon, spinner] + (stacked ? [] : [button]) where !view.isHidden { others += view.fittingSize.width + 10 }
        let width = max(bounds.width - others - 10, 80)
        var changed = false
        for field in [label, detail] where abs(field.preferredMaxLayoutWidth - width) > 0.5 {
            field.preferredMaxLayoutWidth = width
            field.invalidateIntrinsicContentSize()
            changed = true
        }
        if changed { needsLayout = true }
    }

    func show(symbol: String?, spinning: Bool = false, text: String, detail: String? = nil, tint: NSColor, action: (String, () -> Void)?) {
        self.tint = tint
        icon.isHidden = symbol == nil
        if let symbol { icon.image = .symbol(symbol, size: 14, weight: .semibold) }
        icon.contentTintColor = tint.readable
        if spinning { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        // A stopped spinner takes no room (the Inbox's one-line bundle card needs it).
        spinner.isHidden = !spinning
        label.stringValue = text
        label.textColor = tint == .systemRed ? .brandDangerText : tint == .brandProject ? .brandProjectText : .labelColor
        self.detail.stringValue = detail ?? ""
        self.detail.isHidden = detail == nil
        button.isHidden = action == nil
        actionRow.isHidden = !isStacked || action == nil
        needsLayout = true
        if let action {
            button.title = action.0
            button.setHandler(action.1)
        }
        needsDisplay = true
        updateLayer()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([text, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// The round microphone of the note page: sky to dictate, red while recording (it grows with the voice), a
/// spinner while the text is polished.
final class MicButton: NSButton {
    var phase: InlineDictation.Phase = .idle { didSet { update() } }
    var level: CGFloat = 0 { didSet { needsDisplay = true } }
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 64).isActive = true
        heightAnchor.constraint(equalToConstant: 64).isActive = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        spinner.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        spinner.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func update() {
        toolTip = phase == .recording ? String(localized: "Stop Dictation") : String(localized: "Dictate")
        setAccessibilityLabel(toolTip)
        isEnabled = phase != .polishing
        if phase == .polishing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let recording = phase == .recording
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        if recording {
            let halo = 24 * (1 + min(level, 1) * 0.35)
            NSColor.systemRed.withAlphaComponent(0.25).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)).fill()
        }
        let radius: CGFloat = 23
        let circle = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = (recording ? NSColor.systemRed : NSColor.brandSky).withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        (recording ? NSColor.systemRed : NSColor.brandSky).withAlphaComponent(isHighlighted ? 0.8 : 1).setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()
        guard phase != .polishing else { return }
        let symbol = NSImage.symbol(recording ? "stop.fill" : "mic.fill", size: 19, weight: .semibold).tinted(recording ? .white : .brandOnFill)
        symbol.draw(in: NSRect(x: center.x - symbol.size.width / 2, y: center.y - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
    }
}

/// The entry's title in the head: wraps at the width the column gives it (a narrow window), instead of losing its end.
final class WrappingTitleField: NSTextField {
    /// An editable field reports one line by itself; its height here is that of the wrapped text at its width.
    override var intrinsicContentSize: NSSize {
        guard let cell, preferredMaxLayoutWidth > 0 else { return super.intrinsicContentSize }
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: preferredMaxLayoutWidth, height: .greatestFiniteMagnitude))
        return NSSize(width: super.intrinsicContentSize.width, height: ceil(size.height))
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        if abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}
