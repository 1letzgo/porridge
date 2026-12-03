import AppKit
import SwiftUI
import UniformTypeIdentifiers


/// The body of a note: one text view (TextKit 2) with headings, lists, checklists and bold/italic, stored as
/// Markdown. The editing rules are the shared ones of `NoteTextCoordinator`; this view gives them an AppKit home,
/// a format bar above the text and the Format menu's commands through the responder chain.
final class NoteEditorView: NSView {
    /// Reads and writes the note's Markdown.
    private let getText: () -> String
    private let setText: (String) -> Void
    let controller = NoteEditorController()
    private(set) var coordinator: NoteTextCoordinator!
    private let textView = NotePlatformTextView(usingTextLayoutManager: true)
    private let scroll = NoteScrollView()
    private let placeholder = NSTextField.label(color: .placeholderTextColor)
    private let formatBar = NSStackView()

    var placeholderText: String {
        get { placeholder.stringValue }
        set { placeholder.stringValue = newValue }
    }

    var isEditable = true {
        didSet {
            textView.isEditable = isEditable
            formatBar.isHidden = !isEditable
        }
    }

    /// Something below the text (a to-do's "Add Subtask"), inside the scrolling page.
    var footer: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let footer { footerStack.addArrangedSubview(footer) }
        }
    }

    private let footerStack = NSStackView()

    init(get: @escaping () -> String, set: @escaping (String) -> Void) {
        getText = get
        setText = set
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        coordinator = NoteTextCoordinator(text: NoteTextBinding(get: get, set: set), controller: controller)

        textView.coordinator = coordinator
        textView.delegate = coordinator
        textView.isRichText = true
        textView.allowsUndo = true
        textView.usesFontPanel = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 6)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = .zero
        textView.font = NoteMarkdown.baseFont(kind: .paragraph)
        textView.setAccessibilityLabel(String(localized: "Note"))

        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        coordinator.textView = textView
        coordinator.load(get())
        controller.bind(coordinator)
        coordinator.observeAppEnd()

        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.font = NoteMarkdown.baseFont(kind: .paragraph)

        // The format bar: the paragraph kinds in a menu, then checklist, outdent, indent.
        formatBar.orientation = .horizontal
        formatBar.spacing = 14
        formatBar.translatesAutoresizingMaskIntoConstraints = false
        let format = NSPopUpButton(frame: .zero, pullsDown: true)
        format.isBordered = false
        format.addItem(withTitle: "")
        format.item(at: 0)?.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: String(localized: "Format"))
        let menu = format.menu!
        for (title, symbol, action) in [
            (String(localized: "style.title", defaultValue: "Title", comment: "Text style: the largest heading; not the title of an entry"), "textformat.size.larger", #selector(makeHeading1(_:))),
            (String(localized: "Heading"), "textformat.size", #selector(makeHeading2(_:))),
            (String(localized: "Subheading"), "textformat.size.smaller", #selector(makeHeading3(_:))),
            (String(localized: "Body"), "text.alignleft", #selector(makeBody(_:))),
        ] as [(String, String, Selector)] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if action == #selector(makeHeading3(_:)) {
                // `####` to `######` in a submenu.
                let headings = NSMenu(title: String(localized: "More Headings"))
                for (title, action) in [(String(localized: "Heading 4"), #selector(makeHeading4(_:))), (String(localized: "Heading 5"), #selector(makeHeading5(_:))),
                                        (String(localized: "Heading 6"), #selector(makeHeading6(_:)))] as [(String, Selector)] {
                    headings.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
                }
                let more = menu.addItem(withTitle: String(localized: "More Headings"), action: nil, keyEquivalent: "")
                more.submenu = headings
            }
        }
        menu.addItem(.separator())
        for (title, symbol, action) in [
            (String(localized: "Bold"), "bold", #selector(toggleBold(_:))),
            (String(localized: "Italic"), "italic", #selector(toggleItalic(_:))),
            (String(localized: "Underline"), "underline", #selector(toggleUnderline(_:))),
            (String(localized: "Strikethrough"), "strikethrough", #selector(toggleStrikethrough(_:))),
            (String(localized: "Highlight"), "highlighter", #selector(toggleHighlight(_:))),
            (String(localized: "Code"), "chevron.left.forwardslash.chevron.right", #selector(toggleCode(_:))),
            (String(localized: "Add Link"), "link.badge.plus", #selector(editLink(_:))),
        ] as [(String, String, Selector)] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        for (title, symbol, action) in [
            (String(localized: "Bulleted List"), "list.bullet", #selector(makeBulleted(_:))),
            (String(localized: "Numbered List"), "list.number", #selector(makeNumbered(_:))),
            (String(localized: "Quote"), "text.quote", #selector(makeQuote(_:))),
        ] as [(String, String, Selector)] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Move Line Up"), action: #selector(moveLineUp(_:)), keyEquivalent: "").image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)
        menu.addItem(withTitle: String(localized: "Move Line Down"), action: #selector(moveLineDown(_:)), keyEquivalent: "").image = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)
        for item in menu.items { item.target = self }
        format.toolTip = String(localized: "Format")
        format.setAccessibilityLabel(String(localized: "Format"))
        formatBar.addArrangedSubview(format)
        // The places of the iPhone's editor bar: Format · Checklist · Insert · ✦ Rewrite · Outdent · Indent.
        func barButton(_ symbol: String, _ label: String, _ action: Selector, tint: NSColor = .brandNavy) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
            button.isBordered = false
            button.contentTintColor = tint
            button.toolTip = label
            return button
        }
        formatBar.addArrangedSubview(barButton("checklist", String(localized: "Checklist"), #selector(makeChecklist(_:))))
        formatBar.addArrangedSubview(barButton("plus.circle", String(localized: "Insert"), #selector(showInsertMenu(_:))))
        let rewrite = barButton("sparkles", String(localized: "Rewrite with AI (⌘J)"), #selector(rewriteFromBar(_:)), tint: .brandProjectText)
        rewrite.setAccessibilityLabel(String(localized: "Rewrite with AI"))
        rewrite.setAccessibilityIdentifier("EditorRewrite")
        formatBar.addArrangedSubview(rewrite)
        formatBar.addArrangedSubview(barButton("decrease.indent", String(localized: "Outdent"), #selector(outdentItems(_:))))
        formatBar.addArrangedSubview(barButton("increase.indent", String(localized: "Indent"), #selector(indentItems(_:))))

        footerStack.orientation = .vertical
        footerStack.alignment = .leading
        footerStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(formatBar)
        addSubview(scroll)
        addSubview(placeholder)
        addSubview(footerStack)
        NSLayoutConstraint.activate([
            formatBar.topAnchor.constraint(equalTo: topAnchor),
            formatBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.topAnchor.constraint(equalTo: formatBar.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerStack.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: Space.xs),
            footerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholder.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 7),
            placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
        ])
        // The text view shows and hides the placeholder with every change of its text (`updateEmpty`).
        textView.placeholderView = placeholder
        tables = Observing { [weak self] in
            guard let self, let request = self.controller.tableRequest else { return }
            self.presentTableEditor(request)
        }
        rewrites = Observing { [weak self] in
            guard let self, let request = self.controller.rewriteRequest else { return }
            self.presentRewrite(request)
        }
        links = Observing { [weak self] in
            guard let self, let request = self.controller.linkRequest else { return }
            self.presentLinkEditor(request)
        }
        // After "[[": the entries to link, under the cursor.
        linkSuggestions = Observing { [weak self] in
            guard let self else { return }
            let results = self.controller.linkResults
            let highlight = self.controller.linkHighlight
            guard let search = self.controller.linkSearch, !results.isEmpty, let window = self.window else {
                self.suggestionPanel.hide()
                return
            }
            let caret = self.textView.firstRect(forCharacterRange: NSRange(location: search.range.location, length: 0), actualRange: nil)
            self.suggestionPanel.show(results, highlight: highlight, under: caret, in: window) { [weak self] candidate in
                self?.controller.chooseLink(candidate)
            }
        }
    }

    private var tables: Observing?
    private var linkSuggestions: Observing?
    private let suggestionPanel = EntryLinkSuggestionPanel()
    private weak var tableSheet: NSViewController?
    private var rewrites: Observing?
    private weak var rewriteSheet: NSViewController?
    private var links: Observing?
    private weak var linkSheet: NSViewController?

    // MARK: Links

    /// Insert Link (⌥⌘K) or Edit Link in a link: the link sheet for the selection, the link or the cursor.
    @objc func editLink(_ sender: Any?) {
        guard isEditable else { return }
        controller.beginLink()
        if controller.linkRequest == nil { NSSound.beep() }
    }

    /// Remove Link: the link at the cursor is plain text again.
    @objc func removeLink(_ sender: Any?) { controller.removeLink() }

    private func presentLinkEditor(_ request: LinkEditRequest) {
        guard linkSheet == nil, let host = window?.contentViewController else { return }
        let view = LinkEditorView(request: request) { [weak self, weak host] result in
            guard let self else { return }
            if let sheet = self.linkSheet { host?.dismiss(sheet) }
            self.linkSheet = nil
            if let result {
                self.controller.finishLink(request, text: result.text, url: result.url)
            } else {
                self.controller.cancelLink()
            }
            self.focus()
        }
        let sheet = NSHostingController(rootView: view)
        sheet.title = request.isEdit ? String(localized: "Edit Link") : String(localized: "Add Link")
        linkSheet = sheet
        host.presentAsSheet(sheet)
    }

    #if DEBUG
    /// The text view, for the debug driver's `ed-…` commands (`DebugEditorDriver`).
    var debugTextView: NotePlatformTextView { textView }

    /// The link sheet's Done with this text and address, as a click on it does (the sheet opened by Insert Link or
    /// Edit Link, `ed-link`). False when no sheet is open.
    func debugFinishLink(text: String, url: String) -> Bool {
        guard let request = controller.linkRequest else { return false }
        if let sheet = linkSheet, let host = window?.contentViewController { host.dismiss(sheet) }
        linkSheet = nil
        controller.finishLink(request, text: text, url: url)
        focus()
        return true
    }

    /// The table sheet that a click on a table opened, if one is up (`ed-click`), and its table.
    var debugTableSheet: (shown: Bool, table: MarkdownTable?) { (tableSheet != nil, controller.tableRequest?.table) }

    /// The table sheet's Done with one cell changed (`ed-table-set <row> <column> <text>`; row 0 the header).
    func debugFinishTable(row: Int, column: Int, text: String) -> Bool {
        guard let request = controller.tableRequest else { return false }
        var table = request.table
        if row == 0, column < table.header.count {
            table.header[column] = text
        } else if row - 1 < table.rows.count, column < table.rows[row - 1].count {
            table.rows[row - 1][column] = text
        } else {
            return false
        }
        if let sheet = tableSheet, let host = window?.contentViewController { host.dismiss(sheet) }
        tableSheet = nil
        controller.finishTable(request, table: table, delete: false)
        focus()
        return true
    }
    #endif

    // MARK: Rewrite with AI

    /// The selection rewritten with AI (⌘J, the text's context menu).
    @objc func rewriteWithAI(_ sender: Any?) { controller.beginRewrite() }

    /// ✦ in the format bar: the selection, or a word on what to select first.
    @objc private func rewriteFromBar(_ sender: Any?) {
        _ = performRewriteFromBar()
    }

    /// What ✦ of the format bar does, the same as the iPhone's ✦: the rewrite sheet for the selection; without one
    /// the notice "Select Text to Rewrite" as a sheet on the window (never an app-modal alert or a menu, so the window
    /// and the debug driver go on). Returns what it did, for the driver (`rewrite-bar`).
    @discardableResult
    func performRewriteFromBar() -> String {
        guard isEditable else {
            NSSound.beep()
            return "beep: not editable"
        }
        guard controller.canRewrite else {
            let title = String(localized: "Select Text to Rewrite")
            let message = String(localized: "Select the words or lines to rewrite, then click ✦ again or press ⌘J.")
            guard let window else { return "ask: no window" }
            // A warning like every alert of the app.
            Alerts.inform(title, message: message, in: window)
            return "ask: \(title) · \(message)"
        }
        controller.beginRewrite()
        return "rewrite sheet"
    }

    private func presentRewrite(_ request: RewriteRequest) {
        guard rewriteSheet == nil, let host = window?.contentViewController else { return }
        let close: () -> Void = { [weak self, weak host] in
            guard let self else { return }
            if let sheet = self.rewriteSheet { host?.dismiss(sheet) }
            self.rewriteSheet = nil
            self.controller.rewriteRequest = nil
            self.focus()
        }
        let view = AIRewriteView(request: request, apply: { [weak self] text, insertBelow in
            self?.controller.finishRewrite(request, text: text, insertBelow: insertBelow) ?? false
        }, close: close)
        let sheet = NSHostingController(rootView: view)
        sheet.title = String(localized: "Rewrite with AI")
        rewriteSheet = sheet
        host.presentAsSheet(sheet)
    }

    // MARK: Insert menu

    /// Heading, checklist, table, image, divider, quote, code, at the cursor.
    @objc private func showInsertMenu(_ sender: NSButton) {
        let menu = NSMenu(title: String(localized: "Insert"))
        for item in NoteInsertItem.allCases where item != .photo {
            if item == .callout {
                // Note, Tip, Important, Warning, Caution (`> [!note]` …).
                let callouts = NSMenu(title: item.title)
                for callout in NoteInsertItem.calloutKinds {
                    callouts.add(callout.title, symbol: callout.symbol, enabled: isEditable) { [weak self] in
                        self?.focus()
                        self?.controller.perform(.insertCallout(callout.kind))
                    }
                }
                let entry = menu.addItem(withTitle: item.title, action: nil, keyEquivalent: "")
                entry.image = NSImage(systemSymbolName: item.systemImage, accessibilityDescription: nil)
                entry.submenu = callouts
                entry.isEnabled = isEditable
            } else if item.isImage {
                menu.add(String(localized: "Image"), symbol: "photo", enabled: isEditable && controller.canInsertImages) { [weak self] in self?.chooseImages() }
            } else {
                menu.add(item.title, symbol: item.systemImage, enabled: isEditable) { [weak self] in self?.controller.insert(item) }
            }
        }
        menu.addItem(.separator())
        menu.add(controller.cursorLink?.isOwn == true ? String(localized: "Edit Link") : String(localized: "Add Link"), symbol: "link.badge.plus", enabled: isEditable) { [weak self] in
            self?.focus()
            self?.editLink(nil)
        }
        // "[[" at the cursor: the entries to link come up under it.
        menu.add(String(localized: "Link to Entry [["), symbol: "link", enabled: isEditable) { [weak self] in
            self?.focus()
            self?.controller.beginEntryLink()
        }
        if let templates = NoteTemplateActions.insertMenu(enabled: isEditable, insert: { [weak self] template in
            self?.controller.insertTemplate(template)
            self?.focus()
        }) {
            menu.addItem(.separator())
            menu.addItem(templates)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// Images from disk, put on the note and shown at the cursor.
    @objc func chooseImages() {
        guard controller.canInsertImages else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let insert: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls { self.controller.insertImage(fileAt: url) }
            self.focus()
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: insert) } else { insert(panel.runModal()) }
    }

    /// The table editor as a sheet of the window; the editor puts its result into the note.
    private func presentTableEditor(_ request: TableEditRequest) {
        guard tableSheet == nil, let host = window?.contentViewController else { return }
        // The sheet is reached weakly: the closure lives in the sheet's own view, and a strong hold would keep it
        // (and `tableSheet`) alive for good, so the table editor would open only once.
        let view = TableEditorView(table: request.table, isNew: request.isNew) { [weak self, weak host] table, delete in
            guard let self else { return }
            if let sheet = self.tableSheet { host?.dismiss(sheet) }
            self.tableSheet = nil
            self.controller.finishTable(request, table: table, delete: delete)
            self.focus()
        }
        let controller = NSHostingController(rootView: view)
        controller.title = request.isNew ? String(localized: "New Table") : String(localized: "Edit Table")
        tableSheet = controller
        host.presentAsSheet(controller)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The note's text changed from outside (dictation, enhancing, the sync): shown unless typing is on its way.
    func reloadIfChanged() {
        let text = getText()
        guard text != coordinator.lastWritten else { return }
        if coordinator.hasPendingCommit {
            mergeTicks(from: text)
        } else {
            coordinator.load(text)
        }
    }

    /// Typing on its way is newer than a text from outside and wins. Boxes ticked or unticked outside in the
    /// meantime (the to-do's box in the list or here, "Mark as Done" in a menu) are kept though: they go into the
    /// editor, and the pending commit writes them back with the typing. Nothing else from outside is taken over.
    /// After the load `lastWritten` is the merged text, so the next reload finds nothing more to merge.
    private func mergeTicks(from outside: String) {
        // A word being composed (marked text) would be torn apart by a reload: typing wins as before.
        guard !textView.hasMarkedText(), let storage = textView.noteStorage else { return }
        let typed = NoteMarkdown.markdown(from: storage)
        let merged = Todos.mergeTicks(base: coordinator.lastWritten, winner: typed, loser: outside)
        guard merged != typed else { return }
        coordinator.load(merged)
        // Written back outside the render that called this; the note's change renders again and finds it settled.
        Task { @MainActor [weak self] in self?.flush() }
    }

    /// Shows the text as it is now, whatever was typed before (the summary edited in place, started again).
    func reload() {
        coordinator.load(getText())
    }

    /// What was typed last goes to the note now.
    func flush() {
        if coordinator.hasPendingCommit { coordinator.flush() }
    }

    func stop() {
        flush()
        coordinator.stopObserving()
        controller.updateLinkSearch(nil)
        suggestionPanel.hide()
    }

    func focus() {
        window?.makeFirstResponder(textView)
    }

    // MARK: Format commands (Format menu, format bar)

    @objc func toggleBold(_ sender: Any?) { controller.perform(.toggleInline("**")) }
    @objc func toggleItalic(_ sender: Any?) { controller.perform(.toggleInline("*")) }
    /// `<u>…</u>` (Markdown has no underline of its own).
    @objc func toggleUnderline(_ sender: Any?) { controller.perform(.toggleInline("<u>")) }
    @objc func toggleStrikethrough(_ sender: Any?) { controller.perform(.toggleInline("~~")) }
    @objc func toggleHighlight(_ sender: Any?) { controller.perform(.toggleInline("==")) }
    @objc func toggleCode(_ sender: Any?) { controller.perform(.toggleInline("`")) }
    @objc func makeHeading1(_ sender: Any?) { controller.perform(.setKind(.heading(1))) }
    @objc func makeHeading2(_ sender: Any?) { controller.perform(.setKind(.heading(2))) }
    @objc func makeHeading3(_ sender: Any?) { controller.perform(.setKind(.heading(3))) }
    @objc func makeHeading4(_ sender: Any?) { controller.perform(.setKind(.heading(4))) }
    @objc func makeHeading5(_ sender: Any?) { controller.perform(.setKind(.heading(5))) }
    @objc func makeHeading6(_ sender: Any?) { controller.perform(.setKind(.heading(6))) }
    @objc func makeBody(_ sender: Any?) { controller.perform(.setKind(.paragraph)) }
    @objc func makeBulleted(_ sender: Any?) { controller.perform(.setKind(.bullet)) }
    @objc func makeNumbered(_ sender: Any?) { controller.perform(.setKind(.numbered)) }
    @objc func makeChecklist(_ sender: Any?) { controller.perform(.setKind(.checklist(checked: false))) }
    @objc func makeQuote(_ sender: Any?) { controller.perform(.setKind(.quote)) }
    @objc func indentItems(_ sender: Any?) { controller.perform(.shift(deeper: true)) }
    @objc func outdentItems(_ sender: Any?) { controller.perform(.shift(deeper: false)) }
    @objc func moveLineUp(_ sender: Any?) { EditorCommands.moveLine(up: true, controller) }
    @objc func moveLineDown(_ sender: Any?) { EditorCommands.moveLine(up: false, controller) }

    func appendChecklistItem() {
        EditorCommands.appendChecklistItem(controller)
        focus()
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(rewriteWithAI(_:)) { return controller.canRewrite }
        if item.action == #selector(editLink(_:)), item.keyEquivalent == "k" {
            item.title = controller.cursorLink?.isOwn == true ? String(localized: "Edit Link") : String(localized: "Insert Link")
        }
        if item.action == #selector(removeLink(_:)) { return isEditable && controller.cursorLink?.isOwn == true }
        return isEditable
    }
}
