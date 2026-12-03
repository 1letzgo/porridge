import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The note's Markdown as the editor reads and writes it; the SwiftUI views hand in a binding, AppKit a pair of
/// closures.
struct NoteTextBinding {
    let get: () -> String
    let set: (String) -> Void

    var wrappedValue: String {
        get { get() }
        nonmutating set { set(newValue) }
    }
}

/// What the format bar and the note screen ask the editor to do.
enum NoteEditorCommand {
    /// Makes the paragraphs of the selection that kind; the same kind again turns them back into plain text.
    case setKind(NoteBlock.Kind)
    /// Indents (`deeper`) or outdents list items.
    case shift(deeper: Bool)
    /// Bold (`**`) or italic (`*`) around the selection or the word at the cursor; again removes it. Struck through
    /// (`~~`), highlighted (`==`) or code (`` ` ``) around the selection, or off the span at the cursor; without
    /// either, what is typed next gets it or loses it.
    case toggleInline(String)
    /// Moves the line with the cursor one place up or down (reorders list items and subtasks).
    case moveLine(up: Bool)
    /// A new unticked checklist item at the end, with the cursor in it (a to-do's "Add Subtask").
    case appendChecklistItem
    /// A table, image or divider after the paragraph with the cursor (or in its place when it is empty).
    case insertBlock(RichBlock)
    /// A fenced code block ("```", an empty line, "```") with the cursor in it.
    case insertCodeBlock
    /// A callout of a kind ("note", "tip", "important", "warning", "caution") after the cursor's paragraph, the cursor
    /// on its first line of text.
    case insertCallout(String)
    /// A line of the list item at the cursor without a mark of its own (Shift-Return).
    case lineInItem
}

/// The note as one native text view (TextKit 2), the same editing logic on both platforms:
/// Return and Backspace know about lists and checklists, typing "- " or "# " at the start of a line
/// turns it into that kind, Tab indents a list item. The view hands its text back as Markdown.
@MainActor
final class NoteTextCoordinator: NSObject {
    var text: NoteTextBinding
    let controller: NoteEditorController
    weak var textView: NotePlatformTextView? {
        // Quotes get their bar and code blocks their tint from the layout fragments (`NoteLayoutDecorator`).
        didSet { textView?.textLayoutManager?.delegate = NoteLayoutDecorator.shared }
    }
    /// The Markdown this editor wrote last; a different `text` came from outside (dictation, sync).
    var lastWritten: String
    private var pendingCommit: Task<Void, Never>?
    /// The editor is changing the text itself (markers, renumbering): no rules, no commit.
    var isAdjusting = false
    /// How deep `withStructuralUndo` calls are nested: only the outermost records a step of Undo.
    var structuralUndoDepth = 0
    /// Where the cursor is after a mark character (`*`, `_`, `~`, `` ` ``, `=`, `)`, the `>` of a tag) just typed: the closing mark of a span
    /// is made formatting there (`formatTypedSpan`).
    var typedMarkEnd: Int?
    /// Typing attributes for the cursor at a place (after a span just formatted: plain, not the span's), kept while
    /// the cursor stays there (`resetTypingAttributes` would take the span's from the character before it).
    var typingOverride: (location: Int, attributes: [NSAttributedString.Key: Any])?
    /// iOS: the text was being edited when the last touch began (a tap on a link then puts the cursor, not opens it).
    var touchBeganWhileEditing = false
    /// The note's reference definitions as last shown (`shownReferenceDefinitions`): a definition typed, changed or
    /// taken away sets its references again (`refreshReferences`). Nil until read.
    var shownDefinitions: [String: String]?
    /// The last key touched a line with "]:" or typed "]" or ":": the definitions may have changed.
    var definitionsMayChange = false
    /// Where Return was just typed: the line it ends is colored again after the change, so a bare address at its end is
    /// a link at once (`recolorLineBeforeReturn`), as it is after a space.
    var returnTypedAt: Int?
    /// The manager this editor recorded steps with (typing, `registerUndoStep`, `swapContents`): they go when the
    /// editor does (`forgetOwnUndoSteps`).
    weak var undoStepsManager: UndoManager?

    init(text: NoteTextBinding, controller: NoteEditorController) {
        self.text = text
        self.controller = controller
        self.lastWritten = text.wrappedValue
    }

    // MARK: Loading and storing

    /// Shows `markdown`. A text from outside (another note, sync, dictation, ticks merged) empties Undo: its steps
    /// would not fit the new text. `keepUndo`: the editor's own change of the whole text (a moved line, a subtask
    /// added), recorded by `withStructuralUndo` around it.
    func load(_ markdown: String, keepUndo: Bool = false) {
        guard let textView, let storage = textView.noteStorage else { return }
        lastWritten = markdown
        let selected = textView.selectedRange
        isAdjusting = true
        storage.setAttributedString(NoteMarkdown.attributed(from: markdown))
        isAdjusting = false
        shownDefinitions = markdown.contains("]:") ? shownReferenceDefinitions() : [:]
        // The note's own text as the editor writes it back (links carry their entries' current titles): until it
        // differs from this, nothing was edited and nothing is written. A text that is not the note's (typing
        // merged with ticks from outside) has none: it is written with the next flush.
        unchangedMarkdown = markdown == text.wrappedValue ? NoteMarkdown.markdown(from: storage) : nil
        updateEmpty()
        textView.selectedRange = NSRange(location: min(selected.location, storage.length), length: 0)
        resetTypingAttributes()
        if !keepUndo { forgetUndo() }
    }

    /// Another text was loaded (`load`): the undo steps recorded before point at places of the old one; replaying
    /// them would put text in the wrong spot. The editor's own changes never empty Undo (`withStructuralUndo`).
    func forgetUndo() {
        if let undo = textView?.undoManager {
            undo.removeAllActions()
            UndoToast.shared.keepStep(in: undo)
        }
        updateUndoState()
    }

    /// Typing that has not reached the note yet (see `commit`).
    var hasPendingCommit: Bool { pendingCommit != nil }

    /// The app ends or leaves the screen: what was typed last must not wait for its turn.
    func observeAppEnd() {
        #if os(macOS)
        let names = [NSApplication.willTerminateNotification, NSApplication.willResignActiveNotification]
        #else
        let names = [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification]
        #endif
        for name in names {
            appObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // What was typed reaches the note and is stored now: the app may be ended in the background.
                    if self?.hasPendingCommit == true { self?.flush() }
                    self?.controller.storeNow()
                }
            })
        }
        observeImages()
        observeUndo()
    }

    func stopObserving() {
        appObservers.forEach(NotificationCenter.default.removeObserver)
        appObservers.removeAll()
        forgetOwnUndoSteps()
    }

    /// The editor goes away (another note opens, the page closes): its steps of Undo leave the window's shared manager,
    /// as `load` empties Undo for another text. The manager keeps neither the editor nor its text view: before, ⌘Z in
    /// the next note replayed a step of the gone editor and stopped the app (a cast of whatever then stood at its
    /// address, found on the Mac), and the text view's own typing steps fit no text any more. Only an editor that
    /// recorded steps empties it; the toast's step (a note deleted) is kept (`UndoToast.keepStep`).
    func forgetOwnUndoSteps() {
        guard let undo = undoStepsManager else { return }
        undoStepsManager = nil
        undo.removeAllActions()
        UndoToast.shared.keepStep(in: undo)
    }

    var appObservers: [NSObjectProtocol] = []

    /// Hands the text to the note shortly after the last change. Writing on every key press makes the
    /// notes list update while typing, which costs letters.
    func commit() {
        pendingCommit?.cancel()
        updateEmpty()
        pendingCommit = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// Whether the editor has any text: the placeholder shows only when it has none. The text view shows or hides
    /// it right away (not through a SwiftUI update, which may be under way while a note is loaded and then misses
    /// the change, leaving the placeholder over the text).
    func updateEmpty() {
        let isEmpty = (textView?.noteStorage?.length ?? 0) == 0
        if controller.isEmpty != isEmpty { controller.isEmpty = isEmpty }
        textView?.showsPlaceholder = isEmpty
    }

    func flush() {
        pendingCommit?.cancel()
        pendingCommit = nil
        guard let storage = textView?.noteStorage else { return }
        let markdown = NoteMarkdown.markdown(from: storage)
        // Only what was edited is written: showing a note (a renamed entry it links to, a view-only bowl, the
        // trash) never changes its text or its date.
        guard markdown != unchangedMarkdown else { return }
        unchangedMarkdown = nil
        lastWritten = markdown
        guard text.wrappedValue != markdown else { return }
        text.wrappedValue = markdown
        // Stored within `storeDelay` (SwiftData's own saving may wait far longer).
        controller.scheduleStore()
    }

    /// The text as loaded, in the editor's own form; nil once it was edited (see `load`).
    private var unchangedMarkdown: String?

    /// Cursor as a character offset in the Markdown: the Markdown of everything before it; the end of the
    /// text when nothing is being edited.
    func cursorOffset() -> Int {
        guard let textView, let storage = textView.noteStorage else { return text.wrappedValue.count }
        let location = controller.isEditing ? min(textView.selectedRange.location, storage.length) : storage.length
        if location == storage.length { return NoteMarkdown.markdown(from: storage).count }
        let before = NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: 0, length: location)), openEnded: true).count
        // At the start of a heading or quote the cut-off text ends before its hidden "# " or "> ": the cursor is after it.
        let paragraph = paragraphRange(at: location)
        guard location == paragraph.location else { return before }
        return before + hiddenLead(of: paragraph)
    }

    /// What the Markdown of a heading, quote or line of a list item has in front of its text that the editor does not
    /// show (`# `, `> `, the whitespace of a line of a list item; nothing for a Setext heading).
    func hiddenLead(of paragraph: NSRange) -> Int {
        let (kind, _) = kind(of: paragraph)
        let attributes = paragraph.length > 0 ? storage?.attributes(at: paragraph.location, effectiveRange: nil) ?? [:] : textView?.typingAttributes ?? [:]
        if kind == .paragraph, let continuation = NoteMarkdown.continuation(of: attributes) { return continuation.space.count }
        guard kind == .quote || kind.headingLevel > 0, attributes[.noteSetext] == nil else { return 0 }
        return NoteBlock(kind: kind, indent: 0, text: "", marker: listMark(of: paragraph).marker).mark(number: 1).count
    }

    /// A line of a list item without a mark of its own (`.noteContinuation`): its item's level and whitespace.
    func continuation(of paragraph: NSRange) -> NoteMarkdown.Continuation? {
        guard let storage else { return nil }
        let attributes = paragraph.length > 0 && paragraph.location < storage.length
            ? storage.attributes(at: paragraph.location, effectiveRange: nil) : textView?.typingAttributes ?? [:]
        guard NoteMarkdown.kind(of: attributes).0 == .paragraph else { return nil }
        return NoteMarkdown.continuation(of: attributes)
    }

    func blur() {
        flush()
        textView?.endEditing()
    }

    /// The cursor goes to the end of the text and the keyboard comes (Edit Summary: the user asked for it).
    func focus() {
        guard let textView, textView.isEditable else { return }
        let end = NSRange(location: textView.noteStorage?.length ?? 0, length: 0)
        #if os(macOS)
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(end)
        textView.scrollRangeToVisible(end)
        #else
        textView.becomeFirstResponder()
        textView.selectedRange = end
        #endif
    }

    /// Text put in at the cursor as if it was typed (the format bar's Link to Entry types "[[", which opens the
    /// entry suggestions like typing it does).
    func type(_ text: String) {
        guard let textView, textView.isEditable else { return }
        #if os(macOS)
        textView.insertText(text, replacementRange: textView.selectedRange())
        #else
        textView.insertText(text)
        #endif
    }

    // MARK: Paragraphs

    var storage: NSTextStorage? { textView?.noteStorage }
    var string: NSString { (storage?.string ?? "") as NSString }

    /// The paragraph (with its newline) around `location`.
    func paragraphRange(at location: Int) -> NSRange {
        string.paragraphRange(for: NSRange(location: max(0, min(location, string.length)), length: 0))
    }

    /// The paragraph without its newline.
    func contentRange(of paragraph: NSRange) -> NSRange {
        var range = paragraph
        if range.length > 0, string.character(at: range.location + range.length - 1) == 0x0A { range.length -= 1 }
        return range
    }

    func kind(of paragraph: NSRange) -> (NoteBlock.Kind, Int) {
        guard let storage else { return (.paragraph, 0) }
        if paragraph.length == 0 {
            // An empty last paragraph has no characters: its kind is what would be typed.
            return NoteMarkdown.kind(of: textView?.typingAttributes ?? [:])
        }
        return NoteMarkdown.paragraphKind(in: storage, at: paragraph.location)
    }

    private func markerLength(of paragraph: NSRange) -> Int {
        guard let storage else { return 0 }
        return NoteMarkdown.markerLength(in: storage, paragraph: paragraph)
    }

    /// Where the text of a paragraph starts (after the marker or the checkbox).
    func textStart(of paragraph: NSRange) -> Int {
        paragraph.location + markerLength(of: paragraph)
    }

    /// The paragraphs touched by the selection.
    private func selectedParagraphs() -> [NSRange] {
        guard let textView else { return [] }
        let selection = textView.selectedRange
        var ranges: [NSRange] = []
        var location = selection.location
        repeat {
            let paragraph = paragraphRange(at: location)
            ranges.append(paragraph)
            location = paragraph.location + max(paragraph.length, 1)
        } while location < selection.location + selection.length
        return ranges
    }

    /// The mark a paragraph was written with and its list's start (`NoteMarkdown.listMark`); an empty last paragraph
    /// has what would be typed.
    func listMark(of paragraph: NSRange) -> NoteMarkdown.ListMark {
        guard let storage else { return (nil, nil, []) }
        if paragraph.length == 0 { return NoteMarkdown.listMark(of: textView?.typingAttributes ?? [:]) }
        return NoteMarkdown.listMark(in: storage, at: paragraph.location)
    }

    /// Gives a paragraph a kind and indent: marker, paragraph style, fonts. Returns the paragraph's new range.
    /// `mark`: how its mark is written (a shortcut typed as `* `); nil keeps the one it had where the kind stays a
    /// bullet, numbered item or quote (the list's start only at the same level).
    @discardableResult
    func restyle(_ paragraph: NSRange, kind: NoteBlock.Kind, indent: Int, mark: NoteMarkdown.ListMark? = nil) -> NSRange {
        var result = paragraph
        withStructuralUndo(String(localized: "Format")) { result = restyleNow(paragraph, kind: kind, indent: indent, mark: mark) }
        return result
    }

    private func restyleNow(_ paragraph: NSRange, kind: NoteBlock.Kind, indent: Int, mark given: NoteMarkdown.ListMark?) -> NSRange {
        guard let storage, let textView else { return paragraph }
        // A table, image or divider has no kind of its own.
        if hasBlock(paragraph) { return paragraph }
        var range = paragraph
        let selection = textView.selectedRange
        let (oldKind, oldIndent) = self.kind(of: paragraph)
        let old = listMark(of: paragraph)
        var sameFamily = (oldKind == .bullet && kind == .bullet) || (oldKind == .numbered && kind == .numbered) || (oldKind == .quote && kind == .quote)
        // A checklist item ticked or moved keeps its number in a numbered list.
        if case .checklist = oldKind, case .checklist = kind { sameFamily = true }
        // A list item keeps its list's whitespace as written (`indentWidths`) as long as it stays a list item.
        let widths = oldKind.isList && kind.isList ? old.widths : []
        let mark: NoteMarkdown.ListMark = given ?? (sameFamily ? (old.marker, oldIndent == indent ? old.start : nil, widths) : (nil, nil, widths))
        isAdjusting = true
        storage.beginEditing()
        // The marker of the old kind goes, the one of the new kind comes.
        let oldMarker = markerLength(of: range)
        let marker = NoteMarkdown.marker(kind: kind, number: 1, marker: mark.marker)
        storage.replaceCharacters(in: NSRange(location: range.location, length: oldMarker), with: marker)
        range.length += marker.length - oldMarker
        for key in NoteMarkdown.blockKeys { storage.removeAttribute(key, range: range) }
        storage.addAttributes(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths), range: range)
        // Fonts follow the kind; bold, italic and the other marks of the runs stay (`decorate`: inline code keeps
        // its font and tint, highlights theirs). Older text may still carry a background on code runs: it goes, the
        // tint of a code block is drawn per paragraph.
        let text = NSRange(location: range.location + marker.length, length: range.length - marker.length)
        NoteMarkdown.decorate(storage, range: text, kind: kind)
        let content = contentRange(of: range)
        NoteMarkdown.colorTags(in: storage, range: NSRange(location: text.location, length: max(0, content.location + content.length - text.location)), kind: kind)
        storage.endEditing()
        isAdjusting = false
        // The cursor keeps its place in the text; never inside the marker.
        if selection.location >= paragraph.location {
            let shifted = selection.location + (selection.location >= paragraph.location + oldMarker ? marker.length - oldMarker : 0)
            textView.selectedRange = NSRange(location: max(range.location + marker.length, min(shifted, storage.length)), length: selection.length)
        }
        if kind == .numbered || NoteBlock.isNumberedChecklist(kind, marker: mark.marker) { renumber() }
        if range.length == 0 {
            // No characters to carry the kind: what is typed next gets it.
            var typing = NoteMarkdown.inlineAttributes(kind: kind, bold: false, italic: false)
            typing.merge(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths)) { $1 }
            textView.typingAttributes = typing
        }
        resetTypingAttributes()
        textView.didRestyle()
        return range
    }

    /// Numbered items count on from the item before (the first from its list's start); the markers in the text are made
    /// to match.
    private func renumber() {
        // Most calls find every number right (a key typed in a note with a numbered list): nothing is recorded then.
        guard renumberNow(apply: false) else { return }
        withStructuralUndo(String(localized: "Typing")) { renumberNow(apply: true) }
    }

    /// Whether a number is wrong; `apply` puts the right ones in.
    @discardableResult
    private func renumberNow(apply: Bool) -> Bool {
        guard let storage, let textView else { return false }
        var changed = false
        var counters: [Int: Int] = [:]
        var location = 0
        var selection = textView.selectedRange
        isAdjusting = true
        while location < storage.length {
            let paragraph = paragraphRange(at: location)
            let (kind, indent) = kind(of: paragraph)
            // A line of a list item does not end its list's numbering.
            if kind == .paragraph, continuation(of: paragraph) != nil {
                location = paragraph.location + max(paragraph.length, 1)
                continue
            }
            let listMark: NoteMarkdown.ListMark = kind.isList ? listMark(of: paragraph) : (nil, nil, [])
            let numberedChecklist = NoteBlock.isNumberedChecklist(kind, marker: listMark.marker)
            let mark: NoteMarkdown.ListMark = kind == .numbered || numberedChecklist ? listMark : (nil, nil, [])
            let number = NoteMarkdown.next(counters: &counters, kind: numberedChecklist ? .numbered : kind, indent: indent, start: mark.start)
            var length = paragraph.length
            if kind == .numbered || numberedChecklist {
                // A numbered checklist item: its number in front of the box.
                let old = markerLength(of: paragraph) - (numberedChecklist ? 1 : 0)
                let marker = NoteMarkdown.marker(kind: .numbered, number: number)
                if (storage.string as NSString).substring(with: NSRange(location: paragraph.location, length: old)) != marker.string {
                    changed = true
                    guard apply else { break }
                    storage.replaceCharacters(in: NSRange(location: paragraph.location, length: old), with: marker)
                    storage.addAttributes(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths),
                                          range: NSRange(location: paragraph.location, length: marker.length))
                    if case .checklist(let checked) = kind {
                        storage.addAttribute(.noteChecked, value: checked, range: NSRange(location: paragraph.location, length: marker.length))
                    }
                    let delta = marker.length - old
                    length += delta
                    if selection.location >= paragraph.location + old { selection.location += delta }
                }
            }
            location = paragraph.location + max(length, 1)
        }
        isAdjusting = false
        if selection != textView.selectedRange { textView.selectedRange = selection }
        return changed
    }

    /// Typing attributes from the paragraph at the cursor, never the checkbox's own (attachment, kern).
    /// An empty paragraph has no characters to read: it keeps the attributes it was given.
    func resetTypingAttributes() {
        guard let textView, let storage else { return }
        if let override = typingOverride {
            if textView.selectedRange == NSRange(location: override.location, length: 0) {
                textView.typingAttributes = override.attributes
                return
            }
            typingOverride = nil
        }
        let paragraph = paragraphRange(at: textView.selectedRange.location)
        let content = contentRange(of: paragraph)
        let start = textStart(of: paragraph)
        var typing: [NSAttributedString.Key: Any]
        if content.length > markerLength(of: paragraph) {
            // The character before the cursor carries the run (bold stays bold); at the start of the text, the first one.
            let at = min(max(start, textView.selectedRange.location), content.location + content.length)
            let index = max(start, min(at - 1, storage.length - 1))
            typing = storage.attributes(at: min(index, storage.length - 1), effectiveRange: nil)
            typing[.foregroundColor] = NoteMarkdown.textColor(kind: kind(of: paragraph).0)
        } else if paragraph.length > 0 {
            // Only a marker (or a newline): the kind of the paragraph, the font of the body; a line of a list item and
            // a callout's line keep theirs.
            let (kind, indent) = kind(of: paragraph)
            typing = NoteMarkdown.inlineAttributes(kind: kind, bold: false, italic: false)
            let mark = listMark(of: paragraph)
            typing.merge(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths)) { $1 }
            let own = storage.attributes(at: paragraph.location, effectiveRange: nil)
            for key in [NSAttributedString.Key.noteContinuation, .noteCalloutKind, .noteCallout] where own[key] != nil {
                typing[key] = own[key]
                if key == .noteContinuation { typing[.paragraphStyle] = own[.paragraphStyle] }
            }
        } else {
            typing = textView.typingAttributes
            if typing[.paragraphStyle] == nil {
                typing = NoteMarkdown.inlineAttributes(kind: .paragraph, bold: false, italic: false)
                typing[.paragraphStyle] = NoteMarkdown.paragraphStyle(kind: .paragraph, indent: 0)
            } else if typing[.font] == nil {
                // An empty last line after a loaded text has only the newline's paragraph attributes: the kind's font.
                typing.merge(NoteMarkdown.inlineAttributes(kind: kind(of: paragraph).0, bold: false, italic: false)) { own, _ in own }
            }
        }
        typing[.attachment] = nil
        typing[.noteChecked] = nil
        typing[.noteRawBlock] = nil
        typing[.noteEntryLink] = nil
        typing[.kern] = nil
        // What is typed is never read as escaped (its backslash is not there), nor a footnote's raised reference.
        typing[.noteEscape] = nil
        typing[.noteEntity] = nil
        typing[.noteImageSymbol] = nil
        typing[.noteFootnote] = nil
        typing[.noteHTML] = nil
        keepLinkTyping(&typing, paragraph: paragraph)
        // No background but that of a highlight or inline code being typed on.
        NoteMarkdown.decorate(&typing, kind: kind(of: paragraph).0)
        textView.typingAttributes = typing
    }

    /// Typed inside the text of a `[text](url)` link, the text is the link's; at its start or end (or after a bare
    /// address) it is not.
    func keepLinkTyping(_ typing: inout [NSAttributedString.Key: Any], paragraph: NSRange) {
        guard typing[.noteLink] != nil || typing[.noteLinkURL] != nil, let storage, let textView else { return }
        let cursor = textView.selectedRange.location
        let content = contentRange(of: paragraph)
        let link = typing[.noteLink] as? String
        let inside = link != nil && cursor > textStart(of: paragraph) && cursor < NSMaxRange(content) && cursor < storage.length
            && storage.attribute(.noteLink, at: cursor, effectiveRange: nil) as? String == link
        if inside {
            typing[.foregroundColor] = NoteMarkdown.linkColor
        } else {
            typing[.noteLink] = nil
            typing[.noteLinkURL] = nil
            typing[.underlineStyle] = nil
        }
    }

    // MARK: Editing rules

    /// Return, Backspace and Tab with their meaning in lists. `true` lets the text view do the usual thing.
    func shouldChange(in range: NSRange, replacement: String) -> Bool {
        returnTypedAt = nil
        // Undo and Redo put back text as it was: no rules on top.
        guard let textView, !isAdjusting, !isReplayingUndo else { return true }
        if replacement == "\n" { returnTypedAt = range.location }
        let allowed = applyShouldChange(in: range, replacement: replacement, textView: textView)
        // A Return the rules made themselves (a list's next item, a block): the line it ended is colored again here;
        // one the text view inserts is colored in `didChange`.
        if !allowed { recolorLineBeforeReturn() }
        return allowed
    }

    private func applyShouldChange(in range: NSRange, replacement: String, textView: NotePlatformTextView) -> Bool {
        // A mark that may close a span (`]` a reference link, `;` an entity, any punctuation after a backslash an escape).
        let afterBackslash = range.location > 0 && range.location <= string.length && string.character(at: range.location - 1) == 0x5C
        typedMarkEnd = range.length == 0 && replacement.utf16.count == 1
            && ("*_~`=)>;]".contains(replacement) || (afterBackslash && "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".contains(replacement)))
            ? range.location + 1 : nil
        // A reference definition may be typed, changed or taken away (`refreshReferences` after the change).
        if replacement.contains("]") || replacement.contains(":")
            || string.substring(with: string.paragraphRange(for: NSRange(location: min(range.location, string.length),
                                                                       length: min(range.length, string.length - min(range.location, string.length))))).contains("]:") {
            definitionsMayChange = true
        }
        // Only a key that a rule may take over is recorded as a step of the editor's own (most keys are typing,
        // which the text view records itself).
        let paragraph = paragraphRange(at: range.location)
        let kind = kind(of: paragraph).0
        let isContinuation = kind == .paragraph && continuation(of: paragraph) != nil
        let typed = replacement == "\n" && range.length == 0 && kind == .paragraph && !isContinuation && controller.linkSearch == nil
            ? typedBlock(at: range.location, paragraph: paragraph) : nil
        let mayChange = (replacement == "\n" && range.length == 0 && (kind != .paragraph || isContinuation))
            || (replacement.isEmpty && range.length == 1 && kind != .paragraph && kind != .code)
            || (range.length == 0 && !replacement.isEmpty && range.location < textStart(of: paragraph))
        if let typed {
            // Return after "```", "---" or a table's row of dashes: the block it begins, one step of Undo that brings
            // back the line as typed.
            withStructuralUndo(typed.actionName) { makeBlock(typed, paragraph: paragraph) }
            return false
        }
        guard mayChange else { return applyRules(in: range, replacement: replacement, textView: textView) }
        var handled = true
        withStructuralUndo(String(localized: "Typing")) { handled = applyRules(in: range, replacement: replacement, textView: textView) }
        return handled
    }

    /// The rules of `shouldChange`; an edit they make is one step of Undo (with the renumbering it causes).
    private func applyRules(in range: NSRange, replacement: String, textView: NotePlatformTextView) -> Bool {
        guard let storage else { return true }
        let paragraph = paragraphRange(at: range.location)
        let (kind, indent) = kind(of: paragraph)
        let content = contentRange(of: paragraph)
        let start = textStart(of: paragraph)
        let textLength = max(0, content.location + content.length - start)

        // Return while entries are offered after "[[": the highlighted one is linked.
        if replacement == "\n", range.length == 0, controller.chooseHighlightedLink() { return false }

        if replacement == "\n", range.length == 0, kind == .paragraph, continuation(of: paragraph) != nil {
            // Return in a line of a list item: the item's next item; on an empty such line it is plain text again.
            if textLength == 0 {
                restyle(paragraph, kind: .paragraph, indent: 0)
                commit()
                return false
            }
            guard let owner = listItem(above: paragraph) else { return true }
            var next = owner.kind
            if case .checklist = next { next = .checklist(checked: false) }
            let newline = NSMutableAttributedString(string: "\n", attributes: textView.typingAttributes)
            newline.append(NoteMarkdown.marker(kind: next, number: 1, marker: owner.mark.marker))
            isAdjusting = true
            storage.replaceCharacters(in: range, with: newline)
            // The text after the cursor goes along into the new item.
            let item = paragraphRange(at: range.location + 1)
            for key in NoteMarkdown.blockKeys { storage.removeAttribute(key, range: item) }
            storage.addAttributes(NoteMarkdown.paragraphAttributes(kind: next, indent: owner.indent, marker: owner.mark.marker, start: owner.mark.start,
                                                                   widths: owner.mark.widths), range: item)
            isAdjusting = false
            textView.selectedRange = NSRange(location: range.location + newline.length, length: 0)
            renumberIfNeeded()
            resetTypingAttributes()
            textView.didRestyle()
            commit()
            return false
        }

        if replacement == "\n", range.length == 0 {
            switch kind {
            case .bullet, .numbered, .checklist:
                if textLength == 0 {
                    // Return on an empty item ends the list, one level at a time.
                    if indent > 0 {
                        restyle(paragraph, kind: kind, indent: indent - 1)
                    } else {
                        restyle(paragraph, kind: .paragraph, indent: 0)
                    }
                    commit()
                    return false
                }
                // The next line is an item of the same kind (a checklist item starts unticked), its mark written as
                // the one before (`* ` stays `* `, `1)` goes on with `2)`).
                var next = kind
                if case .checklist = kind { next = .checklist(checked: false) }
                let mark = listMark(of: paragraph)
                let newline = NSMutableAttributedString(string: "\n", attributes: textView.typingAttributes)
                newline.append(NoteMarkdown.marker(kind: next, number: 1, marker: mark.marker))
                newline.addAttributes(NoteMarkdown.paragraphAttributes(kind: next, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths),
                                      range: NSRange(location: 0, length: newline.length))
                isAdjusting = true
                storage.replaceCharacters(in: range, with: newline)
                isAdjusting = false
                textView.selectedRange = NSRange(location: range.location + newline.length, length: 0)
                if kind == .numbered || NoteBlock.isNumberedChecklist(kind, marker: mark.marker) { renumber() }
                resetTypingAttributes()
                textView.didRestyle()
                commit()
                return false
            case .quote:
                // Return in a quote goes on with the quote (consecutive "> " lines are one quote); Return on an
                // empty quote line ends it (a callout's first line, its title empty, goes on).
                let own = paragraph.location < storage.length ? storage.attributes(at: paragraph.location, effectiveRange: nil) : textView.typingAttributes
                if textLength == 0, own[.noteCallout] == nil {
                    restyle(paragraph, kind: .paragraph, indent: 0)
                    commit()
                    return false
                }
                var quote = NoteMarkdown.inlineAttributes(kind: .quote, bold: false, italic: false)
                quote.merge(NoteMarkdown.paragraphAttributes(kind: .quote, indent: 0)) { $1 }
                // A callout goes on: its bar keeps the callout's color.
                if let callout = own[.noteCalloutKind] { quote[.noteCalloutKind] = callout }
                isAdjusting = true
                storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: quote))
                if let header = own[.noteCallout] {
                    // The newline ends the callout's first line: it is that line's, as when the note is opened.
                    storage.addAttribute(.noteCallout, value: header, range: NSRange(location: range.location, length: 1))
                    // The new line is no callout's first line: no mark, its text not bold by the title's look.
                    let line = paragraphRange(at: range.location + 1)
                    storage.removeAttribute(.noteCallout, range: line)
                    storage.addAttributes(NoteMarkdown.paragraphAttributes(kind: .quote, indent: 0), range: line)
                    unboldTitle(in: line)
                }
                isAdjusting = false
                textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                // An empty last line has no characters to carry the kind: what is typed next gets it.
                textView.typingAttributes = quote
                resetTypingAttributes()
                textView.didRestyle()
                commit()
                return false
            case .heading:
                // The line after a heading is plain text.
                isAdjusting = true
                storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: textView.typingAttributes))
                isAdjusting = false
                restyle(paragraphRange(at: range.location + 1), kind: .paragraph, indent: 0)
                textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                resetTypingAttributes()
                commit()
                return false
            case .code:
                if paragraph.location < storage.length,
                   let rawKind = storage.attribute(.noteCodeKind, at: paragraph.location, effectiveRange: nil) as? String {
                    // An indented code block or an HTML block: Return on an empty line of it ends it (plain text); in an
                    // indented one the next line starts with the line's whitespace, so it stays code.
                    if string.substring(with: content).allSatisfy({ $0 == " " || $0 == "\t" }) {
                        isAdjusting = true
                        storage.replaceCharacters(in: content, with: "")
                        isAdjusting = false
                        restyle(paragraphRange(at: content.location), kind: .paragraph, indent: 0)
                        textView.selectedRange = NSRange(location: content.location, length: 0)
                        resetTypingAttributes()
                        commit()
                        return false
                    }
                    if rawKind == "math" {
                        // Return on a `$$` block's closing `$$` leaves the block; inside it, lines stay its lines.
                        guard NoteRichText.isMathFence(string.substring(with: content)), paragraph.location > 0,
                              storage.attribute(.noteCodeKind, at: paragraph.location - 1, effectiveRange: nil) as? String == "math" else { return true }
                        isAdjusting = true
                        storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: textView.typingAttributes))
                        isAdjusting = false
                        restyle(paragraphRange(at: range.location + 1), kind: .paragraph, indent: 0)
                        textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                        resetTypingAttributes()
                        commit()
                        return false
                    }
                    guard rawKind == "indented" else { return true }
                    let space = NoteBlock.leadingSpace(string.substring(with: content))
                    isAdjusting = true
                    storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n" + space, attributes: textView.typingAttributes))
                    isAdjusting = false
                    textView.selectedRange = NSRange(location: range.location + 1 + (space as NSString).length, length: 0)
                    resetTypingAttributes()
                    textView.didRestyle()
                    commit()
                    return false
                }
                // Return on the closing fence leaves the code block; inside it, lines stay code.
                guard isClosingFence(paragraph) else { return true }
                isAdjusting = true
                storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: textView.typingAttributes))
                isAdjusting = false
                restyle(paragraphRange(at: range.location + 1), kind: .paragraph, indent: 0)
                textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                resetTypingAttributes()
                commit()
                return false
            case .paragraph:
                return true
            }
        }

        if replacement.isEmpty, range.length == 1 {
            // Backspace into the marker: the mark goes first; only then does the line join the one above.
            if kind.isList, range.location == start - 1 {
                if indent > 0 {
                    restyle(paragraph, kind: kind, indent: indent - 1)
                } else {
                    restyle(paragraph, kind: .paragraph, indent: 0)
                }
                commit()
                return false
            }
            if kind == .quote, range.location == start - 1, start > paragraph.location {
                // Backspace on a callout's icon: the line is a quote again (its title stays, its mark goes).
                let line = restyle(paragraph, kind: .quote, indent: 0, mark: (listMark(of: paragraph).marker, nil, []))
                isAdjusting = true
                unboldTitle(in: line)
                isAdjusting = false
                resetTypingAttributes()
                commit()
                return false
            }
            if (kind == .quote || kind.headingLevel > 0), range.location == paragraph.location - 1 {
                restyle(paragraph, kind: .paragraph, indent: 0)
                textView.selectedRange = NSRange(location: paragraph.location, length: 0)
                commit()
                return false
            }
        }

        if replacement == "\t" {
            // In code a tab is text.
            if kind == .code { return true }
            if kind.isList { shift(deeper: true) }
            return false
        }

        // A space right after a callout's icon, its title still empty, belongs to its mark (`[!note] Title`), as opening the
        // note reads it: the title is shown without it.
        if replacement == " ", range.length == 0, kind == .quote, range.location == start, textLength == 0, paragraph.length > 0,
           let raw = storage.attribute(.noteCallout, at: paragraph.location, effectiveRange: nil) as? String, !raw.hasSuffix(" "), !raw.hasSuffix("\t") {
            withStructuralUndo(String(localized: "Typing")) {
                isAdjusting = true
                storage.addAttribute(.noteCallout, value: raw + " ", range: paragraph)
                isAdjusting = false
            }
            resetTypingAttributes()
            commit()
            return false
        }

        // Nothing is typed into a marker.
        if range.location < start, range.length == 0, !replacement.isEmpty {
            isAdjusting = true
            storage.replaceCharacters(in: NSRange(location: start, length: 0), with: NSAttributedString(string: replacement, attributes: textView.typingAttributes))
            isAdjusting = false
            textView.selectedRange = NSRange(location: start + (replacement as NSString).length, length: 0)
            didChange()
            return false
        }

        return true
    }

    /// After a change: typing "- ", "1. ", "[] ", "# " or "> " at the start of a line makes it that kind.
    func didChange() {
        guard let textView, !isAdjusting else { return }
        if isReplayingUndo {
            // Undo and Redo bring back a text as it was: no shortcut, no numbers; it is written to the note.
            returnTypedAt = nil
            refreshCalloutIcon(paragraphRange(at: textView.selectedRange.location))
            commit()
            return
        }
        recolorLineBeforeReturn()
        if let undo = textView.undoManager { undoStepsManager = undo }
        var paragraph = paragraphRange(at: textView.selectedRange.location)
        var (kind, _) = kind(of: paragraph)
        if kind.isList, markerLength(of: paragraph) == 0 {
            // The marker was deleted (a selection across it): the line is plain again.
            paragraph = restyle(paragraph, kind: .paragraph, indent: 0)
            kind = .paragraph
        }
        if kind == .paragraph, paragraph.length > 0 {
            let content = contentRange(of: paragraph)
            let line = string.substring(with: content)
            let typed = textView.selectedRange.location - content.location
            if typed == (line as NSString).length, let converted = Self.shortcut(for: line),
               storage?.attribute(.noteEscape, at: content.location, effectiveRange: nil) == nil {
                // One step of Undo: it brings back "- " as typed (the next one takes the typing back).
                withStructuralUndo(String(localized: "Format")) {
                    isAdjusting = true
                    storage?.deleteCharacters(in: content)
                    isAdjusting = false
                    textView.selectedRange = NSRange(location: content.location, length: 0)
                    restyle(paragraphRange(at: content.location), kind: converted, indent: 0, mark: Self.shortcutMark(for: line))
                }
                commit()
                return
            }
        }
        if (kind == .bullet || kind == .numbered), typedChecklistBox(paragraph, kind: kind) {
            commit()
            return
        }
        if formatTypedCallout() || formatTypedIndentedCode() || formatTypedMathBlock() {
            typedMarkEnd = nil
        } else {
            formatTypedSpan()
        }
        refreshCalloutIcon(paragraphRange(at: textView.selectedRange.location))
        if definitionsMayChange {
            definitionsMayChange = false
            refreshReferences()
        }
        renumberIfNeeded()
        recolor(paragraphRange(at: textView.selectedRange.location))
        updateLinkSearch()
        updateCursorLink()
        commit()
    }

    /// `[ ] ` or `[x] ` typed at the start of a list item's text (`- ` and `1. ` became an item as they were typed): the
    /// item is a checklist item, ticked for `[x] `, a numbered one keeping its number (`1. [ ] `). One step of Undo
    /// ("Format") that brings back the item with `[ ] ` as typed. The Markdown is as typed (`- [ ] `, `1. [ ] `; `* [ ] ` is
    /// written `- [ ] ` as every checklist).
    private func typedChecklistBox(_ paragraph: NSRange, kind: NoteBlock.Kind) -> Bool {
        guard let storage, let textView, textView.selectedRange.length == 0, !isComposing else { return false }
        let start = textStart(of: paragraph)
        let cursor = textView.selectedRange.location
        guard cursor == start + 4, cursor <= NSMaxRange(contentRange(of: paragraph)) else { return false }
        let box = string.substring(with: NSRange(location: start, length: 4))
        guard ["[ ] ", "[x] ", "[X] "].contains(box),
              storage.attribute(.noteEscape, at: start, effectiveRange: nil) == nil,
              storage.attribute(.noteLink, at: start, effectiveRange: nil) == nil else { return false }
        let (_, indent) = self.kind(of: paragraph)
        let mark = listMark(of: paragraph)
        // A numbered item keeps its number and delimiter (`1. `, `3) `); a bullet's checklist is written `- [ ] `.
        let marker: String? = kind == .numbered ? (mark.marker ?? ". ") : nil
        separateTypedKey()
        withStructuralUndo(String(localized: "Format")) {
            isAdjusting = true
            storage.deleteCharacters(in: NSRange(location: start, length: 4))
            isAdjusting = false
            textView.selectedRange = NSRange(location: start, length: 0)
            restyle(paragraphRange(at: start), kind: .checklist(checked: box != "[ ] "), indent: indent,
                    mark: (marker, kind == .numbered ? mark.start : nil, mark.widths))
        }
        return true
    }

    private func renumberIfNeeded() {
        guard let storage else { return }
        var found = false
        storage.enumerateAttribute(.noteBlock, in: NSRange(location: 0, length: storage.length), options: []) { value, _, stop in
            if value as? String == "numbered" { found = true; stop.pointee = true }
        }
        if found { renumber() }
    }

    /// The line a Return just ended (`returnTypedAt`) colored again as opening the note shows it: a bare address at its
    /// end (`see https://example.com`) is no longer under the cursor, so it is a link now. Looks only, no step of Undo;
    /// the Markdown stays as typed. Not in code.
    private func recolorLineBeforeReturn() {
        guard let at = returnTypedAt else { return }
        returnTypedAt = nil
        guard storage != nil, at <= string.length else { return }
        let paragraph = paragraphRange(at: at)
        guard paragraph.length > 0, kind(of: paragraph).0 != .code else { return }
        let line = string.substring(with: paragraph)
        guard line.contains(":") || line.range(of: "www.", options: .caseInsensitive) != nil else { return }
        recolor(paragraph, pending: false)
    }

    private func recolor(_ paragraph: NSRange) { recolor(paragraph, pending: true) }

    /// - Parameter pending: a bare address ending at the cursor is not a link yet (it is being typed).
    private func recolor(_ paragraph: NSRange, pending: Bool) {
        guard let storage else { return }
        let content = contentRange(of: paragraph)
        let start = textStart(of: paragraph)
        let range = NSRange(location: start, length: max(0, content.location + content.length - start))
        guard range.length > 0 else { return }
        isAdjusting = true
        // A bare address being typed (the cursor at its end) is a link once a space or Return follows.
        NoteMarkdown.colorTags(in: storage, range: range, kind: kind(of: paragraph).0, pendingURLEnd: pending ? textView?.selectedRange.location : nil)
        // In a code block the syntax colors of that block only (`CodeHighlight`).
        if kind(of: paragraph).0 == .code { NoteMarkdown.highlightCode(in: storage, at: paragraph.location) }
        isAdjusting = false
        if let textView, textView.typingAttributes[.foregroundColor] as? PlatformColor == NoteMarkdown.tagColor,
           textView.typingAttributes[.noteLink] == nil {
            textView.typingAttributes[.foregroundColor] = NoteMarkdown.textColor(kind: kind(of: paragraph).0)
        }
    }

    static func shortcut(for value: String) -> NoteBlock.Kind? {
        switch value {
        case "- ", "* ", "+ ", "• ": return .bullet
        case "[] ", "- [ ] ": return .checklist(checked: false)
        case "# ", "## ", "### ", "#### ", "##### ", "###### ": return .heading(value.count - 1)
        case "> ": return .quote
        default:
            if value.count >= 3, value.count <= 5, value.hasSuffix(". ") || value.hasSuffix(") "), value.dropLast(2).allSatisfy(\.isASCII),
               value.dropLast(2).allSatisfy(\.isNumber) { return .numbered }
            return nil
        }
    }

    /// How a shortcut's mark is written: `* ` and `+ ` stay, `1) ` keeps its `)`, `3. ` starts its list at 3.
    static func shortcutMark(for value: String) -> NoteMarkdown.ListMark {
        let block = NoteBlock.parse(line: value)
        return (block.marker, block.kind == .numbered ? block.start : nil, [])
    }

    /// Whether any of `range` is code: a code block's line, inline code or math (no spelling, no corrections there).
    func isCode(_ range: NSRange) -> Bool {
        guard let storage, storage.length > 0 else { return false }
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        var found = false
        storage.enumerateAttributes(in: clipped.length > 0 ? clipped : NSRange(location: min(range.location, storage.length - 1), length: 1), options: []) { attributes, _, stop in
            if attributes[.noteBlock] as? String == "code" || attributes[.noteCode] != nil || attributes[.noteMath] != nil { found = true; stop.pointee = true }
        }
        return found
    }

    #if !os(macOS)
    /// iOS: typing in code is not corrected (the keyboard's autocorrection is off while the cursor is in code). Spelling
    /// marks cannot be kept off a range in UITextView: they stay checked for the whole text.
    func updateCorrection() {
        guard let textView else { return }
        let location = textView.selectedRange.location
        let inCode = isCode(NSRange(location: location, length: 0)) || (location > 0 && isCode(NSRange(location: location - 1, length: 1)))
        let wanted: UITextAutocorrectionType = inCode ? .no : .default
        guard textView.autocorrectionType != wanted else { return }
        textView.autocorrectionType = wanted
        if textView.isFirstResponder { textView.reloadInputViews() }
    }
    #endif

    /// The cursor never sits inside a marker or in front of a checkbox.
    func selectionChanged() {
        guard let textView, !isAdjusting else { return }
        let selection = textView.selectedRange
        if selection.length == 0 {
            let paragraph = paragraphRange(at: selection.location)
            let start = textStart(of: paragraph)
            if selection.location < start {
                textView.selectedRange = NSRange(location: start, length: 0)
                return
            }
        }
        resetTypingAttributes()
        updateLinkSearch()
        updateCursorLink()
        #if !os(macOS)
        updateCorrection()
        #endif
    }

    /// A click on a checkbox ticks it. `index` is the insertion point nearest the click (either side of the box),
    /// `point` the click in text container coordinates: only a click on the box itself counts, not one at the
    /// start of the item's first letter.
    func toggleCheckbox(near index: Int, at point: CGPoint) -> Bool {
        guard let storage, textView?.isEditable == true else { return false }
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            guard storage.attribute(.attachment, at: candidate, effectiveRange: nil) != nil,
                  storage.attribute(.noteChecked, at: candidate, effectiveRange: nil) != nil,
                  storage.attribute(.noteRawBlock, at: candidate, effectiveRange: nil) == nil,
                  storage.attribute(.noteEntryLink, at: candidate, effectiveRange: nil) == nil else { continue }
            // Without a layout to ask (never with TextKit 2) the nearest box counts, as before.
            if let box = frame(ofCharacterAt: candidate), !box.contains(point) { continue }
            let checked = storage.attribute(.noteChecked, at: candidate, effectiveRange: nil) as? Bool ?? false
            let paragraph = paragraphRange(at: candidate)
            let (_, indent) = kind(of: paragraph)
            withStructuralUndo(checked ? String(localized: "Uncheck Item") : String(localized: "Check Item")) {
                restyle(paragraph, kind: .checklist(checked: !checked), indent: indent)
            }
            // A tick is no typing that goes on: it reaches the note now and is stored right away.
            controller.requestSave()
            flush()
            return true
        }
        return false
    }

    /// Where one character is laid out, in text container coordinates (the line's height, the glyph's width).
    func frame(ofCharacterAt location: Int) -> CGRect? {
        guard let layout = textView?.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: location),
              let end = content.location(start, offsetBy: 1),
              let range = NSTextRange(location: start, end: end) else { return nil }
        var frame: CGRect?
        layout.enumerateTextSegments(in: range, type: .standard, options: []) { _, segment, _, _ in
            frame = frame.map { $0.union(segment) } ?? segment
            return true
        }
        return frame
    }

    // MARK: Blocks (tables, images, dividers, code)

    /// What Return at the end of a plain line makes of it (`typedBlock`).
    enum TypedBlock {
        /// "```" or "```swift": a code block with its closing fence, the cursor inside.
        case code(fence: String)
        /// "---", "***", "___" (not under a line of text: that is a Setext heading's underline, left as typed).
        case divider(source: String)
        /// A row of dashes under a row: the table of both (`from`: where the row starts).
        case table(MarkdownTable, source: String, from: Int)
        /// A row typed under a table: the table's next row (`from`: where the table starts).
        case row(MarkdownTable, source: String, from: Int)
        /// `===` or `---` under a paragraph's lines (`lines`, top to bottom): a Setext heading of them.
        case setext(underline: String, lines: [NSRange])

        var actionName: String {
            switch self {
            case .code: String(localized: "Insert Code Block")
            case .divider: String(localized: "Insert Divider")
            case .table, .row: String(localized: "Insert Table")
            case .setext: String(localized: "Make Heading")
            }
        }
    }

    /// The plain text of a paragraph without blocks or links to entries (nil otherwise): a line as typed.
    private func plainLine(_ paragraph: NSRange) -> String? {
        guard let storage, paragraph.length > 0, kind(of: paragraph).0 == .paragraph, !hasBlock(paragraph) else { return nil }
        let content = contentRange(of: paragraph)
        var plain = true
        storage.enumerateAttributes(in: content, options: []) { attributes, _, stop in
            // A character shown without its backslash (`\---`) is no block's.
            if attributes[.attachment] != nil || attributes[.noteEscape] != nil { plain = false; stop.pointee = true }
        }
        return plain ? string.substring(with: content) : nil
    }

    /// The block Return at `location` begins on a plain line, as opening the note would read the line: a code fence,
    /// a divider, a table's row of dashes under its first row, or a row under a table. nil for everything else (the
    /// cursor not at the line's end, a line with links to entries).
    func typedBlock(at location: Int, paragraph: NSRange) -> TypedBlock? {
        let content = contentRange(of: paragraph)
        guard location == NSMaxRange(content), content.length >= 3, let line = plainLine(paragraph) else { return nil }
        if NoteRichText.isFence(line) {
            // A fence's info string has no backtick ("```a```" is inline code).
            let ticks = line.drop { $0 == " " }.prefix { $0 == "`" }
            guard !line.drop(while: { $0 == " " }).dropFirst(ticks.count).contains("`") else { return nil }
            return .code(fence: String(ticks))
        }
        let previous = paragraph.location > 0 ? paragraphRange(at: paragraph.location - 1) : nil
        if MarkdownTable.isRow(line), let previous {
            if let header = plainLine(previous), MarkdownTable.isDelimiterRow(line), let table = MarkdownTable(lines: [header, line]) {
                return .table(table, source: header + "\n" + line, from: previous.location)
            }
            // A row under a table whose paragraph is the table alone.
            let above = contentRange(of: previous)
            if above.length == 1, let storage, let source = storage.attribute(.noteRawBlock, at: above.location, effectiveRange: nil) as? String,
               case .block(.table, let joined)? = NoteRichText.scan(source + "\n" + line).first, joined == source + "\n" + line,
               let table = MarkdownTable(lines: joined.components(separatedBy: "\n")) {
                return .row(table, source: joined, from: above.location)
            }
            return nil
        }
        if NoteMarkdown.isSetextUnderline(line), let lines = setextLines(above: paragraph) {
            return .setext(underline: line, lines: lines)
        }
        guard NoteRichText.isDivider(line) else { return nil }
        // Read as the note will be read: under a line of text, "---" is a Setext heading's underline, no divider.
        var lines: [String] = []
        var above = previous
        for _ in 0..<2 {
            guard let paragraph = above else { break }
            lines.insert(plainLine(paragraph) ?? "", at: 0)
            above = paragraph.location > 0 ? paragraphRange(at: paragraph.location - 1) : nil
        }
        guard case .block(.divider, _)? = NoteRichText.scan(lines: lines + [line]).last else { return nil }
        return .divider(source: line)
    }

    /// The lines of text over `paragraph` that `===` or `---` typed there makes a Setext heading of, as opening the
    /// note would read them (`NoteMarkdown.setextHeadings`): plain lines up to an empty line, a heading, a block, code or
    /// the note's start; nil when there are none or they continue a list item or a quote.
    func setextLines(above paragraph: NSRange) -> [NSRange]? {
        guard let storage else { return nil }
        var lines: [NSRange] = []
        var above: NSRange? = paragraph.location > 0 ? paragraphRange(at: paragraph.location - 1) : nil
        func isText(_ line: NSRange) -> Bool {
            let content = contentRange(of: line)
            guard content.length > 0, kind(of: line).0 == .paragraph, continuation(of: line) == nil, !hasBlock(line) else { return false }
            let markdown = NoteMarkdown.inlineMarkdown(storage, range: content, kind: .paragraph)
            return !markdown.trimmingCharacters(in: .whitespaces).isEmpty && NoteInline.referenceDefinition(in: markdown) == nil
                && NoteMarkdown.footnoteDefinition(in: markdown) == nil
        }
        while let line = above, isText(line) {
            lines.insert(line, at: 0)
            above = line.location > 0 ? paragraphRange(at: line.location - 1) : nil
        }
        guard let first = lines.first else { return nil }
        let head = string.substring(with: contentRange(of: first))
        guard let c = head.first, c != " ", c != "\t", storage.attribute(.noteEscape, at: first.location, effectiveRange: nil) == nil else { return nil }
        if let line = above {
            let (kind, _) = kind(of: line)
            guard contentRange(of: line).length == 0 || kind.headingLevel > 0 || kind == .code || hasBlock(line) else { return nil }
        }
        return lines
    }

    /// Makes the block Return began (`typedBlock`): the line (and the row above) becomes it, a line follows for the
    /// cursor (inside a code block: its empty first line).
    private func makeBlock(_ typed: TypedBlock, paragraph: NSRange) {
        guard let storage, let textView else { return }
        let content = contentRange(of: paragraph)
        if case .setext(let underline, let lines) = typed {
            // The lines become the heading (their marks and links stay), the underline is kept on its last line; the
            // underline's own line is the empty line for the cursor.
            isAdjusting = true
            storage.replaceCharacters(in: content, with: "")
            isAdjusting = false
            let level = underline.contains("=") ? 1 : 2
            for (index, line) in lines.enumerated() {
                let heading = restyleNow(line, kind: .heading(level), indent: 0, mark: nil)
                isAdjusting = true
                storage.addAttribute(.noteSetext, value: index == lines.count - 1 ? underline : "", range: heading)
                isAdjusting = false
            }
            textView.selectedRange = NSRange(location: min(content.location, storage.length), length: 0)
            textView.typingAttributes = plainAttributes
            resetTypingAttributes()
            textView.didRestyle()
            commit()
            return
        }
        let line = string.substring(with: content)
        let replaced: NSRange
        let piece = NSMutableAttributedString()
        var caret: Int
        switch typed {
        case .code(let fence):
            replaced = content
            piece.append(NoteMarkdown.attributed(from: line + "\n\n" + fence))
            caret = content.location + (line as NSString).length + 1
        case .divider(let source):
            replaced = content
            piece.append(NoteMarkdown.blockString(.divider, source: source))
            piece.append(NSAttributedString(string: "\n", attributes: plainAttributes))
            caret = content.location + piece.length
        case .table(let table, let source, let from), .row(let table, let source, let from):
            replaced = NSRange(location: from, length: NSMaxRange(content) - from)
            piece.append(NoteMarkdown.blockString(.table(table), source: source))
            piece.append(NSAttributedString(string: "\n", attributes: plainAttributes))
            caret = from + piece.length
        case .setext:
            return
        }
        isAdjusting = true
        storage.replaceCharacters(in: replaced, with: piece)
        isAdjusting = false
        caret = min(caret, storage.length)
        textView.selectedRange = NSRange(location: caret, length: 0)
        if case .code = typed {
            resetTypingAttributes()
        } else {
            // On the new line as plain text (an empty last line has no characters to read its kind from).
            textView.typingAttributes = plainAttributes
            resetTypingAttributes()
        }
        renumberIfNeeded()
        textView.didRestyle()
        commit()
    }

    /// The paragraph holds a table, image or divider.
    func hasBlock(_ paragraph: NSRange) -> Bool {
        guard let storage, paragraph.length > 0, paragraph.location < storage.length else { return false }
        var found = false
        let range = NSRange(location: paragraph.location, length: min(paragraph.length, storage.length - paragraph.location))
        storage.enumerateAttribute(.noteRawBlock, in: range, options: []) { value, _, stop in
            if value != nil { found = true; stop.pointee = true }
        }
        return found
    }

    /// A fence line that closes a code block: an even number of fences up to and including it.
    private func isClosingFence(_ paragraph: NSRange) -> Bool {
        let content = contentRange(of: paragraph)
        guard NoteRichText.isFence(string.substring(with: content)) else { return false }
        var fences = 0
        var location = 0
        while location <= paragraph.location, location < string.length {
            let range = paragraphRange(at: location)
            if kind(of: range).0 == .code, NoteRichText.isFence(string.substring(with: contentRange(of: range))) { fences += 1 }
            location = range.location + max(range.length, 1)
        }
        return fences % 2 == 0
    }

    /// Plain paragraph attributes for text put around blocks.
    private var plainAttributes: [NSAttributedString.Key: Any] {
        var attributes = NoteMarkdown.inlineAttributes(kind: .paragraph, bold: false, italic: false)
        attributes.merge(NoteMarkdown.paragraphAttributes(kind: .paragraph, indent: 0)) { $1 }
        return attributes
    }

    /// Where a new block goes: in place of the paragraph with the cursor when that is empty, otherwise after it.
    /// `piece` gets the newline in front when needed; the returned location is where the block starts.
    private func insertionPoint(_ piece: NSMutableAttributedString) -> (at: Int, hasNewline: Bool)? {
        guard let storage, let textView else { return nil }
        let cursor = min(textView.selectedRange.location, storage.length)
        let paragraph = paragraphRange(at: cursor)
        let content = contentRange(of: paragraph)
        let isEmpty = content.length == 0 && kind(of: paragraph).0 == .paragraph
        if !isEmpty { piece.append(NSAttributedString(string: "\n", attributes: plainAttributes)) }
        return (content.location + content.length, paragraph.length > content.length)
    }

    /// Puts a block in a paragraph of its own (see `insertionPoint`). An empty line follows when the block would
    /// end the text, so there is somewhere to type on. Returns where the block's character is.
    @discardableResult
    func insertBlock(_ block: RichBlock) -> Int? {
        var location: Int?
        withStructuralUndo(Self.insertName(of: block)) { location = insertBlockNow(block) }
        return location
    }

    private static func insertName(of block: RichBlock) -> String {
        switch block {
        case .table: String(localized: "Insert Table")
        case .image: String(localized: "Insert Image")
        case .divider: String(localized: "Insert Divider")
        }
    }

    private func insertBlockNow(_ block: RichBlock) -> Int? {
        guard let storage, let textView else { return nil }
        flush()
        let piece = NSMutableAttributedString()
        guard let point = insertionPoint(piece) else { return nil }
        let (at, hasNewline) = point
        let blockLocation = at + piece.length
        piece.append(NoteMarkdown.blockString(block, source: block.markdown))
        if !hasNewline { piece.append(NSAttributedString(string: "\n", attributes: plainAttributes)) }
        isAdjusting = true
        storage.replaceCharacters(in: NSRange(location: at, length: 0), with: piece)
        isAdjusting = false
        // On the line after the block, as plain text (an empty last line has no characters to read its kind from,
        // and the typing attributes may still be those of a quote or code line before the block).
        textView.selectedRange = NSRange(location: min(blockLocation + 2, storage.length), length: 0)
        textView.typingAttributes = plainAttributes
        resetTypingAttributes()
        renumberIfNeeded()
        textView.didRestyle()
        commit()
        return blockLocation
    }

    /// "```", an empty code line, "```" (see `insertionPoint`); the cursor on the empty line.
    func insertCodeBlock() {
        withStructuralUndo(String(localized: "Insert Code Block")) { insertCodeBlockNow() }
    }

    private func insertCodeBlockNow() {
        guard let storage, let textView else { return }
        flush()
        let piece = NSMutableAttributedString()
        guard let point = insertionPoint(piece) else { return }
        let (at, hasNewline) = point
        let start = at + piece.length
        var code = NoteMarkdown.inlineAttributes(kind: .code, bold: false, italic: false)
        code.merge(NoteMarkdown.paragraphAttributes(kind: .code, indent: 0)) { $1 }
        piece.append(NSAttributedString(string: "```\n\n```", attributes: code))
        if !hasNewline { piece.append(NSAttributedString(string: "\n", attributes: plainAttributes)) }
        isAdjusting = true
        storage.replaceCharacters(in: NSRange(location: at, length: 0), with: piece)
        isAdjusting = false
        textView.selectedRange = NSRange(location: start + 4, length: 0)
        resetTypingAttributes()
        textView.didRestyle()
        commit()
    }

    /// The block at `location` (or else the first one with `source`) gets new Markdown; nil takes it away.
    func replaceBlock(at location: Int, source: String, with block: RichBlock?) {
        let name: String
        switch block {
        case .table: name = String(localized: "Edit Table")
        case .image, .divider: name = String(localized: "Replace")
        case nil: name = String(localized: "Delete")
        }
        withStructuralUndo(name) { replaceBlockNow(at: location, source: source, with: block) }
    }

    /// A table just put in (`insertBlock`) closed in its editor: the table it became, or nil (cancelled). Its putting
    /// in is taken back first, so the table that stays is one step of Undo and a cancelled one leaves none.
    func finishNewBlock(at location: Int, source: String, with block: RichBlock?) {
        if let storage, let undo = textView?.undoManager, undo.canUndo, !undo.isUndoing, !undo.isRedoing,
           undo.undoActionName == Self.insertName(of: .table(MarkdownTable.empty())),
           location < storage.length, storage.attribute(.noteRawBlock, at: location, effectiveRange: nil) as? String == source {
            undo.undo()
            if let block { insertBlock(block) }
            return
        }
        replaceBlock(at: location, source: source, with: block)
    }

    private func replaceBlockNow(at location: Int, source: String, with block: RichBlock?) {
        guard let storage, let textView else { return }
        flush()
        func sourceAt(_ index: Int) -> String? {
            guard index >= 0, index < storage.length else { return nil }
            return storage.attribute(.noteRawBlock, at: index, effectiveRange: nil) as? String
        }
        var index = sourceAt(location) == source ? location : nil
        if index == nil {
            storage.enumerateAttribute(.noteRawBlock, in: NSRange(location: 0, length: storage.length), options: []) { value, range, stop in
                if value as? String == source { index = range.location; stop.pointee = true }
            }
        }
        guard let index else {
            if let block { insertBlock(block) }
            return
        }
        isAdjusting = true
        if let block {
            storage.replaceCharacters(in: NSRange(location: index, length: 1), with: NoteMarkdown.blockString(block, source: block.markdown))
        } else {
            // A block alone on its line goes with the line.
            let paragraph = paragraphRange(at: index)
            let alone = contentRange(of: paragraph).length == 1
            storage.deleteCharacters(in: alone ? paragraph : NSRange(location: index, length: 1))
        }
        isAdjusting = false
        textView.selectedRange = NSRange(location: min(index, storage.length), length: 0)
        resetTypingAttributes()
        textView.didRestyle()
        commit()
    }

    /// The block under a tap or click: a table opens its editor. `index` and `point` as for `toggleCheckbox`.
    func tapBlock(near index: Int, at point: CGPoint) -> Bool {
        guard let storage, textView?.isEditable == true else { return false }
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            guard let source = storage.attribute(.noteRawBlock, at: candidate, effectiveRange: nil) as? String,
                  let attachment = storage.attribute(.attachment, at: candidate, effectiveRange: nil) as? NoteBlockAttachment else { continue }
            if let box = frame(ofCharacterAt: candidate), !box.contains(point) { continue }
            guard case .table(let table) = attachment.block else { return false }
            controller.tableRequest = TableEditRequest(table: table, location: candidate, source: source, isNew: false)
            return true
        }
        return false
    }

    /// An image came in from iCloud: the blocks showing it are laid out again.
    func refreshImage(_ fileName: String) {
        guard let storage, let textView else { return }
        var places: [(Int, String)] = []
        storage.enumerateAttribute(.noteRawBlock, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let source = value as? String, source.contains(fileName) else { return }
            for offset in 0..<range.length { places.append((range.location + offset, source)) }
        }
        guard !places.isEmpty else { return }
        let selection = textView.selectedRange
        isAdjusting = true
        for (location, source) in places.reversed() {
            guard case .block(let block, _)? = NoteRichText.scan(source).first else { continue }
            storage.replaceCharacters(in: NSRange(location: location, length: 1), with: NoteMarkdown.blockString(block, source: source))
        }
        isAdjusting = false
        textView.selectedRange = selection
        textView.didRestyle()
    }

    /// Markdown from outside (a paste) put in at the selection, formatted as the editor shows it: tables, images and
    /// dividers become blocks, links to entries links. Without `always` only Markdown that has blocks or links is
    /// taken (false lets the text view paste as usual). One line of plain text goes into the line at the cursor and
    /// takes its kind; more lines go in on lines of their own (an empty list item at the cursor gives way).
    /// One step of Undo ("Paste").
    @discardableResult
    func pasteMarkdown(_ pasted: String, always: Bool = false) -> Bool {
        guard let storage, let textView, textView.isEditable else { return false }
        if !always {
            let hasBlocks = NoteRichText.scan(pasted).contains { if case .block = $0 { true } else { false } }
            guard hasBlocks || !EntryLinks.links(in: pasted).isEmpty else { return false }
        }
        guard !pasted.isEmpty else { return true }
        // Images of another note come along as files of this one.
        let pasted = controller.adoptingImages(in: pasted)
        var selection = textView.selectedRange
        selection.location = min(selection.location, storage.length)
        selection.length = min(selection.length, storage.length - selection.location)
        let paragraph = paragraphRange(at: selection.location)
        let content = contentRange(of: paragraph)
        let start = textStart(of: paragraph)
        let segments = NoteRichText.scan(pasted)
        let converted: NSMutableAttributedString
        let insertedLength: Int
        if segments.count == 1, case .line(let line, false) = segments[0], NoteBlock.parse(line: line).kind == .paragraph {
            // Into the line: never into its marker.
            if selection.length == 0, selection.location < start { selection.location = start }
            let (kind, indent) = selection.location < start ? (NoteBlock.Kind.paragraph, 0) : self.kind(of: paragraph)
            let mark: NoteMarkdown.ListMark = kind == .paragraph ? (nil, nil, []) : listMark(of: paragraph)
            converted = NSMutableAttributedString(attributedString: NoteMarkdown.inline(line, kind: kind))
            let whole = NSRange(location: 0, length: converted.length)
            converted.addAttributes(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent, marker: mark.marker, start: mark.start, widths: mark.widths), range: whole)
            if selection.location >= start, paragraph.length > 0, paragraph.location < storage.length {
                // The paragraph's own (a line of a list item, a Setext heading, a callout) stay.
                converted.addAttributes(NoteMarkdown.paragraphLevel(storage.attributes(at: paragraph.location, effectiveRange: nil)), range: whole)
            }
            NoteMarkdown.colorTags(in: converted, range: whole, kind: kind)
            insertedLength = converted.length
        } else {
            converted = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: pasted))
            if selection.location > paragraph.location, selection.location == start, start == content.location + content.length {
                // An empty list item or checklist line: the pasted lines take its place.
                selection = NSRange(location: paragraph.location, length: selection.length + selection.location - paragraph.location)
            } else if selection.location > paragraph.location {
                converted.insert(NSAttributedString(string: "\n", attributes: plainAttributes), at: 0)
            }
            insertedLength = converted.length
            let end = selection.location + selection.length
            let endContent = contentRange(of: paragraphRange(at: end))
            if end < endContent.location + endContent.length, !converted.string.hasSuffix("\n") {
                converted.append(NSAttributedString(string: "\n", attributes: plainAttributes))
            }
        }
        withStructuralUndo(String(localized: "Paste")) {
            isAdjusting = true
            storage.replaceCharacters(in: selection, with: converted)
            NoteMarkdown.highlightCode(in: storage, at: selection.location)
            isAdjusting = false
            textView.selectedRange = NSRange(location: min(selection.location + insertedLength, storage.length), length: 0)
            resetTypingAttributes()
            renumberIfNeeded()
        }
        textView.didRestyle()
        commit()
        return true
    }

    /// Markdown put in at the selection on lines of its own (a note template): headings, lists, tables and the
    /// rest as the editor shows them. The cursor goes to `cursor` (an offset in `markdown`), else after it.
    func insertMarkdown(_ markdown: String, cursor: Int? = nil) {
        guard let storage, let textView, textView.isEditable else { return }
        flush()
        var selection = textView.selectedRange
        selection.location = min(selection.location, storage.length)
        selection.length = min(selection.length, storage.length - selection.location)
        let converted = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: markdown))
        let paragraph = paragraphRange(at: selection.location)
        let content = contentRange(of: paragraph)
        // On a line of its own: after the text before the cursor, before the text after it.
        var lead = 0
        if selection.location > paragraph.location {
            converted.insert(NSAttributedString(string: "\n", attributes: plainAttributes), at: 0)
            lead = 1
        }
        let insertedLength = converted.length
        if selection.location + selection.length < content.location + content.length {
            converted.append(NSAttributedString(string: "\n", attributes: plainAttributes))
        }
        withStructuralUndo(String(localized: "Insert Template")) {
            isAdjusting = true
            storage.replaceCharacters(in: selection, with: converted)
            isAdjusting = false
            var caret = selection.location + insertedLength
            if let cursor {
                let before = String(markdown.prefix(max(0, cursor)))
                caret = selection.location + lead + NoteMarkdown.attributed(from: before).length
            }
            textView.selectedRange = NSRange(location: min(caret, storage.length), length: 0)
            resetTypingAttributes()
            renumberIfNeeded()
        }
        textView.didRestyle()
        commit()
    }

    /// The selection as Markdown for copy and cut (nil without a selection): list marks, checkboxes, headings,
    /// bold and italic as Markdown, tables, images and dividers as their source, links to entries as links. A
    /// selection inside one line, or one that starts in the middle of a line, takes that line's text without its
    /// mark ("tem" of a list item "Item" is "tem", not "- tem").
    func selectedMarkdown() -> String? {
        guard let storage, let textView, textView.selectedRange.length > 0 else { return nil }
        var range = textView.selectedRange
        range.location = min(range.location, storage.length)
        range.length = min(range.length, storage.length - range.location)
        guard range.length > 0 else { return nil }
        let first = paragraphRange(at: range.location)
        let start = textStart(of: first)
        // Begun inside the marker or right after it: from the line's start, the marker (a ticked box) included.
        if range.location > first.location, range.location <= start {
            range = NSRange(location: first.location, length: range.length + range.location - first.location)
        }
        let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let content = contentRange(of: first)
        let contentEnd = content.location + content.length
        let end = range.location + range.length
        let partial = range.location > start || end < contentEnd
        if partial, !hasBlock(first) {
            let (kind, _) = kind(of: first)
            let length = min(contentEnd, end) - range.location
            let hasOwn = continuation(of: first) != nil
            if length > 0, kind != .paragraph || hasOwn {
                let piece = NSRange(location: 0, length: length)
                for key in NoteMarkdown.blockKeys { part.removeAttribute(key, range: piece) }
                if kind.headingLevel > 0 {
                    // A heading's letters are bold by its kind, not by a mark.
                    part.enumerateAttribute(.font, in: piece, options: []) { value, run, _ in
                        guard let font = value as? PlatformFont else { return }
                        part.addAttribute(.font, value: NoteMarkdown.font(kind: .paragraph, bold: false, italic: NoteMarkdown.isItalic(font)), range: run)
                    }
                }
            }
        }
        return NoteMarkdown.markdown(from: part)
    }

    private func observeImages() {
        appObservers.append(NotificationCenter.default.addObserver(forName: .noteInlineImageReady, object: nil, queue: .main) { [weak self] note in
            guard let name = note.object as? String else { return }
            MainActor.assumeIsolated { self?.refreshImage(name) }
        })
    }

    // MARK: Commands

    func perform(_ command: NoteEditorCommand) {
        guard let textView else { return }
        switch command {
        case .setKind(let kind):
            withStructuralUndo(String(localized: "Format")) {
                for paragraph in selectedParagraphs().reversed() {
                    let (current, indent) = self.kind(of: paragraph)
                    var same = current == kind
                    if case .checklist = kind, case .checklist = current { same = true }
                    let next: NoteBlock.Kind = same ? .paragraph : kind
                    restyle(paragraph, kind: next, indent: next.isList ? indent : 0)
                }
                renumberIfNeeded()
            }
            selectionChanged()
        case .shift(let deeper):
            shift(deeper: deeper)
        case .toggleInline(let mark):
            withStructuralUndo(Self.markName(mark)) {
                if mark == "**" || mark == "*" { toggleInline(mark) } else { toggleMark(mark) }
            }
        case .moveLine(let up):
            moveLine(up: up)
            return
        case .appendChecklistItem:
            appendChecklistItem()
            return
        case .insertBlock(let block):
            insertBlock(block)
            return
        case .insertCodeBlock:
            insertCodeBlock()
            return
        case .insertCallout(let kind):
            insertCallout(kind)
            return
        case .lineInItem:
            if !insertLineInItem() { type("\n") }
            return
        }
        textView.didRestyle()
        commit()
    }

    /// A callout's title is bold by its look: text that leaves it (a new line, the mark taken away) is bold only where
    /// a mark made it so.
    func unboldTitle(in range: NSRange) {
        guard let storage, range.length > 0 else { return }
        storage.enumerateAttributes(in: range, options: []) { attributes, run, _ in
            guard attributes[.attachment] == nil, attributes[.noteStrongMark] == nil, let font = attributes[.font] as? PlatformFont,
                  NoteMarkdown.isBold(font) else { return }
            storage.addAttribute(.font, value: NoteMarkdown.withTraits(font, bold: false, italic: NoteMarkdown.isItalic(font)), range: run)
        }
        NoteMarkdown.decorate(storage, range: range, kind: .quote)
    }

    /// A Setext heading's paragraph (its underline kept on it; a line of a heading of several lines too).
    func isSetextHeading(_ paragraph: NSRange) -> Bool {
        guard let storage, paragraph.length > 0, paragraph.location < storage.length else { return false }
        return storage.attribute(.noteSetext, at: paragraph.location, effectiveRange: nil) != nil
    }

    /// The last line of a Setext heading: its underline follows it in the Markdown.
    func hasSetextUnderline(_ paragraph: NSRange) -> Bool {
        guard let storage, paragraph.length > 0, paragraph.location < storage.length else { return false }
        return (storage.attribute(.noteSetext, at: paragraph.location, effectiveRange: nil) as? String)?.isEmpty == false
    }

    /// The list item a line without a mark belongs to: the nearest list item above it (lines of it, empty lines
    /// between). Its kind, level and mark.
    func listItem(above paragraph: NSRange) -> (kind: NoteBlock.Kind, indent: Int, mark: NoteMarkdown.ListMark)? {
        var location = paragraph.location
        while location > 0 {
            let above = paragraphRange(at: location - 1)
            let (kind, indent) = kind(of: above)
            if kind.isList { return (kind, indent, listMark(of: above)) }
            let empty = contentRange(of: above).length == 0
            guard kind == .paragraph, empty || continuation(of: above) != nil else { return nil }
            location = above.location
        }
        return nil
    }

    /// Shift-Return in a list item (or a line of one): a new line of the item without a mark (its whitespace the
    /// item's text column as Markdown has it), the text after the cursor on it. One step of Undo. False outside lists.
    @discardableResult
    func insertLineInItem() -> Bool {
        guard let storage, let textView, textView.isEditable else { return false }
        let selection = textView.selectedRange
        let paragraph = paragraphRange(at: selection.location)
        guard selection.location >= textStart(of: paragraph), NSMaxRange(selection) <= NSMaxRange(contentRange(of: paragraph)) else { return false }
        let (kind, indent) = kind(of: paragraph)
        let value: String
        if kind.isList {
            let mark = listMark(of: paragraph)
            let space = NoteBlock.indentation(for: indent, widths: mark.widths)
            // The column of the item's text: the width of its mark (`- `, `1. `, a checklist's `- `).
            let head = NoteBlock(kind: kind, indent: 0, text: "", marker: mark.marker).mark(number: 1)
            let width: Int
            if case .checklist = kind { width = NoteBlock.isNumberedChecklist(kind, marker: mark.marker) ? head.count - 4 : 2 } else { width = head.count }
            value = "\(indent)|" + space + String(repeating: " ", count: max(2, width))
        } else if let continuation = continuation(of: paragraph) {
            value = "\(continuation.level)|" + continuation.space
        } else {
            return false
        }
        let level = Int(value.prefix { $0 != "|" }) ?? 0
        withStructuralUndo(String(localized: "New Line in Item")) {
            isAdjusting = true
            storage.replaceCharacters(in: selection, with: NSAttributedString(string: "\n", attributes: textView.typingAttributes))
            isAdjusting = false
            var line = paragraphRange(at: selection.location + 1)
            line = restyle(line, kind: .paragraph, indent: 0)
            var attributes: [NSAttributedString.Key: Any] = [.noteContinuation: value, .paragraphStyle: NoteMarkdown.continuationStyle(level: level)]
            if line.length > 0 {
                isAdjusting = true
                storage.addAttributes(attributes, range: line)
                isAdjusting = false
            }
            textView.selectedRange = NSRange(location: selection.location + 1, length: 0)
            if line.length == 0 || contentRange(of: line).length == 0 {
                // Nothing to carry it yet: what is typed next.
                var typing = NoteMarkdown.inlineAttributes(kind: .paragraph, bold: false, italic: false)
                typing.merge(attributes) { $1 }
                attributes = typing
                textView.typingAttributes = typing
            }
            resetTypingAttributes()
            renumberIfNeeded()
        }
        textView.didRestyle()
        commit()
        return true
    }

    /// A callout (`> [!kind]` and an empty line of it) after the cursor's paragraph (in its place when empty), the
    /// cursor on its line of text. One step of Undo ("Insert Callout").
    func insertCallout(_ kind: String) {
        withStructuralUndo(String(localized: "Insert Callout")) { insertCalloutNow(kind) }
    }

    private func insertCalloutNow(_ kind: String) {
        guard let storage, let textView, textView.isEditable else { return }
        flush()
        let piece = NSMutableAttributedString()
        guard let point = insertionPoint(piece) else { return }
        let (at, hasNewline) = point
        var quote = NoteMarkdown.inlineAttributes(kind: .quote, bold: false, italic: false)
        quote.merge(NoteMarkdown.paragraphAttributes(kind: .quote, indent: 0)) { $1 }
        quote[.noteCalloutKind] = kind
        let header = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: "> [!\(kind)]"))
        header.append(NSAttributedString(string: "\n", attributes: header.attributes(at: 0, effectiveRange: nil).filter { $0.key != .attachment }))
        piece.append(header)
        let body = at + piece.length
        isAdjusting = true
        storage.replaceCharacters(in: NSRange(location: at, length: 0), with: piece)
        // The line of text: a line of the callout (an empty last line has no characters: what is typed next).
        let line = paragraphRange(at: body)
        if line.length > 0, line.location == body {
            for key in NoteMarkdown.blockKeys { storage.removeAttribute(key, range: line) }
            storage.addAttributes(quote, range: line)
        }
        isAdjusting = false
        textView.selectedRange = NSRange(location: min(body, storage.length), length: 0)
        textView.typingAttributes = quote
        resetTypingAttributes()
        renumberIfNeeded()
        textView.didRestyle()
        commit()
    }

    /// Where line `index` of the Markdown starts in the view. A table is one paragraph of the view but several lines
    /// of the Markdown: the paragraph that holds the line.
    private func location(ofLine index: Int) -> Int {
        guard let storage else { return 0 }
        var location = 0
        var line = 0
        while location < string.length {
            let paragraph = paragraphRange(at: location)
            let content = contentRange(of: paragraph)
            let lines = NoteMarkdown.blockLines(in: storage, content: content)?.reduce(0) { $0 + $1.components(separatedBy: "\n").count }
                ?? (hasSetextUnderline(paragraph) ? 2 : 1)
            if line + lines > index { return paragraph.location }
            line += lines
            location = paragraph.location + max(paragraph.length, 1)
        }
        return min(location, string.length)
    }

    /// The Markdown line the paragraph at `location` starts on.
    private func markdownLine(at location: Int) -> Int {
        guard let storage else { return 0 }
        let start = paragraphRange(at: location).location
        guard start > 0 else { return 0 }
        return NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: 0, length: start))).components(separatedBy: "\n").count - 1
    }

    /// Markdown changed here as lines (move, append): written to the note and shown, the cursor on `line`.
    private func replaceMarkdown(_ markdown: String, cursorLine line: Int, atEnd: Bool) {
        guard let textView else { return }
        load(markdown, keepUndo: true)
        let start = location(ofLine: line)
        let end = contentRange(of: paragraphRange(at: start))
        textView.selectedRange = NSRange(location: atEnd ? end.location + end.length : textStart(of: paragraphRange(at: start)), length: 0)
        resetTypingAttributes()
        textView.didRestyle()
        if text.wrappedValue != markdown { text.wrappedValue = markdown }
    }

    private func moveLine(up: Bool) {
        guard let textView else { return }
        flush()
        let markdown = text.wrappedValue
        // Tables, images and dividers are not moved line by line, nor is a line moved into them.
        let current = paragraphRange(at: textView.selectedRange.location)
        let neighbor: NSRange? = up
            ? (current.location > 0 ? paragraphRange(at: current.location - 1) : nil)
            : (current.location + current.length < string.length ? paragraphRange(at: current.location + current.length) : nil)
        if hasBlock(current) || neighbor.map(hasBlock) == true { return }
        // Nor a Setext heading (its text and underline are two lines).
        if isSetextHeading(current) || neighbor.map(isSetextHeading) == true { return }
        let line = markdownLine(at: min(textView.selectedRange.location, string.length))
        let moved = Todos.moveLine(line, by: up ? -1 : 1, in: markdown)
        guard moved != markdown else { return }
        withStructuralUndo(String(localized: "Move Line")) {
            replaceMarkdown(moved, cursorLine: line + (up ? -1 : 1), atEnd: true)
        }
    }

    private func appendChecklistItem() {
        guard let textView else { return }
        flush()
        let markdown = Todos.appendingSubtask(to: text.wrappedValue)
        #if os(macOS)
        textView.window?.makeFirstResponder(textView)
        #else
        textView.becomeFirstResponder()
        #endif
        withStructuralUndo(String(localized: "Add Subtask")) {
            replaceMarkdown(markdown, cursorLine: markdown.components(separatedBy: "\n").count - 1, atEnd: true)
        }
    }

    private func shift(deeper: Bool) {
        withStructuralUndo(deeper ? String(localized: "Indent") : String(localized: "Outdent")) {
            for paragraph in selectedParagraphs().reversed() {
                let (kind, indent) = self.kind(of: paragraph)
                guard kind.isList else { continue }
                let next = min(NoteBlock.maxIndent, max(0, indent + (deeper ? 1 : -1)))
                if next != indent { restyle(paragraph, kind: kind, indent: next) }
            }
            renumberIfNeeded()
        }
        commit()
    }

    private func toggleInline(_ mark: String) {
        guard let storage, let textView else { return }
        var range = textView.selectedRange
        if range.length == 0 {
            // The word at the cursor.
            let start = textStart(of: paragraphRange(at: range.location))
            var lower = range.location, upper = range.location
            func isWord(_ at: Int) -> Bool {
                guard at >= start, at < storage.length else { return false }
                let scalar = Unicode.Scalar(string.character(at: at)).map(Character.init)
                return scalar.map { $0.isLetter || $0.isNumber } ?? false
            }
            while isWord(lower - 1) { lower -= 1 }
            while isWord(upper) { upper += 1 }
            range = NSRange(location: lower, length: upper - lower)
        }
        let bold = mark == "**"
        if range.length == 0 {
            // Nothing to wrap: what is typed next gets the trait.
            var typing = textView.typingAttributes
            let font = typing[.font] as? PlatformFont ?? NoteMarkdown.baseFont(kind: .paragraph)
            let on = bold ? NoteMarkdown.isBold(font) : NoteMarkdown.isItalic(font)
            typing[.font] = NoteMarkdown.withTraits(font, bold: bold ? !on : NoteMarkdown.isBold(font), italic: bold ? NoteMarkdown.isItalic(font) : !on)
            textView.typingAttributes = typing
            return
        }
        // On when every run has the trait; then it is taken away, otherwise given to all.
        var allOn = true
        storage.enumerateAttribute(.font, in: range, options: []) { value, _, _ in
            guard let font = value as? PlatformFont else { allOn = false; return }
            if !(bold ? NoteMarkdown.isBold(font) : NoteMarkdown.isItalic(font)) { allOn = false }
        }
        isAdjusting = true
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, runRange, _ in
            if storage.attribute(.attachment, at: runRange.location, effectiveRange: nil) != nil { return }
            let font = value as? PlatformFont ?? NoteMarkdown.baseFont(kind: .paragraph)
            let newFont = NoteMarkdown.withTraits(
                font,
                bold: bold ? !allOn : NoteMarkdown.isBold(font),
                italic: bold ? NoteMarkdown.isItalic(font) : !allOn
            )
            storage.addAttribute(.font, value: newFont, range: runRange)
        }
        storage.endEditing()
        isAdjusting = false
        textView.selectedRange = range
    }

    /// The name of a mark's command (Undo's step, the Mac's Edit menu).
    static func markName(_ mark: String) -> String {
        switch mark {
        case "**", "__": String(localized: "Bold")
        case "*", "_": String(localized: "Italic")
        case "~~": String(localized: "Strikethrough")
        case "==": String(localized: "Highlight")
        case "<u>": String(localized: "Underline")
        default: String(localized: "Code")
        }
    }

    /// The name of the step that formats a span as typed (`formatTypedSpan`), by its kind.
    static func spanName(_ span: NoteInline.Span) -> String {
        switch span.kind {
        case .strong: markName("**")
        case .emphasis: markName("*")
        case .strikethrough: markName("~~")
        case .highlight: markName("==")
        case .code: markName("`")
        case .underline: markName("<u>")
        case .lowered: String(localized: "Subscript")
        case .raised: String(localized: "Superscript")
        case .keyboard: String(localized: "Key")
        case .image: String(localized: "Insert Image")
        case .entity: String(localized: "Character")
        case .escape: String(localized: "Escape")
        default: String(localized: "Add Link")
        }
    }

    private static func markKey(_ mark: String) -> (key: NSAttributedString.Key, value: Any) {
        switch mark {
        case "~~": (.noteStrike, true)
        case "==": (.noteHighlight, true)
        case "<u>": (.noteUnderline, "<u>")
        default: (.noteCode, "`")
        }
    }

    /// Struck through, highlighted or code: on the selection (taken off when all of it has it), off the span the
    /// cursor is in, else on or off for what is typed next (at the end of a span: typing on without it). Never on
    /// checkboxes, blocks or code lines; code never on a link to an entry (its Markdown would be code).
    private func toggleMark(_ mark: String) {
        guard let storage, let textView else { return }
        let (key, value) = Self.markKey(mark)
        var range = textView.selectedRange
        range.location = min(range.location, storage.length)
        range.length = min(range.length, storage.length - range.location)
        let paragraph = paragraphRange(at: range.location)
        if range.length == 0 {
            let content = contentRange(of: paragraph)
            let text = NSRange(location: textStart(of: paragraph), length: max(0, NSMaxRange(content) - textStart(of: paragraph)))
            if range.location > text.location, range.location < NSMaxRange(text),
               storage.attribute(key, at: range.location, effectiveRange: nil) != nil {
                var span = NSRange()
                if storage.attribute(key, at: range.location - 1, longestEffectiveRange: &span, in: text) != nil { range = span }
            }
            if range.length == 0 {
                // Nothing to take it off: what is typed next.
                let kind = kind(of: paragraph).0
                guard kind != .code else { return }
                var typing = textView.typingAttributes
                typing[key] = typing[key] == nil ? value : nil
                NoteMarkdown.decorate(&typing, kind: kind)
                textView.typingAttributes = typing
                typingOverride = (range.location, typing)
                return
            }
        }
        func applies(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
            if attributes[.attachment] != nil { return key != .noteCode && key != .noteUnderline && attributes[.noteEntryLink] != nil }
            return true
        }
        // Each paragraph with its kind (a code line takes no marks).
        var pieces: [(NSRange, NoteBlock.Kind)] = []
        var location = range.location
        repeat {
            let paragraph = paragraphRange(at: location)
            let kind = kind(of: paragraph).0
            let start = max(range.location, textStart(of: paragraph))
            let end = min(NSMaxRange(range), NSMaxRange(contentRange(of: paragraph)))
            if kind != .code, !hasBlock(paragraph), end > start { pieces.append((NSRange(location: start, length: end - start), kind)) }
            location = NSMaxRange(paragraph)
        } while location < NSMaxRange(range) && location < storage.length
        guard !pieces.isEmpty else { return }
        var allOn = true
        for (piece, _) in pieces {
            storage.enumerateAttributes(in: piece, options: []) { attributes, _, stop in
                if applies(attributes), attributes[key] == nil { allOn = false; stop.pointee = true }
            }
        }
        isAdjusting = true
        storage.beginEditing()
        for (piece, kind) in pieces {
            var runs: [NSRange] = []
            storage.enumerateAttributes(in: piece, options: []) { attributes, run, _ in
                if applies(attributes) { runs.append(run) }
            }
            for run in runs {
                if allOn { storage.removeAttribute(key, range: run) } else { storage.addAttribute(key, value: value, range: run) }
                storage.removeAttribute(.noteMarkOrder, range: run)
                NoteMarkdown.decorate(storage, range: run, kind: kind)
            }
            NoteMarkdown.colorTags(in: storage, range: piece, kind: kind)
        }
        storage.endEditing()
        isAdjusting = false
        resetTypingAttributes()
    }

    // MARK: Formatting as it is typed

    /// The reference definitions of the note as shown (`[label]: url` lines, shown as typed; not in code), as opening
    /// it reads them (`NoteMarkdown.attributed`). Only lines with "]:" are read: a key in a long note stays quick.
    func shownReferenceDefinitions() -> [String: String] {
        let text = string
        guard let storage, text.range(of: "]:").location != NSNotFound else { return [:] }
        var lines: [String] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            guard range.length > 3, text.range(of: "]:", options: [], range: range).location != NSNotFound else { return }
            let paragraph = self.paragraphRange(at: range.location)
            let kind = self.kind(of: paragraph).0
            guard kind == .paragraph else { return }
            lines.append(NoteMarkdown.inlineMarkdown(storage, range: range, kind: kind))
        }
        return NoteInline.referenceDefinitions(in: lines)
    }

    /// The key just typed closed a span (`**bold**`, `_it_`, `~~gone~~`, `==this==`, `` `code` ``, `[text](url)`): its marks are
    /// hidden and it is formatted at once, as opening the note would show it. Only the paragraph is set again; the
    /// cursor stays after the span, and what is typed next is without the span's format. One step of Undo of its
    /// own: Undo brings back the marks as typed (and typing on does not format them again). Never in a code line,
    /// a code span, an address or while a word is being composed (marked text).
    func formatTypedSpan() {
        guard let end = typedMarkEnd else { return }
        typedMarkEnd = nil
        guard let storage, let textView, textView.selectedRange == NSRange(location: end, length: 0), end <= storage.length else { return }
        #if os(macOS)
        if textView.hasMarkedText() { return }
        #else
        if textView.markedTextRange != nil { return }
        #endif
        let paragraph = paragraphRange(at: end)
        let (kind, indent) = kind(of: paragraph)
        guard kind != .code, !hasBlock(paragraph) else { return }
        let start = textStart(of: paragraph)
        let contentEnd = NSMaxRange(contentRange(of: paragraph))
        guard end > start, end <= contentEnd, storage.attribute(.noteCode, at: end - 1, effectiveRange: nil) == nil else { return }
        let line = NoteMarkdown.inlineMarkdown(storage, range: NSRange(location: start, length: contentEnd - start), kind: kind)
        let before = NoteMarkdown.inlineMarkdown(storage, range: NSRange(location: start, length: end - start), kind: kind, closes: false)
        guard line.hasPrefix(before) else { return }
        let cursor = (before as NSString).length
        let formats: Set<NoteInline.Kind> = [.strong, .emphasis, .strikethrough, .highlight, .code, .link, .entryLink,
                                             .underline, .lowered, .raised, .keyboard]
        // Shown as their character, picture or text without their marks, but closed by their last character: an entity
        // (`&amp;`), an escape (`\*`), an image with a web address (`![alt](https://…)`).
        let wholeSpans: Set<NoteInline.Kind> = [.entity, .escape, .image]
        // The note's reference definitions: `[text][label]` is a link as opening the note shows it (and stays one when
        // another span of its line is formatted).
        let definitions = line.contains("[") ? shownReferenceDefinitions() : [:]
        let read = NoteInline.$referenceDefinitions.withValue(definitions) { () -> (NoteInline.Span, [NoteMarkdown.InlinePiece], NSAttributedString)? in
            guard let span = NoteInline.spans(in: line).first(where: {
                (formats.contains($0.kind) && $0.markers.last.map(NSMaxRange) == cursor) || (wholeSpans.contains($0.kind) && NSMaxRange($0.range) == cursor)
            }), let pieces = NoteMarkdown.inlinePieces(line), NoteInline.markdown(pieces.map(\.run)) == line else { return nil }
            return (span, pieces, NoteMarkdown.inline(line, kind: kind))
        }
        guard let (span, pieces, shown) = read else { return }
        let lineSpans = NoteInline.$referenceDefinitions.withValue(definitions) { NoteInline.spans(in: line) }
        // Nothing to show otherwise (an image of a file name, an unknown entity): no step of Undo.
        if wholeSpans.contains(span.kind), shown.string == string.substring(with: NSRange(location: start, length: contentEnd - start)) { return }
        let formatted = NSMutableAttributedString(attributedString: shown)
        let whole = NSRange(location: 0, length: formatted.length)
        formatted.addAttributes(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent), range: whole)
        // The paragraph's own (its mark as written, a line of a list item, a Setext heading, a callout) stay.
        formatted.addAttributes(NoteMarkdown.paragraphLevel(storage.attributes(at: start, effectiveRange: nil)), range: whole)
        NoteMarkdown.colorTags(in: formatted, range: whole, kind: kind)
        // The picture symbols in front of images count as shown characters too.
        let caret = start + NoteMarkdown.shownOffset(cursor, in: pieces) + NoteMarkdown.imageSymbols(before: cursor, in: pieces)
        // The key typed stays a step of its own: Undo takes back the format, not the key.
        if let undo = textView.undoManager, undo.groupingLevel == 1, !undo.isUndoing, !undo.isRedoing {
            undo.endUndoGrouping()
            undo.beginUndoGrouping()
        }
        replaceAsUndoStep(NSRange(location: start, length: contentEnd - start), with: formatted, actionName: Self.spanName(span)) {
            textView.selectedRange = NSRange(location: min(caret, storage.length), length: 0)
            // Typed on, the text is without the format of the spans that end here (`***x***`: both); the marks
            // around them stay.
            var typing = caret > start ? storage.attributes(at: caret - 1, effectiveRange: nil) : textView.typingAttributes
            typing[.attachment] = nil
            typing[.noteEntryLink] = nil
            typing[.noteMarkOrder] = nil
            typing[.noteEmphasisOutside] = nil
            typing[.noteEscape] = nil
            typing[.noteEntity] = nil
            typing[.noteImageSymbol] = nil
            let spanEnd = NSMaxRange(span.content)
            var bold = (typing[.font] as? PlatformFont).map(NoteMarkdown.isBold) ?? false
            var italic = (typing[.font] as? PlatformFont).map(NoteMarkdown.isItalic) ?? false
            for ended in lineSpans where formats.union(wholeSpans).contains(ended.kind) && NSMaxRange(ended.range) <= cursor
                && NSMaxRange(ended.range) >= spanEnd {
                switch ended.kind {
                case .strong: typing[.noteStrongMark] = nil; bold = false
                case .emphasis: typing[.noteEmphasisMark] = nil; italic = false
                case .strikethrough: typing[.noteStrike] = nil; typing[.noteStrikeTag] = nil
                case .highlight: typing[.noteHighlight] = nil; typing[.noteHighlightTag] = nil
                case .underline: typing[.noteUnderline] = nil
                case .lowered: typing[.noteSubscript] = nil
                case .raised: typing[.noteSuperscript] = nil
                case .keyboard: typing[.noteKeyboard] = nil
                case .entity, .escape: break
                case .link, .entryLink, .image:
                    typing[.noteLink] = nil
                    typing[.noteLinkURL] = nil
                    typing[.underlineStyle] = nil
                default: typing[.noteCode] = nil
                }
            }
            typing[.font] = NoteMarkdown.font(kind: kind, bold: bold, italic: italic)
            typing[.foregroundColor] = NoteMarkdown.textColor(kind: kind)
            NoteMarkdown.decorate(&typing, kind: kind)
            textView.typingAttributes = typing
            typingOverride = (caret, typing)
        }
        textView.didRestyle()
    }

    /// The key just typed stays a step of Undo of its own, apart from the format it causes (one group per key).
    private func separateTypedKey() {
        if let undo = textView?.undoManager, undo.groupingLevel == 1, !undo.isUndoing, !undo.isRedoing {
            undo.endUndoGrouping()
            undo.beginUndoGrouping()
        }
    }

    private var isComposing: Bool {
        guard let textView else { return false }
        #if os(macOS)
        return textView.hasMarkedText()
        #else
        return textView.markedTextRange != nil
        #endif
    }

    /// The first character typed after four columns of whitespace (or a tab) on a plain line that opening the note reads
    /// as indented code (after an empty line, a heading, a block, code or the note's start; outside list items and
    /// footnotes: `NoteMarkdown.rawBlockLines`): the line becomes a code line at once, as opening shows it, and Return
    /// on it keeps its whitespace. One step of Undo of its own ("Insert Code Block"): Undo brings back the plain line
    /// (typing on does not make it code again). The Markdown stays as typed.
    func formatTypedIndentedCode() -> Bool {
        guard let storage, let textView, textView.selectedRange.length == 0, !isComposing else { return false }
        let location = textView.selectedRange.location
        let paragraph = paragraphRange(at: location)
        guard paragraph.length > 0, kind(of: paragraph).0 == .paragraph, continuation(of: paragraph) == nil, textStart(of: paragraph) == paragraph.location,
              storage.attribute(.noteCodeKind, at: paragraph.location, effectiveRange: nil) == nil else { return false }
        let content = contentRange(of: paragraph)
        guard location >= content.location + 2, location <= NSMaxRange(content) else { return false }
        // Quick for every other key: the line starts with whitespace and the character before the one typed is some.
        let first = string.character(at: content.location), previous = string.character(at: location - 2)
        guard first == 0x20 || first == 0x09, previous == 0x20 || previous == 0x09 else { return false }
        let typed = string.substring(with: NSRange(location: content.location, length: location - content.location))
        guard let last = typed.last, last != " ", last != "\t", typed.dropLast().allSatisfy({ $0 == " " || $0 == "\t" }),
              NoteMarkdown.leadingColumns(typed) >= 4, let line = plainLine(paragraph) else { return false }
        // Read as opening the note reads it, with the note up to this line (only for this one key: a long note's
        // Markdown is made once, as when it is written).
        let above = paragraph.location > 0
            ? NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: 0, length: paragraph.location))) : ""
        let prefix = above.isEmpty || above.hasSuffix("\n") ? above : above + "\n"
        guard NoteMarkdown.lastLineIsIndentedCode(prefix + line) else { return false }
        let piece = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: line))
        guard piece.string == line, piece.length > 0,
              piece.attribute(.noteCodeKind, at: 0, effectiveRange: nil) as? String == "indented" else { return false }
        if paragraph.length > content.length {
            piece.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: piece.length - 1, effectiveRange: nil)))
        }
        separateTypedKey()
        typingOverride = nil
        replaceAsUndoStep(paragraph, with: piece, actionName: String(localized: "Insert Code Block")) {
            textView.selectedRange = NSRange(location: location, length: 0)
            resetTypingAttributes()
        }
        textView.didRestyle()
        #if !os(macOS)
        updateCorrection()
        #endif
        return true
    }

    /// `]` closing `[!kind]` at the start of a quote's first line: the quote is a callout at once, as opening the note shows
    /// it (its icon in place of the mark, every line of the quote in the callout's color), the cursor after the icon for
    /// its title. One step of Undo of its own ("Insert Callout"); the Markdown stays as typed.
    func formatTypedCallout() -> Bool {
        guard let end = typedMarkEnd, let storage, let textView, !isComposing, textView.selectedRange == NSRange(location: end, length: 0),
              end > 0, end <= storage.length, string.character(at: end - 1) == 0x5D else { return false }
        let paragraph = paragraphRange(at: end)
        guard paragraph.length > 0, kind(of: paragraph).0 == .quote,
              storage.attribute(.noteCallout, at: paragraph.location, effectiveRange: nil) == nil else { return false }
        // Only a quote's first line is a callout's.
        if paragraph.location > 0, kind(of: paragraphRange(at: paragraph.location - 1)).0 == .quote { return false }
        let start = textStart(of: paragraph)
        let content = contentRange(of: paragraph)
        guard end > start, !hasBlock(paragraph) else { return false }
        let mark = string.substring(with: NSRange(location: start, length: end - start))
        guard let header = NoteMarkdown.calloutHeader(mark), header.raw == mark, header.title.isEmpty else { return false }
        let text = NoteMarkdown.inlineMarkdown(storage, range: NSRange(location: start, length: NSMaxRange(content) - start), kind: .quote)
        guard text.hasPrefix(mark) else { return false }
        let piece = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: "> " + text))
        guard piece.length > 0, piece.attribute(.noteCallout, at: 0, effectiveRange: nil) != nil else { return false }
        separateTypedKey()
        typingOverride = nil
        withStructuralUndo(String(localized: "Insert Callout")) {
            isAdjusting = true
            storage.beginEditing()
            if paragraph.length > content.length {
                piece.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: 0, effectiveRange: nil).filter { $0.key != .attachment }))
            }
            storage.replaceCharacters(in: paragraph, with: piece)
            // The quote's further lines are the callout's.
            var next = paragraph.location + piece.length
            while next < storage.length {
                let line = paragraphRange(at: next)
                guard kind(of: line).0 == .quote else { break }
                storage.addAttribute(.noteCalloutKind, value: header.kind, range: line)
                NoteMarkdown.colorTags(in: storage, range: contentRange(of: line), kind: .quote)
                next = NSMaxRange(line)
            }
            storage.endEditing()
            isAdjusting = false
            textView.selectedRange = NSRange(location: paragraph.location + 1, length: 0)
            resetTypingAttributes()
        }
        textView.didRestyle()
        return true
    }

    /// The second `$` of a line `$$` that closes a math block (a line `$$`, lines of text, this line; no empty line
    /// between, as opening the note reads it, `NoteMarkdown.mathBlockLines`): the block's lines are shown as its lines at
    /// once (as typed, monospaced on the tint). One step of Undo of its own ("Insert Math Block"); the Markdown stays as
    /// typed.
    func formatTypedMathBlock() -> Bool {
        guard let storage, let textView, textView.selectedRange.length == 0, !isComposing else { return false }
        let location = textView.selectedRange.location
        let paragraph = paragraphRange(at: location)
        let content = contentRange(of: paragraph)
        guard paragraph.location > 0, location == NSMaxRange(content), location > 0, string.character(at: location - 1) == 0x24,
              kind(of: paragraph).0 == .paragraph, textStart(of: paragraph) == paragraph.location, continuation(of: paragraph) == nil,
              NoteRichText.isMathFence(string.substring(with: content)) else { return false }
        // Up to its opening `$$`: lines of text, none empty, no block or code.
        var first = paragraph.location
        var opening: Int?
        var lines = 0
        while first > 0 {
            let above = paragraphRange(at: first - 1)
            let text = string.substring(with: contentRange(of: above))
            let aboveKind = kind(of: above).0
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !hasBlock(above), aboveKind != .code else { break }
            first = above.location
            lines += 1
            if aboveKind == .paragraph, textStart(of: above) == above.location, continuation(of: above) == nil, NoteRichText.isMathFence(text) {
                opening = first
                break
            }
        }
        guard let opening else { return false }
        // Read as opening the note reads it, with the note up to this line (only for this key).
        let prefix = NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(content))))
        let segments = NoteRichText.scan(prefix)
        let math = NoteMarkdown.mathBlockLines(segments)
        guard let last = segments.indices.last, math.contains(last), last - lines >= 0, math.contains(last - lines),
              case .line(let fence, false) = segments[last - lines], NoteRichText.isMathFence(fence) else { return false }
        let block = NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: opening, length: NSMaxRange(content) - opening)))
        let piece = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: block))
        guard piece.string == block, piece.length > 0 else { return false }
        // Every line of it a line of the block.
        var allMath = true
        (piece.string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: piece.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, stop in
            if range.length == 0 || piece.attribute(.noteCodeKind, at: range.location, effectiveRange: nil) as? String != "math" { allMath = false; stop.pointee = true }
        }
        guard allMath else { return false }
        if paragraph.length > content.length {
            piece.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: piece.length - 1, effectiveRange: nil)))
        }
        separateTypedKey()
        typingOverride = nil
        let caret = opening + (block as NSString).length
        replaceAsUndoStep(NSRange(location: opening, length: NSMaxRange(paragraph) - opening), with: piece,
                          actionName: String(localized: "Insert Math Block")) {
            textView.selectedRange = NSRange(location: caret, length: 0)
            resetTypingAttributes()
        }
        textView.didRestyle()
        #if !os(macOS)
        updateCorrection()
        #endif
        return true
    }

    /// A callout's icon shows the kind's name only while the line has no title of its own (as opening the note shows
    /// it): a title typed takes the name away, a title deleted brings it back. Looks only: the icon is never written.
    func refreshCalloutIcon(_ paragraph: NSRange) {
        guard let storage, let textView, paragraph.length > 0, paragraph.location < storage.length,
              storage.attribute(.noteCallout, at: paragraph.location, effectiveRange: nil) != nil,
              storage.attribute(.attachment, at: paragraph.location, effectiveRange: nil) != nil,
              let kind = storage.attribute(.noteCalloutKind, at: paragraph.location, effectiveRange: nil) as? String else { return }
        let titleIsEmpty = contentRange(of: paragraph).length <= 1
        let hasLabel = storage.attribute(.noteCalloutLabel, at: paragraph.location, effectiveRange: nil) as? Bool ?? true
        guard hasLabel != titleIsEmpty else { return }
        let icon = NSMutableAttributedString(attributedString: NoteMarkdown.calloutIcon(kind: kind, label: titleIsEmpty))
        var own = storage.attributes(at: paragraph.location, effectiveRange: nil)
        own[.attachment] = nil
        own[.noteCalloutLabel] = nil
        icon.addAttributes(own, range: NSRange(location: 0, length: icon.length))
        let selection = textView.selectedRange
        let typing = textView.typingAttributes
        isAdjusting = true
        storage.replaceCharacters(in: NSRange(location: paragraph.location, length: 1), with: icon)
        isAdjusting = false
        textView.selectedRange = selection
        textView.typingAttributes = typing
        textView.didRestyle()
    }

    /// A line of text set again as opening the note shows it with `definitions` (its reference links), or nil when it
    /// would not come back exactly. The content from the paragraph's text start to its end.
    private func shownLine(_ paragraph: NSRange, definitions: [String: String]) -> NSAttributedString? {
        guard let storage else { return nil }
        let (kind, indent) = kind(of: paragraph)
        let start = textStart(of: paragraph)
        let end = NSMaxRange(contentRange(of: paragraph))
        guard end > start, kind != .code, !hasBlock(paragraph) else { return nil }
        let line = NoteMarkdown.inlineMarkdown(storage, range: NSRange(location: start, length: end - start), kind: kind)
        let shown: NSAttributedString? = NoteInline.$referenceDefinitions.withValue(definitions) {
            guard let pieces = NoteMarkdown.inlinePieces(line), NoteInline.markdown(pieces.map(\.run)) == line else { return nil }
            return NoteMarkdown.inline(line, kind: kind)
        }
        guard let shown else { return nil }
        let formatted = NSMutableAttributedString(attributedString: shown)
        let whole = NSRange(location: 0, length: formatted.length)
        formatted.addAttributes(NoteMarkdown.paragraphAttributes(kind: kind, indent: indent), range: whole)
        formatted.addAttributes(NoteMarkdown.paragraphLevel(storage.attributes(at: start, effectiveRange: nil)), range: whole)
        NoteMarkdown.colorTags(in: formatted, range: whole, kind: kind)
        return formatted
    }

    /// A reference definition (`[label]: url`) typed, changed or taken away: the note's references to it are links now (or
    /// text again), as opening the note shows them. A label defined or taken away is one step of Undo of its own ("Add
    /// Link", "Remove Link"; Undo brings back the lines as they were shown); a changed address only changes where the
    /// links lead. The Markdown stays as typed.
    func refreshReferences() {
        guard let storage, let textView else { return }
        let old = shownDefinitions ?? [:]
        let new = shownReferenceDefinitions()
        shownDefinitions = new
        guard new != old else { return }
        var changed = Set(new.keys).symmetricDifference(old.keys)
        for (label, url) in new where old[label] != nil && old[label] != url { changed.insert(label) }
        let labelsChanged = Set(new.keys) != Set(old.keys)
        // The lines that may refer to a changed label (never the definitions' own lines).
        var lines: [(NSRange, NSAttributedString)] = []
        let text = string
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            // Any line with text: a link's text may be one letter (`[a][d]` shows "a").
            guard range.length > 0 else { return }
            // Its Markdown has a "[": shown as typed, or a link already (its brackets hidden).
            var hasLink = false
            storage.enumerateAttribute(.noteLink, in: range, options: []) { value, _, stop in
                if value != nil { hasLink = true; stop.pointee = true }
            }
            guard hasLink || text.range(of: "[", options: [], range: range).location != NSNotFound else { return }
            let paragraph = self.paragraphRange(at: range.location)
            let start = self.textStart(of: paragraph)
            let end = NSMaxRange(self.contentRange(of: paragraph))
            guard end > start else { return }
            // Its Markdown names a changed label (links keep theirs in their tail).
            let lower = NoteMarkdown.inlineMarkdown(storage, range: NSRange(location: start, length: end - start), kind: self.kind(of: paragraph).0).lowercased()
            guard changed.contains(where: { lower.contains($0) }), NoteInline.referenceDefinition(in: lower) == nil,
                  let shown = self.shownLine(paragraph, definitions: new) else { return }
            let current = storage.attributedSubstring(from: NSRange(location: start, length: end - start))
            // A label defined or taken away changes what is shown; an address changed only where its links lead.
            guard shown.string != current.string || !labelsChanged else { return }
            lines.append((NSRange(location: start, length: end - start), shown))
        }
        guard !lines.isEmpty else { return }
        let selection = textView.selectedRange
        var delta = 0
        for (range, shown) in lines where NSMaxRange(range) <= selection.location { delta += shown.length - range.length }
        let apply = {
            self.isAdjusting = true
            storage.beginEditing()
            for (range, shown) in lines.reversed() { storage.replaceCharacters(in: range, with: shown) }
            storage.endEditing()
            self.isAdjusting = false
            textView.selectedRange = NSRange(location: min(max(0, selection.location + delta), storage.length), length: 0)
            self.resetTypingAttributes()
        }
        if labelsChanged {
            separateTypedKey()
            let added = !Set(new.keys).subtracting(old.keys).isEmpty
            withStructuralUndo(added ? String(localized: "Add Link") : String(localized: "Remove Link"), apply)
        } else {
            apply()
        }
        textView.didRestyle()
    }
}

// MARK: - Platform text views

#if os(macOS)
/// NSTextView with TextKit 2; a click on a checkbox ticks it.
final class NotePlatformTextView: NSTextView {
    weak var coordinator: NoteTextCoordinator?
    var noteStorage: NSTextStorage? { textStorage }

    /// The placeholder shown over the empty editor (owned by the view around it); the coordinator shows and hides it.
    weak var placeholderView: NSView? {
        didSet { placeholderView?.isHidden = !showsPlaceholder }
    }

    /// Kept as its opposite: no stored default values here, `init(usingTextLayoutManager:)` may not set them.
    private var hidesPlaceholder = false

    var showsPlaceholder: Bool {
        get { !hidesPlaceholder }
        set {
            hidesPlaceholder = !newValue
            placeholderView?.isHidden = hidesPlaceholder
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        let inContainer = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        if let coordinator, coordinator.toggleCheckbox(near: index, at: inContainer) { return }
        if let coordinator, coordinator.tapBlock(near: index, at: inContainer) { return }
        if let coordinator, coordinator.tapEntryLink(near: index, at: inContainer) { return }
        // A link opens with ⌘-click, or a click while the text is not being edited (a click in the text being
        // edited puts the cursor there, as in any text).
        if let coordinator, event.modifierFlags.contains(.command) || window?.firstResponder !== self || !isEditable,
           coordinator.tapLink(near: index, at: inContainer) { return }
        super.mouseDown(with: event)
    }

    // Copy and Cut put the selection's Markdown on the pasteboard (as plain text, HTML and Porridge's own type,
    // `RichCopy`). Paste turns rich text into Markdown (`RichPaste`) and puts it in formatted; anything else goes in
    // as plain text, never with another app's fonts and colors. A picture on the pasteboard becomes an image of the
    // note. Paste and Match Style (⌥⇧⌘V) pastes the plain text as it is.
    override func copy(_ sender: Any?) {
        guard let markdown = coordinator?.selectedMarkdown() else { return super.copy(sender) }
        RichCopy.write(markdown)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, coordinator?.selectedMarkdown() != nil else { return super.cut(sender) }
        copy(sender)
        delete(sender)
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        // An address pasted over a selection makes the selection a link to it.
        if let coordinator, let string = board.string(forType: .string), coordinator.pasteLinkOverSelection(string) { return }
        if let coordinator, board.string(forType: .string) == nil, coordinator.controller.canInsertImages,
           board.availableType(from: [.fileURL]) == nil,
           let data = board.data(forType: .png) ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            coordinator.controller.insertImage(data: data, fileExtension: "png", name: "Pasted Image")
            return
        }
        if let coordinator, let markdown = RichPaste.markdown(for: RichPaste.contents(of: board)),
           coordinator.pasteMarkdown(markdown, always: true) {
            return
        }
        if board.string(forType: .string) != nil { return pasteAsPlainText(sender) }
        super.paste(sender)
    }

    func endEditing() {
        window?.makeFirstResponder(nil)
    }

    // Files and pictures dragged onto the note don't go into its text: they go to the nearest view around it that
    // takes files (on the Mac the window's import). Text and links dragged in are still put where they are dropped.
    private func fileDropTarget(_ sender: NSDraggingInfo) -> NSDraggingDestination? {
        guard sender.draggingPasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil else { return nil }
        var view = superview
        while let current = view {
            if current.registeredDraggedTypes.contains(.fileURL) { return current }
            view = current.superview
        }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let target = fileDropTarget(sender) { return target.draggingEntered?(sender) ?? [] }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let target = fileDropTarget(sender) { return target.draggingUpdated?(sender) ?? [] }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender, let target = fileDropTarget(sender) { target.draggingExited?(sender); return }
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let target = fileDropTarget(sender) { return target.prepareForDragOperation?(sender) ?? false }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let target = fileDropTarget(sender) { return target.performDragOperation?(sender) ?? false }
        return super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, fileDropTarget(sender) != nil { return }
        super.concludeDragOperation(sender)
    }

    func didRestyle() {
        needsDisplay = true
    }

    /// Underline (⌘U, the Font panel): `<u>…</u>` in the Markdown, not a font attribute.
    override func underline(_ sender: Any?) {
        guard let coordinator, isEditable else { return }
        coordinator.perform(.toggleInline("<u>"))
    }

    /// Shift-Return in a list item: a line of the item without a mark (`insertLineInItem`).
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if (event.keyCode == 36 || event.keyCode == 76), flags == .shift, !hasMarkedText(), isEditable,
           let coordinator, coordinator.insertLineInItem() {
            return
        }
        super.keyDown(with: event)
    }
}

/// The text view fills the visible height (a click below the last line still lands in the editor);
/// the scroller only shows once the text is taller than that.
final class NoteScrollView: NSScrollView {
    override func layout() {
        super.layout()
        if let textView = documentView as? NSTextView {
            textView.minSize = NSSize(width: 0, height: contentSize.height)
        }
    }
}

extension NoteTextCoordinator: NSTextViewDelegate {
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        shouldChange(in: range, replacement: replacementString ?? "")
    }

    func textDidChange(_ notification: Notification) {
        didChange()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        selectionChanged()
    }

    func textDidBeginEditing(_ notification: Notification) {
        controller.isEditing = true
    }

    func textDidEndEditing(_ notification: Notification) {
        controller.isEditing = false
        flush()
    }

    /// No spelling marks in code (a code block's lines, inline code, math); the rest of the text keeps them.
    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range affectedCharRange: NSRange) -> Int {
        value != 0 && isCode(affectedCharRange) ? 0 : value
    }

    /// Nor corrections or replacements in code: what the checker found there is dropped.
    func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types checkingTypes: NSTextCheckingTypes,
                  options: [NSSpellChecker.OptionKey: Any] = [:], results: [NSTextCheckingResult],
                  orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        results.filter { !isCode($0.range) }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if handleLinkSearchCommand(selector) { return true }
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc: the editor's owner may end editing with it (the summary edited in place drops its changes).
            guard let cancel = controller.onCancel else { return false }
            cancel()
            return true
        case #selector(NSResponder.insertTab(_:)):
            let (kind, _) = kind(of: paragraphRange(at: textView.selectedRange.location))
            guard kind.isList else { return false }
            perform(.shift(deeper: true))
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            let (kind, _) = kind(of: paragraphRange(at: textView.selectedRange.location))
            guard kind.isList else { return false }
            perform(.shift(deeper: false))
            return true
        default:
            return false
        }
    }
}

#else
/// UITextView with TextKit 2; a tap on a checkbox ticks it.
final class NotePlatformTextView: UITextView {
    weak var coordinator: NoteTextCoordinator?
    var noteStorage: NSTextStorage? { textStorage }

    // No stored default values in this class: `init(usingTextLayoutManager:)` is a factory of UIKit's that does not
    // run Swift's property initializers, so their storage stays zero (nil, false).

    /// Shown over the empty editor, where the first line starts.
    var placeholder: String? {
        didSet { updatePlaceholder() }
    }

    /// Kept as its opposite, so that zero means "shown".
    private var hidesPlaceholder = false

    /// Set by the coordinator whenever the text changes (see `NoteTextCoordinator.updateEmpty`).
    var showsPlaceholder: Bool {
        get { !hidesPlaceholder }
        set {
            guard newValue == hidesPlaceholder else { return }
            hidesPlaceholder = !newValue
            updatePlaceholder()
        }
    }

    private(set) var placeholderLabel: UILabel?

    /// The placeholder is no element of its own (VoiceOver would find it over the text); like a text field's, it is
    /// the empty editor's value instead, read and found (UI tests) only while it shows.
    override var accessibilityValue: String? {
        get { isShowingPlaceholder ? placeholder : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }

    /// The placeholder is on screen.
    var isShowingPlaceholder: Bool {
        guard let placeholderLabel else { return false }
        return !placeholderLabel.isHidden && placeholderLabel.superview === self
    }

    private func updatePlaceholder() {
        let visible = showsPlaceholder && !(placeholder ?? "").isEmpty
        if visible, placeholderLabel == nil {
            let label = UILabel()
            label.textColor = .tertiaryLabel
            label.font = NoteMarkdown.baseFont(kind: .paragraph)
            label.numberOfLines = 0
            label.isUserInteractionEnabled = false
            label.isAccessibilityElement = false
            addSubview(label)
            placeholderLabel = label
        }
        placeholderLabel?.text = placeholder
        placeholderLabel?.isHidden = !visible
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let placeholderLabel, !placeholderLabel.isHidden else { return }
        let x = textContainerInset.left + textContainer.lineFragmentPadding
        let width = placeholderWidth(in: bounds.width)
        let height = placeholderLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        placeholderLabel.frame = CGRect(x: x, y: textContainerInset.top, width: width, height: height)
    }

    /// The height the empty editor needs at this width so its placeholder is not cut or covered: the placeholder's
    /// lines (two or more at the largest text sizes) and the insets around them; 0 while no placeholder shows. A
    /// view that grows with its text (`NoteTextView.sizeThatFits`) is at least this tall, so what follows it (a
    /// to-do's "Add Subtask") stands under the whole placeholder.
    func placeholderFittingHeight(forWidth width: CGFloat) -> CGFloat {
        guard let placeholderLabel, !placeholderLabel.isHidden else { return 0 }
        let height = placeholderLabel.sizeThatFits(CGSize(width: placeholderWidth(in: width), height: .greatestFiniteMagnitude)).height
        return ceil(height) + textContainerInset.top + textContainerInset.bottom
    }

    private func placeholderWidth(in width: CGFloat) -> CGFloat {
        max(0, width - textContainerInset.left - textContainerInset.right - 2 * textContainer.lineFragmentPadding)
    }

    func endEditing() {
        resignFirstResponder()
    }

    func didRestyle() {
        setNeedsDisplay()
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        guard let position = closestPosition(to: point) else { return }
        let index = offset(from: beginningOfDocument, to: position)
        let inContainer = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        if coordinator?.toggleCheckbox(near: index, at: inContainer) == true { return }
        if coordinator?.tapBlock(near: index, at: inContainer) == true { return }
        if coordinator?.tapEntryLink(near: index, at: inContainer) == true {
            // A tap on a link opens its entry; it does not start typing here.
            DispatchQueue.main.async { [weak self] in _ = self?.resignFirstResponder() }
            return
        }
        // A link opens with a tap while the text is not being edited; while it is, a tap puts the cursor there (the
        // menu over the cursor has Open Link).
        if let coordinator, !(isEditable && coordinator.touchBeganWhileEditing), coordinator.tapLink(near: index, at: inContainer) {
            DispatchQueue.main.async { [weak self] in _ = self?.resignFirstResponder() }
        }
    }

    // Copy and Cut put the selection's Markdown on the pasteboard (as plain text, HTML and Porridge's own type,
    // `RichCopy`). Paste turns rich text into Markdown (`RichPaste`) and puts it in formatted; anything else goes in
    // as plain text. A picture on the pasteboard becomes an image of the note.
    override func copy(_ sender: Any?) {
        guard let markdown = coordinator?.selectedMarkdown() else { return super.copy(sender) }
        RichCopy.write(markdown)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, let markdown = coordinator?.selectedMarkdown() else { return super.cut(sender) }
        RichCopy.write(markdown)
        deleteBackward()
    }

    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        // An address pasted over a selection makes the selection a link to it.
        if let coordinator, selectedRange.length > 0, board.hasStrings, let string = board.string,
           coordinator.pasteLinkOverSelection(string) { return }
        if let coordinator, !board.hasStrings, board.hasImages, coordinator.controller.canInsertImages,
           let data = board.image?.pngData() {
            coordinator.controller.insertImage(data: data, fileExtension: "png", name: "Pasted Image")
            return
        }
        if let coordinator, let markdown = RichPaste.markdown(for: RichPaste.contents(of: board)),
           coordinator.pasteMarkdown(markdown, always: true) {
            return
        }
        super.paste(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, UIPasteboard.general.hasImages, coordinator?.controller.canInsertImages == true {
            return true
        }
        if action == #selector(performNoteKeyCommand(_:)) { return isEditable && coordinator != nil }
        return super.canPerformAction(action, withSender: sender)
    }

    // The editor's shortcuts with a hardware keyboard (`NoteKeyCommands`): the text view's own, so they work while it
    // is being edited, whether the editor bar shows or not, and the iPad lists them with their titles (hold ⌘).
    override var keyCommands: [UIKeyCommand]? {
        guard isEditable, coordinator != nil else { return super.keyCommands }
        return (super.keyCommands ?? []) + NoteKeyCommands.commands
    }

    /// ⌘U and the system's Underline: `<u>…</u>` in the Markdown, not a font attribute.
    override func toggleUnderline(_ sender: Any?) {
        guard let coordinator, isEditable else { return }
        coordinator.perform(.toggleInline("<u>"))
    }

    @objc func performNoteKeyCommand(_ sender: UIKeyCommand) {
        guard let coordinator, isEditable,
              let item = NoteKeyCommands.items.first(where: { $0.input == sender.input && $0.modifiers == sender.modifierFlags }) else { return }
        coordinator.performKeyCommand(item.action)
    }
}

/// The editor's keyboard shortcuts on iPhone and iPad (a hardware keyboard), as on the Mac's Format menu. None of the
/// app's own: ⌘1–⌘6 (places), ⌘F, ⌘K (Search or Ask), ⌘N, ⇧⌘N, ⌘R, ⌘, stay theirs.
enum NoteKeyCommands {
    enum Action: Equatable {
        case kind(NoteBlock.Kind)
        case shift(deeper: Bool)
        /// Tab and ⇧Tab: indent or outdent a list item; elsewhere a tab is typed (code) or nothing happens.
        case tab(deeper: Bool)
        case inline(String)
        case moveLine(up: Bool)
        case link
        /// Shift-Return: a line of the list item without a mark; elsewhere a new line.
        case lineInItem
    }

    struct Item {
        let title: String
        let input: String
        let modifiers: UIKeyModifierFlags
        let action: Action
    }

    static let items: [Item] = {
        let option: UIKeyModifierFlags = [.command, .alternate]
        let shift: UIKeyModifierFlags = [.command, .shift]
        return [
            Item(title: String(localized: "Indent"), input: "\t", modifiers: [], action: .tab(deeper: true)),
            Item(title: String(localized: "Outdent"), input: "\t", modifiers: .shift, action: .tab(deeper: false)),
            Item(title: String(localized: "Indent"), input: "]", modifiers: .command, action: .shift(deeper: true)),
            Item(title: String(localized: "Outdent"), input: "[", modifiers: .command, action: .shift(deeper: false)),
            Item(title: String(localized: "Body"), input: "0", modifiers: option, action: .kind(.paragraph)),
            Item(title: String(localized: "style.title", defaultValue: "Title", comment: "Text style: the largest heading; not the title of an entry"), input: "1", modifiers: option, action: .kind(.heading(1))),
            Item(title: String(localized: "Heading"), input: "2", modifiers: option, action: .kind(.heading(2))),
            Item(title: String(localized: "Subheading"), input: "3", modifiers: option, action: .kind(.heading(3))),
            Item(title: String(localized: "Heading 4"), input: "4", modifiers: option, action: .kind(.heading(4))),
            Item(title: String(localized: "Heading 5"), input: "5", modifiers: option, action: .kind(.heading(5))),
            Item(title: String(localized: "Heading 6"), input: "6", modifiers: option, action: .kind(.heading(6))),
            Item(title: String(localized: "Numbered List"), input: "7", modifiers: shift, action: .kind(.numbered)),
            Item(title: String(localized: "Bulleted List"), input: "8", modifiers: shift, action: .kind(.bullet)),
            Item(title: String(localized: "Checklist"), input: "l", modifiers: shift, action: .kind(.checklist(checked: false))),
            Item(title: String(localized: "Quote"), input: "'", modifiers: shift, action: .kind(.quote)),
            Item(title: String(localized: "Move Line Up"), input: UIKeyCommand.inputUpArrow, modifiers: option, action: .moveLine(up: true)),
            Item(title: String(localized: "Move Line Down"), input: UIKeyCommand.inputDownArrow, modifiers: option, action: .moveLine(up: false)),
            Item(title: String(localized: "Bold"), input: "b", modifiers: .command, action: .inline("**")),
            Item(title: String(localized: "Italic"), input: "i", modifiers: .command, action: .inline("*")),
            Item(title: String(localized: "Underline"), input: "u", modifiers: .command, action: .inline("<u>")),
            Item(title: String(localized: "Strikethrough"), input: "x", modifiers: shift, action: .inline("~~")),
            Item(title: String(localized: "Highlight"), input: "h", modifiers: shift, action: .inline("==")),
            Item(title: String(localized: "Code"), input: "c", modifiers: option, action: .inline("`")),
            Item(title: String(localized: "Add Link"), input: "k", modifiers: option, action: .link),
            Item(title: String(localized: "New Line in Item"), input: "\r", modifiers: .shift, action: .lineInItem),
        ]
    }()

    @MainActor static let commands: [UIKeyCommand] = items.map { item in
        let command = UIKeyCommand(title: item.title, action: #selector(NotePlatformTextView.performNoteKeyCommand(_:)),
                                   input: item.input, modifierFlags: item.modifiers)
        command.discoverabilityTitle = item.title
        // Tab and the arrows would otherwise be the text's own keys.
        command.wantsPriorityOverSystemBehavior = true
        return command
    }
}

extension NoteTextCoordinator {
    /// A shortcut of `NoteKeyCommands`.
    func performKeyCommand(_ action: NoteKeyCommands.Action) {
        guard let textView else { return }
        switch action {
        case .kind(let kind): perform(.setKind(kind))
        case .shift(let deeper): perform(.shift(deeper: deeper))
        case .tab(let deeper):
            if kind(of: paragraphRange(at: textView.selectedRange.location)).0.isList {
                perform(.shift(deeper: deeper))
            } else if deeper {
                // As the key types it: a tab in code, nothing in other text (`applyRules`).
                textView.insertText("\t")
            }
        case .inline(let mark): perform(.toggleInline(mark))
        case .moveLine(let up): perform(.moveLine(up: up))
        case .link: controller.beginLink()
        case .lineInItem: perform(.lineInItem)
        }
    }
}

extension NoteTextCoordinator: UITextViewDelegate, UIGestureRecognizerDelegate {
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        shouldChange(in: range, replacement: text)
    }

    func textViewDidChange(_ textView: UITextView) {
        didChange()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        selectionChanged()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        controller.isEditing = true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        controller.isEditing = false
        flush()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    /// Whether the text was being edited when the touch began (a tap that starts editing does not count).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchBeganWhileEditing = textView?.isFirstResponder == true
        return true
    }
}
#endif