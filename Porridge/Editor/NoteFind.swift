import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Find and Replace in the open note: iPhone and iPad through the text view's find interaction (⋯ › Find in Note,
/// Entry › Find in Note ⌥⌘F), the Mac through its find bar (⌘F). Matches are found in the text as shown: the marks
/// the editor hides (`**`, `~~`, `==`, backticks, a link's `](url)`) are attributes, not text, so they are neither
/// found nor changed. A replacement takes the formatting of the first letter it replaces (bold stays bold, a link's
/// text stays its link with its address) and never reaches into a list's mark, a checkbox, an image or table, a
/// code fence or over a line's end. Replace and Replace All are one step of Undo each and are written to the note
/// at once; a note that cannot be edited is only searched.
extension NoteTextCoordinator {
    /// Whether found text at `range` may be replaced: inside one line's text, not in its mark or in a block.
    func canReplaceFound(_ range: NSRange) -> Bool {
        guard let textView, textView.isEditable, let storage, range.location >= 0, range.length > 0,
              range.location + range.length <= storage.length else { return false }
        let found = string.substring(with: range)
        if found.contains(where: { $0.isNewline }) || found.contains("\u{FFFC}") { return false }
        var attached = false
        storage.enumerateAttribute(.attachment, in: range, options: []) { value, _, stop in
            if value != nil { attached = true; stop.pointee = true }
        }
        if attached { return false }
        let paragraph = paragraphRange(at: range.location)
        let content = contentRange(of: paragraph)
        guard range.location >= textStart(of: paragraph), range.location + range.length <= content.location + content.length else { return false }
        if hasBlock(paragraph) { return false }
        // A code block's fence (and its language) holds the block together.
        if kind(of: paragraph).0 == .code, NoteRichText.isFence(string.substring(with: content)) { return false }
        return true
    }

    /// Puts `replacement` in place of the found `ranges` that may be replaced (`canReplaceFound`), as one step of Undo
    /// named `actionName`, and writes the note. The text is then shown as the stored Markdown reads (tags, links).
    /// Returns how many were replaced.
    @discardableResult
    func replaceFound(_ ranges: [NSRange], with replacement: String, actionName: String) -> Int {
        guard let textView, let storage, !isAdjusting, !isReplayingUndo else { return 0 }
        var valid: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) where canReplaceFound(range) {
            // Overlapping matches ("aa" in "aaa"): the first one wins.
            if let last = valid.last, range.location < last.location + last.length { continue }
            valid.append(range)
        }
        guard let first = valid.first else { return 0 }
        flush()
        let before = NoteMarkdown.markdown(from: storage)
        withStructuralUndo(actionName) {
            isAdjusting = true
            storage.beginEditing()
            for range in valid.reversed() {
                // The formatting of the first letter replaced: bold, a link (its address stays as written), a list's text.
                let attributes = storage.attributes(at: range.location, effectiveRange: nil)
                storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: attributes))
            }
            storage.endEditing()
            isAdjusting = false
            let markdown = NoteMarkdown.markdown(from: storage)
            guard markdown != before else { return }
            load(markdown, keepUndo: true)
            let length = (replacement as NSString).length
            let selection = NSRange(location: min(first.location, storage.length), length: min(length, max(0, storage.length - first.location)))
            #if os(macOS)
            textView.setSelectedRange(selection)
            #else
            textView.selectedRange = selection
            #endif
            resetTypingAttributes()
            textView.didRestyle()
            if text.wrappedValue != markdown { text.wrappedValue = markdown }
        }
        return valid.count
    }

    /// Where `query` stands in the text as shown, by the find options (case, diacritics; whole words or word starts).
    func foundRanges(of query: String, options: NSString.CompareOptions, wholeWords: Bool = false, wordStarts: Bool = false) -> [NSRange] {
        Self.foundRanges(of: query, in: string, options: options, wholeWords: wholeWords, wordStarts: wordStarts)
    }

    nonisolated static func foundRanges(of query: String, in text: NSString, options: NSString.CompareOptions,
                                        wholeWords: Bool = false, wordStarts: Bool = false) -> [NSRange] {
        guard !query.isEmpty, text.length > 0 else { return [] }
        func isWordCharacter(at index: Int) -> Bool {
            guard index >= 0, index < text.length, let scalar = UnicodeScalar(text.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
        }
        var result: [NSRange] = []
        var location = 0
        while location < text.length {
            let found = text.range(of: query, options: options, range: NSRange(location: location, length: text.length - location))
            guard found.location != NSNotFound, found.length > 0 else { break }
            let startsWord = !isWordCharacter(at: found.location - 1)
            let endsWord = !isWordCharacter(at: found.location + found.length)
            if (!wholeWords && !wordStarts) || (wholeWords && startsWord && endsWord) || (wordStarts && !wholeWords && startsWord) {
                result.append(found)
            }
            location = found.location + found.length
        }
        return result
    }

    /// Find in Note: the find bar of the text view (only searching where the note cannot be edited). Started only by
    /// the user; opening a note never shows it.
    func findInNote() {
        guard let textView else { return }
        #if os(macOS)
        textView.window?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
        #else
        textView.findInteraction?.presentFindNavigator(showingReplace: false)
        #endif
    }

    /// Closes the find bar where it is open (iPhone and iPad; the Mac's stays with its text view).
    func endFind() {
        #if os(iOS)
        if textView?.findInteraction?.isFindNavigatorVisible == true { textView?.findInteraction?.dismissFindNavigator() }
        #endif
    }
}

#if os(macOS)
extension NoteTextCoordinator {
    /// Every change of the Mac's text view passes here (it replaces `textView(_:shouldChangeTextIn:replacementString:)`
    /// while it exists). One range goes to the editing rules as before; several at once are the find bar's Replace
    /// All: replaced by `replaceFound` (marks and blocks left out, one step of Undo "Replace All", written at once).
    @objc(textView:shouldChangeTextInRanges:replacementStrings:)
    func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ranges = affectedRanges.map(\.rangeValue)
        let strings = replacementStrings ?? []
        if ranges.count <= 1 {
            let range = ranges.first ?? textView.selectedRange()
            let replacement = strings.first ?? ""
            // The find bar's Replace on a list's mark ("1." of a numbered item): the mark is no text to replace.
            if !isAdjusting, !isReplayingUndo, range.length > 0, !replacement.isEmpty, liesInMark(range) { return false }
            return shouldChange(in: range, replacement: replacement)
        }
        if !isAdjusting, !isReplayingUndo, textView.isEditable, let first = strings.first, strings.count == ranges.count,
           strings.allSatisfy({ $0 == first }) {
            replaceFound(ranges, with: first, actionName: String(localized: "Replace All"))
            return false
        }
        // Several different pieces at once (not the find bar): as one change over all of them, as the text view asks
        // without this method.
        let sorted = zip(ranges, strings + Array(repeating: "", count: max(0, ranges.count - strings.count))).sorted { $0.0.location < $1.0.location }
        guard let start = sorted.first?.0.location, let last = sorted.last?.0 else { return true }
        var joined = ""
        var position = start
        for (range, piece) in sorted {
            if range.location > position { joined += string.substring(with: NSRange(location: position, length: range.location - position)) }
            joined += piece
            position = max(position, range.location + range.length)
        }
        return shouldChange(in: NSRange(location: start, length: last.location + last.length - start), replacement: joined)
    }

    /// The range lies wholly in a list item's mark or checkbox.
    private func liesInMark(_ range: NSRange) -> Bool {
        let paragraph = paragraphRange(at: range.location)
        return range.location + range.length <= textStart(of: paragraph) && textStart(of: paragraph) > paragraph.location
    }
}
#else
extension NotePlatformTextView {
    // The find interaction's Replace and Replace All go through the editor (`replaceFound`) instead of the text view's
    // own replacing, which would put the typing attributes in place of a link's or a bold word's. The find session
    // asks the text view by these selectors of `UITextSearching` (UIKit's Swift names for them cannot be overridden).
    @objc(supportsTextReplacement)
    var noteSupportsTextReplacement: Bool {
        isEditable && coordinator != nil
    }

    @objc(shouldReplaceFoundTextInRange:inDocument:withText:)
    func noteShouldReplaceFoundText(in range: UITextRange, document: Any?, withText replacementText: String) -> Bool {
        guard let coordinator, let found = nsRange(of: range) else { return false }
        return coordinator.canReplaceFound(found)
    }

    @objc(replaceFoundTextInRange:inDocument:withText:)
    func noteReplaceFoundText(in range: UITextRange, document: Any?, withText replacementText: String) {
        guard let coordinator, let found = nsRange(of: range) else { return }
        coordinator.replaceFound([found], with: replacementText, actionName: String(localized: "Replace"))
    }

    @objc(replaceAllOccurrencesOfQueryString:usingOptions:withText:)
    func noteReplaceAll(queryString: String, options: UITextSearchOptions, withText replacementText: String) {
        guard let coordinator else { return }
        let ranges = coordinator.foundRanges(of: queryString, options: options.stringCompareOptions,
                                             wholeWords: options.wordMatchMethod == .fullWord,
                                             wordStarts: options.wordMatchMethod == .startsWith)
        coordinator.replaceFound(ranges, with: replacementText, actionName: String(localized: "Replace All"))
    }

    /// ⌘F stays the app's Search or Ask and ⌥⌘F its Find in Note (the Entry menu, also while the note is not being
    /// edited): the text view does not take the system's Find and Find and Replace for itself. Find Next and Find
    /// Previous (⌘G, ⇧⌘G) are its own while the find bar is open.
    override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
        if action == #selector(UIResponder.find(_:)) || action == #selector(UIResponder.findAndReplace(_:)) {
            return next?.target(forAction: action, withSender: sender)
        }
        return super.target(forAction: action, withSender: sender)
    }

    private func nsRange(of range: UITextRange) -> NSRange? {
        let start = offset(from: beginningOfDocument, to: range.start)
        let length = offset(from: range.start, to: range.end)
        guard start >= 0, length >= 0 else { return nil }
        return NSRange(location: start, length: length)
    }
}
#endif
