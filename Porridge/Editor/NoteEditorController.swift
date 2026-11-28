import Foundation
import Observation

/// Lets the note screen reach into the editor: cursor position, keyboard, formatting.
@MainActor
@Observable
final class NoteEditorController {
    @ObservationIgnored private weak var coordinator: NoteTextCoordinator?
    /// The body is being edited (the format bar is showing above the keyboard).
    var isEditing = false {
        didSet { if !isEditing { updateLinkSearch(nil) } }
    }
    /// Nothing typed: follows every key press, while the note hears of the text only shortly after.
    var isEmpty = true

    /// A table to edit (one just inserted, or one tapped): the screen shows `TableEditorView` for it.
    var tableRequest: TableEditRequest?
    /// iOS: where to pick an image from; the screen shows the photo picker or the file importer.
    var imagePicker: ImagePickerSource?
    /// A selection to rewrite with AI: the screen shows `AIRewriteView` for it.
    var rewriteRequest: RewriteRequest?

    /// Set by the note's screen: puts an image file on the note as an attachment and returns it. Without it (a
    /// summary, a note that cannot take files) images cannot be inserted.
    @ObservationIgnored var attachImage: ((URL) -> Attachment?)? {
        didSet { canInsertImages = attachImage != nil }
    }
    private(set) var canInsertImages = false
    /// Set with `attachImage`: whether a file (by its stored name) is one of this note's attachments already.
    @ObservationIgnored var hasAttachment: ((String) -> Bool)?

    /// Markdown pasted from another note shows that note's files: each image not on this note yet is copied onto it
    /// (a file of its own), and the text points to the copy. Images whose file is not here stay as they are.
    func adoptingImages(in markdown: String) -> String {
        guard let attachImage, let hasAttachment else { return markdown }
        var text = markdown
        for name in Set(NoteImageRef.fileNames(in: markdown)) where !hasAttachment(name) {
            let source = AudioStore.url(for: name, kind: .attachment)
            guard FileManager.default.fileExists(atPath: source.path),
                  let data = try? Data(contentsOf: source),
                  let copy = try? InlineImages.temporaryFile(data, name: "Image", extension: source.pathExtension) else { continue }
            defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
            guard let attachment = attachImage(copy) else { continue }
            text = text.replacingOccurrences(of: "(attachment:\(name))", with: "(attachment:\(attachment.fileName))")
        }
        return text
    }

    /// A box was ticked or unticked: the text was handed to the note at once (not after the pause typing waits for),
    /// and the note's screen stores it right away when it hears of it (`takeSaveRequest`), so the tick is kept even
    /// when the app is ended moments later.
    @ObservationIgnored private var wantsSave = false

    func requestSave() { wantsSave = true }

    /// Whether the editor asked for the note to be stored now (once per request).
    func takeSaveRequest() -> Bool {
        defer { wantsSave = false }
        return wantsSave
    }

    // MARK: Storing typed text

    /// Stores the note's store (the screen sets it: SwiftData's `save()`). Typing reaches the note 0.4 s after the last
    /// key (`NoteTextCoordinator.commit`); SwiftData's own saving may wait much longer, so an app ended seconds after
    /// typing lost it (owner check of 2026-11-28: "J1 C" came back as "J1" without its text). Typed text is stored at
    /// the latest `storeDelay` after it reached the note: at most one save per `storeDelay` while typing goes on,
    /// never one per key.
    @ObservationIgnored var store: (() -> Void)?

    /// How long typed text may wait for its save at most (after reaching the note).
    @ObservationIgnored var storeDelay: Duration = .milliseconds(1500)

    @ObservationIgnored private var storeTask: Task<Void, Never>?

    /// A save is planned (`scheduleStore`).
    var hasPlannedStore: Bool { storeTask != nil }

    /// The note changed by typing (its text or its title): it is stored within `storeDelay`, together with every change
    /// that comes until then.
    func scheduleStore() {
        guard store != nil, storeTask == nil else { return }
        storeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.storeDelay ?? .milliseconds(1500))
            guard let self, !Task.isCancelled else { return }
            self.storeTask = nil
            self.store?()
        }
    }

    /// Stores at once (the app resigns active, goes to the background or ends).
    func storeNow() {
        storeTask?.cancel()
        storeTask = nil
        store?()
    }

    /// The note's title, for `{{title}}` in a template inserted into it.
    @ObservationIgnored var noteTitle: (() -> String)?

    /// A note template's text put in at the cursor, its placeholders filled; the cursor goes where `{{cursor}}` was.
    func insertTemplate(_ template: NoteTemplate, now: Date = Date()) {
        let values = NoteTemplates.Values(now: now, title: noteTitle?() ?? "")
        let (text, cursor) = NoteTemplates.insertion(of: template, values: values)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        coordinator?.insertMarkdown(text, cursor: cursor)
    }

    /// Cursor as a character offset in the note's Markdown; the end of the text when nothing is being edited.
    var cursorOffset: Int { coordinator?.cursorOffset() ?? 0 }

    func blur() { coordinator?.blur() }

    /// Find in Note: the text view's find bar (`NoteFind.swift`).
    func findInNote() { coordinator?.findInNote() }

    /// Closes the find bar (a sheet opens over the note).
    func endFind() { coordinator?.endFind() }

    /// The selection's Markdown, nil without one (Details counts its words).
    func selectedMarkdown() -> String? { coordinator?.selectedMarkdown() }

    /// The cursor into the text, the keyboard up.
    func focus() { coordinator?.focus() }

    /// Mac: Esc in the text (no "[[" suggestions open) runs this instead of the text view's own completion.
    @ObservationIgnored var onCancel: (() -> Void)?

    /// Link to Entry: "[[" at the cursor, which offers the entries to link.
    func beginEntryLink() { coordinator?.type("[[") }

    func perform(_ command: NoteEditorCommand) { coordinator?.perform(command) }

    /// Whether the editor has a step to undo or redo (the editor bar's Undo and Redo; ⌘Z and ⇧⌘Z are the system's).
    var canUndo = false
    var canRedo = false

    func undo() { coordinator?.undo() }
    func redo() { coordinator?.redo() }

    func bind(_ coordinator: NoteTextCoordinator) { self.coordinator = coordinator }

    // MARK: Rewrite with AI

    /// Whether there is a selection that can be rewritten (something selected, the note can be written to).
    var canRewrite: Bool { coordinator?.rewriteTarget() != nil }

    /// ✦ was tapped without a selection: the editor says to select first (an alert on the editor itself, which stays
    /// when the keyboard bar goes).
    var rewriteNeedsSelection = false

    /// ✦ of the keyboard bar: the rewrite sheet for the selection, or the word to select first.
    func rewriteOrAsk() {
        if canRewrite { beginRewrite() } else { rewriteNeedsSelection = true }
    }

    /// Opens the rewrite sheet for the selection; nothing happens without one.
    func beginRewrite() {
        guard let target = coordinator?.rewriteTarget() else { return }
        rewriteRequest = RewriteRequest(target: target)
    }

    /// The rewrite goes into the note (one step of Undo). False when the selection is not there anymore.
    @discardableResult
    func finishRewrite(_ request: RewriteRequest, text: String, insertBelow: Bool) -> Bool {
        coordinator?.applyRewrite(request.target, text: text, insertBelow: insertBelow) ?? false
    }

    // MARK: Make To-do

    /// Set by a note's page (not a summary's editor): makes the to-dos of "Make To-do" (`LineTodos`).
    @ObservationIgnored var lineTodoMaker: LineTodoMaker?

    /// "Make To-do" (or "Make Separate To-do") for the cursor's line or the selection; nil where it is not offered.
    var lineTodoTitle: String? { coordinator?.lineTodoTarget()?.menuTitle }

    /// The cursor's line or the selected lines become to-dos and links to them (one step of Undo, the toast).
    @discardableResult
    func makeLineTodos() -> [Note] { coordinator?.makeLineTodos() ?? [] }

    // MARK: Links to entries

    /// "[[" was typed: the text after it, and where the "[[" starts. The screen offers `linkResults` for it.
    private(set) var linkSearch: EntryLinkSearch?
    /// The entries offered for `linkSearch`, best first.
    private(set) var linkResults: [EntryLinks.Candidate] = []
    /// The offered entry that Return links (arrow keys on the Mac move it).
    var linkHighlight = 0
    /// Set by the note's screen: the entries to offer for what was typed after "[[" (never the note itself).
    /// Without it nothing is offered.
    @ObservationIgnored var linkCandidates: ((String) -> [EntryLinks.Candidate])?
    /// Set by the note's screen: opens an entry, for a tap or click on a link.
    @ObservationIgnored var openEntry: ((UUID) -> Void)?
    /// Where the search was closed with Escape: not offered again until "[[" is typed somewhere else.
    @ObservationIgnored var dismissedLinkSearch: Int?

    /// The editor found "[[" before the cursor (or none any more).
    func updateLinkSearch(_ search: EntryLinkSearch?) {
        guard search != linkSearch else { return }
        if search == nil || search?.range.location != linkSearch?.range.location { linkHighlight = 0 }
        linkSearch = search
        linkResults = search.flatMap { search in linkCandidates?(search.query) } ?? []
        linkHighlight = min(linkHighlight, max(0, linkResults.count - 1))
    }

    /// Links the entry in place of "[[" and what was typed after it.
    func chooseLink(_ candidate: EntryLinks.Candidate) {
        guard let search = linkSearch else { return }
        coordinator?.insertEntryLink(candidate, replacing: search.range)
        updateLinkSearch(nil)
    }

    /// Return while entries are offered. False when none are.
    func chooseHighlightedLink() -> Bool {
        guard linkSearch != nil, linkResults.indices.contains(linkHighlight) else { return false }
        chooseLink(linkResults[linkHighlight])
        return true
    }

    func moveLinkHighlight(by step: Int) {
        guard !linkResults.isEmpty else { return }
        linkHighlight = (linkHighlight + step + linkResults.count) % linkResults.count
    }

    /// Escape: the offer goes away and stays away for this "[[".
    func dismissLinkSearch() {
        dismissedLinkSearch = linkSearch?.range.location
        updateLinkSearch(nil)
    }

    // MARK: Links

    /// A link to add or edit: the screen shows `LinkEditorView` for it.
    var linkRequest: LinkEditRequest?
    /// The link at the cursor (Edit Link…, Open Link, Copy Link, Remove Link in the menus); nil: none.
    private(set) var cursorLink: CursorLink?

    func updateCursorLink(_ link: CursorLink?) {
        if cursorLink != link { cursorLink = link }
    }

    /// Add Link… or Edit Link…: the sheet for the link at the cursor, the selection or a new link at the cursor.
    /// Nothing where no link can go (code, a block, several lines).
    func beginLink() {
        linkRequest = coordinator?.linkRequest()
    }

    /// The sheet's Done: the link into the note (one step of Undo).
    func finishLink(_ request: LinkEditRequest, text: String, url: String) {
        linkRequest = nil
        coordinator?.applyLink(request, text: text, url: url)
    }

    func cancelLink() { linkRequest = nil }
    /// After the link sheet: typing goes on where the cursor is.
    func refocus() { coordinator?.refocus() }
    func removeLink() { coordinator?.removeLink() }
    func openLink() { coordinator?.openLinkAtCursor() }
    func copyLink() { coordinator?.copyLinkAtCursor() }

    // MARK: Insert menu

    /// One of the choices of the insert menu (the "+" in the format bar).
    func insert(_ item: NoteInsertItem) {
        switch item {
        case .heading: perform(.setKind(.heading(2)))
        case .checklist: perform(.setKind(.checklist(checked: false)))
        case .quote: perform(.setKind(.quote))
        case .divider: perform(.insertBlock(.divider))
        case .code: perform(.insertCodeBlock)
        case .callout: perform(.insertCallout("note"))
        case .table: insertTable()
        case .photo: imagePicker = .photos
        case .imageFile: imagePicker = .files
        }
    }

    /// A new table after the cursor's paragraph, opened in the table editor right away.
    func insertTable() {
        let table = MarkdownTable.empty()
        guard let location = coordinator?.insertBlock(.table(table)) else { return }
        tableRequest = TableEditRequest(table: table, location: location, source: table.markdown, isNew: true)
    }

    /// The table editor closed: `table` is the new table; nil with `delete` takes it away; nil otherwise changes
    /// nothing (a new table that was cancelled goes away again).
    func finishTable(_ request: TableEditRequest, table: MarkdownTable?, delete: Bool = false) {
        tableRequest = nil
        if request.isNew {
            // One step of Undo for the new table (none when it was cancelled).
            let keep = delete ? nil : table
            coordinator?.finishNewBlock(at: request.location, source: request.source, with: keep.map { .table($0) })
            return
        }
        if let table {
            guard table != request.table || request.isNew else { return }
            coordinator?.replaceBlock(at: request.location, source: request.source, with: .table(table))
        } else if delete || request.isNew {
            coordinator?.replaceBlock(at: request.location, source: request.source, with: nil)
        }
    }

    /// An image file put on the note and shown at the cursor. Returns false when it could not be added.
    @discardableResult
    func insertImage(fileAt url: URL) -> Bool {
        guard let attachImage, let attachment = attachImage(url) else { return false }
        let alt = (attachment.name as NSString).deletingPathExtension
        coordinator?.insertBlock(.image(NoteImageRef(fileName: attachment.fileName, alt: alt.isEmpty ? "Image" : alt)))
        return true
    }

    /// Image data (pasted, from the photo library) put on the note and shown at the cursor.
    @discardableResult
    func insertImage(data: Data, fileExtension ext: String, name: String = "Image") -> Bool {
        guard canInsertImages, let file = try? InlineImages.temporaryFile(data, name: name, extension: ext) else { return false }
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        return insertImage(fileAt: file)
    }
}

/// The choices of the insert menu.
enum NoteInsertItem: CaseIterable, Identifiable {
    case heading, checklist, table, photo, imageFile, divider, quote, callout, code

    /// The kinds of callouts the insert menu offers (`> [!note]` …), with their titles and symbols.
    static var calloutKinds: [(kind: String, title: String, symbol: String)] {
        NoteMarkdown.calloutKinds.map { kind in
            let style = NoteMarkdown.calloutStyle(kind)
            return (kind, style.title, style.symbol)
        }
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .heading: String(localized: "Heading")
        case .checklist: String(localized: "Checklist")
        case .table: String(localized: "Table")
        case .photo: String(localized: "Photo")
        case .imageFile: String(localized: "Image from Files")
        case .divider: String(localized: "Divider")
        case .quote: String(localized: "Quote")
        case .callout: String(localized: "Callout")
        case .code: String(localized: "Code Block")
        }
    }

    var systemImage: String {
        switch self {
        case .heading: "textformat.size"
        case .checklist: "checklist"
        case .table: "tablecells"
        case .photo: "photo"
        case .imageFile: "folder"
        case .divider: "minus"
        case .quote: "text.quote"
        case .callout: "info.square"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }

    var isImage: Bool { self == .photo || self == .imageFile }
}

enum ImagePickerSource: Identifiable {
    case photos, files
    var id: Self { self }
}

/// A table being edited: where its character is and the Markdown it had, to find it again.
struct TableEditRequest: Identifiable, Equatable {
    let id = UUID()
    var table: MarkdownTable
    var location: Int
    var source: String
    var isNew: Bool
}

/// "[[" and the text typed after it, up to the cursor: `range` covers both, in the editor's text.
struct EntryLinkSearch: Equatable {
    var query: String
    var range: NSRange
}
