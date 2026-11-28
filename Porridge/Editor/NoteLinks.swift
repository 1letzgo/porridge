import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Links in the editor: which addresses open (and how), what an address typed or pasted becomes.
enum NoteLinks {
    /// The schemes a tap or click opens; any other is never handed to the system.
    static let openableSchemes: Set<String> = ["http", "https", "mailto", "tel", "porridge"]

    /// An `http://` or `https://` address (an image with one is shown as a link to it, never loaded).
    static func isWebAddress(_ address: String) -> Bool {
        let lower = address.lowercased()
        return (lower.hasPrefix("https://") && lower.count > 8) || (lower.hasPrefix("http://") && lower.count > 7)
    }

    /// The URL a link's address opens, or nil (another scheme, no address). `www.` gets `https://`, an e-mail
    /// address without a scheme `mailto:`; spaces and other characters a URL cannot hold are percent-encoded.
    static func openableURL(_ address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased().hasPrefix("www.") {
            text = "https://" + text
        } else if scheme(of: text) == nil, isEmailAddress(text) {
            text = "mailto:" + text
        }
        guard let scheme = scheme(of: text), openableSchemes.contains(scheme.lowercased()) else { return nil }
        if let url = URL(string: text) { return url }
        let allowed = CharacterSet.urlQueryAllowed.union(.urlPathAllowed).union(CharacterSet(charactersIn: "#%"))
        return text.addingPercentEncoding(withAllowedCharacters: allowed).flatMap(URL.init(string:))
    }

    /// What is typed into a link's address field, as stored: trimmed; without a scheme `https://` in front (an
    /// e-mail address `mailto:`). Empty stays empty.
    static func normalized(_ input: String) -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if scheme(of: text) != nil { return text }
        if isEmailAddress(text) { return "mailto:" + text }
        return "https://" + text
    }

    /// The address in a pasted text that is nothing but an address (`https://…`, `http://…`, `mailto:…`, `www.…`),
    /// as a link stores it; nil for any other text.
    static func pastedAddress(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("www."), trimmed.count > 4 { return "https://" + trimmed }
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:"),
              let url = URL(string: trimmed), url.scheme != nil else { return nil }
        if lower.hasPrefix("mailto:") { return trimmed.count > 7 ? trimmed : nil }
        return url.host?.isEmpty == false ? trimmed : nil
    }

    /// The scheme of an address (`https` of `https://…`), nil when it has none (`example.com/a:b` has none).
    static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = text[..<colon]
        guard let first = scheme.first, first.isASCII, first.isLetter, scheme.count >= 2, scheme.count <= 32,
              scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else { return nil }
        if openableSchemes.contains(scheme.lowercased()) { return String(scheme) }
        // "localhost:8080" and "example.com:443/x" are hosts with a port, not schemes.
        let rest = text[text.index(after: colon)...]
        let port = rest.prefix(while: \.isNumber)
        if !port.isEmpty, port.count == rest.count || rest.dropFirst(port.count).first == "/" { return nil }
        return String(scheme)
    }

    private static func isEmailAddress(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains("/") && !text.contains(where: \.isWhitespace)
    }

    /// Opens a URL with the system (the browser, Mail, the phone; `porridge://` comes back to the app). Tests put
    /// their own in.
    @MainActor static var open: (URL) -> Void = { url in
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// Puts an address on the pasteboard (Copy Link).
    @MainActor static var copy: (String) -> Void = { address in
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
        #else
        UIPasteboard.general.string = address
        #endif
    }
}

/// A link at the cursor: where its text is and where it points.
struct CursorLink: Equatable {
    var range: NSRange
    var url: String
    /// A `[text](url)` link (its address can be edited and it can be removed); false: an autolink or bare address.
    var isOwn: Bool
}

/// A link to add or edit (`LinkEditorView`): the text and address it starts with, and the text of the note it is for.
struct LinkEditRequest: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var url: String
    /// The text the link is put on or replaces (an empty one at the cursor).
    var range: NSRange
    /// What stood there when it was asked for; a different text there (changed meanwhile) takes no link.
    var original: String
    /// Edit Link… of a `[text](url)` link (else Add Link…).
    var isEdit: Bool
}

extension NoteTextCoordinator {
    /// The link the character at `location` is part of, if any.
    func link(at location: Int) -> CursorLink? {
        guard let storage, location >= 0, location < storage.length,
              let url = storage.attribute(.noteLinkURL, at: location, effectiveRange: nil) as? String else { return nil }
        let content = contentRange(of: paragraphRange(at: location))
        var range = NSRange()
        if storage.attribute(.noteLink, at: location, longestEffectiveRange: &range, in: content) != nil {
            return CursorLink(range: range, url: url, isOwn: true)
        }
        _ = storage.attribute(.noteLinkURL, at: location, longestEffectiveRange: &range, in: content)
        return CursorLink(range: range, url: url, isOwn: false)
    }

    /// The link at the cursor (before or after it) or holding the whole selection.
    func cursorLink() -> CursorLink? {
        guard let textView else { return nil }
        let selection = textView.selectedRange
        if selection.length > 0 {
            guard let link = link(at: selection.location), NSMaxRange(selection) <= NSMaxRange(link.range) else { return nil }
            return link
        }
        return link(at: selection.location) ?? link(at: selection.location - 1)
    }

    /// The text takes the keyboard again where its cursor was (after the link sheet).
    func refocus() {
        guard let textView, textView.isEditable else { return }
        let selection = textView.selectedRange
        #if os(macOS)
        textView.window?.makeFirstResponder(textView)
        #else
        textView.becomeFirstResponder()
        #endif
        textView.selectedRange = selection
    }

    /// The editor bar and the menus follow the link at the cursor.
    func updateCursorLink() {
        controller.updateCursorLink(cursorLink())
    }

    /// A tap or click on a link opens it (`NoteLinks.openableURL`: other schemes open nothing). `index` and `point` as
    /// for `toggleCheckbox`. False when there is no link there (the tap goes on as usual).
    func tapLink(near index: Int, at point: CGPoint) -> Bool {
        guard let storage else { return false }
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            // A footnote's reference goes to its definition, the definition's mark back to the reference.
            if let footnote = storage.attribute(.noteFootnote, at: candidate, effectiveRange: nil) as? String {
                if let box = frame(ofCharacterAt: candidate), !box.insetBy(dx: -3, dy: -3).contains(point) { continue }
                return jumpToFootnote(from: footnote)
            }
            guard let address = storage.attribute(.noteLinkURL, at: candidate, effectiveRange: nil) as? String else { continue }
            if let box = frame(ofCharacterAt: candidate), !box.insetBy(dx: -2, dy: -2).contains(point) { continue }
            guard let url = NoteLinks.openableURL(address) else { return false }
            controller.updateLinkSearch(nil)
            NoteLinks.open(url)
            return true
        }
        return false
    }

    /// Where a footnote's reference ("ref:<label>", `.noteFootnote`) or definition ("def:<label>") leads: the other one
    /// (the first reference of a label). Nil when there is none.
    func footnoteTarget(from value: String) -> NSRange? {
        guard let storage else { return nil }
        let wanted = value.hasPrefix("ref:") ? "def:" + value.dropFirst(4) : "ref:" + value.dropFirst(4)
        var found: NSRange?
        storage.enumerateAttribute(.noteFootnote, in: NSRange(location: 0, length: storage.length), options: []) { attribute, range, stop in
            if attribute as? String == wanted { found = range; stop.pointee = true }
        }
        return found
    }

    /// Goes from a footnote's reference to its definition or back: the cursor after it, scrolled to. Never changes the
    /// note. False when the other one is not in the note.
    @discardableResult
    func jumpToFootnote(from value: String) -> Bool {
        guard let textView, let target = footnoteTarget(from: value) else { return false }
        let caret = NSRange(location: NSMaxRange(target), length: 0)
        #if os(macOS)
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(target)
        textView.showFindIndicator(for: target)
        #else
        textView.selectedRange = caret
        textView.scrollRangeToVisible(target)
        #endif
        return true
    }

    /// Open Link of the menus: the link at the cursor.
    func openLinkAtCursor() {
        guard let link = cursorLink(), let url = NoteLinks.openableURL(link.url) else { return }
        NoteLinks.open(url)
    }

    /// Copy Link of the menus: the address of the link at the cursor (as the link opens it).
    func copyLinkAtCursor() {
        guard let link = cursorLink() else { return }
        NoteLinks.copy(NoteLinks.openableURL(link.url)?.absoluteString ?? link.url)
    }

    /// What Add Link… or Edit Link… starts with: the link at the cursor (its text and address), else the selection
    /// (an address selected is the address too), else an empty link at the cursor. Nil where no link can go: code, a
    /// table, image or divider, a selection over several lines or a link to an entry.
    func linkRequest() -> LinkEditRequest? {
        guard let storage, let textView, textView.isEditable else { return nil }
        if let link = cursorLink() {
            let text = string.substring(with: link.range)
            return LinkEditRequest(text: text, url: link.url, range: link.range, original: text, isEdit: link.isOwn)
        }
        var range = textView.selectedRange
        range.location = min(range.location, storage.length)
        range.length = min(range.length, storage.length - range.location)
        let paragraph = paragraphRange(at: range.location)
        let content = contentRange(of: paragraph)
        guard kind(of: paragraph).0 != .code, !hasBlock(paragraph) else { return nil }
        if range.location < textStart(of: paragraph) { range = NSRange(location: textStart(of: paragraph), length: 0) }
        guard NSMaxRange(range) <= NSMaxRange(content), !hasEntryLink(range) else { return nil }
        let text = string.substring(with: range)
        return LinkEditRequest(text: text, url: NoteLinks.pastedAddress(text) ?? "", range: range, original: text, isEdit: false)
    }

    /// The link of the sheet put in (one step of Undo): the text at `request.range` becomes `text` (unchanged: its
    /// bold, italic and the rest stay), linked to `url` (`NoteLinks.normalized`). An empty address removes an edited
    /// link and adds none. Returns false when the text there changed meanwhile.
    @discardableResult
    func applyLink(_ request: LinkEditRequest, text newText: String, url input: String) -> Bool {
        guard let storage, let textView, textView.isEditable, NSMaxRange(request.range) <= storage.length,
              string.substring(with: request.range) == request.original else { return false }
        let url = NoteLinks.normalized(input)
        if url.isEmpty {
            if request.isEdit { removeLink(in: request.range) }
            return true
        }
        let typed = newText.trimmingCharacters(in: .newlines)
        // Without a text: the original one, else the address (an e-mail address or a phone number without its scheme).
        var bare = url
        for scheme in ["mailto:", "tel:"] where url.lowercased().hasPrefix(scheme) { bare = String(url.dropFirst(scheme.count)) }
        let text = typed.isEmpty ? (request.original.isEmpty ? bare : request.original) : typed
        let paragraph = paragraphRange(at: request.range.location)
        let (kind, _) = kind(of: paragraph)
        // The address as written: kept as it was (a title too) when only the text changes; a new address keeps the
        // title and the spaces around it.
        var value = NoteMarkdown.newLinkValue(url: url)
        if request.isEdit, let old = storage.attribute(.noteLink, at: request.range.location, effectiveRange: nil) as? String,
           let mark = NoteMarkdown.linkMark(from: old), mark.html {
            // `<a href="u">`: the tag as written, a new address in its `href`.
            let tag = url == request.url ? mark.tail : NoteInline.htmlLinkTag(mark.tail, replacingHrefWith: url)
            value = NoteMarkdown.linkValue(NoteInline.LinkMark(id: UUID().uuidString, tail: tag, html: true))
        } else if request.isEdit, let old = storage.attribute(.noteLink, at: request.range.location, effectiveRange: nil) as? String,
           let mark = NoteMarkdown.linkMark(from: old),
           var tail = url == request.url ? mark.tail : NoteInline.tail(mark.tail, replacingDestinationWith: url) {
            // A reference link by its text (`[label]`, `[label][]`) keeps its label when its text changes.
            if (tail.isEmpty || tail == "[]"), text != request.original { tail = "[" + request.original + "]" }
            value = NoteMarkdown.linkValue(NoteInline.LinkMark(id: UUID().uuidString, tail: tail, image: mark.image))
        }
        withStructuralUndo(request.isEdit ? String(localized: "Edit Link") : String(localized: "Add Link")) {
            isAdjusting = true
            storage.beginEditing()
            let range: NSRange
            if text == request.original, request.range.length > 0 {
                range = request.range
            } else {
                var attributes = request.range.length > 0
                    ? storage.attributes(at: request.range.location, effectiveRange: nil) : textView.typingAttributes
                for key in [NSAttributedString.Key.attachment, .noteEntryLink, .noteRawBlock, .noteChecked, .kern, .noteLink, .noteLinkURL, .underlineStyle] {
                    attributes[key] = nil
                }
                if attributes[.paragraphStyle] == nil {
                    attributes.merge(NoteMarkdown.paragraphAttributes(kind: kind, indent: self.kind(of: paragraph).1)) { $1 }
                }
                if attributes[.font] == nil { attributes[.font] = NoteMarkdown.font(kind: kind, bold: false, italic: false) }
                attributes[.noteEscape] = nil
                // Shown as typed: square brackets that would end the link's text are written escaped (`NoteInline.markdown`).
                let shown = text
                storage.replaceCharacters(in: request.range, with: NSAttributedString(string: shown, attributes: attributes))
                range = NSRange(location: request.range.location, length: (shown as NSString).length)
            }
            storage.addAttributes([.noteLink: value, .noteLinkURL: url], range: range)
            let content = contentRange(of: paragraphRange(at: range.location))
            let start = textStart(of: paragraphRange(at: range.location))
            NoteMarkdown.colorTags(in: storage, range: NSRange(location: start, length: max(0, NSMaxRange(content) - start)), kind: kind)
            storage.endEditing()
            isAdjusting = false
            textView.selectedRange = NSRange(location: NSMaxRange(range), length: 0)
            resetTypingAttributes()
        }
        textView.didRestyle()
        updateCursorLink()
        commit()
        return true
    }

    /// Remove Link: the `[text](url)` link at the cursor is plain text again (its text and formatting stay).
    func removeLink() {
        guard let link = cursorLink(), link.isOwn else { return }
        removeLink(in: link.range)
    }

    private func removeLink(in range: NSRange) {
        guard let storage, let textView, textView.isEditable, NSMaxRange(range) <= storage.length else { return }
        let paragraph = paragraphRange(at: range.location)
        let (kind, _) = kind(of: paragraph)
        withStructuralUndo(String(localized: "Remove Link")) {
            isAdjusting = true
            storage.beginEditing()
            for key in [NSAttributedString.Key.noteLink, .noteLinkURL, .underlineStyle] { storage.removeAttribute(key, range: range) }
            storage.addAttribute(.foregroundColor, value: NoteMarkdown.textColor(kind: kind), range: range)
            let content = contentRange(of: paragraph)
            let start = textStart(of: paragraph)
            NoteMarkdown.colorTags(in: storage, range: NSRange(location: start, length: max(0, NSMaxRange(content) - start)), kind: kind)
            storage.endEditing()
            isAdjusting = false
            resetTypingAttributes()
        }
        textView.didRestyle()
        updateCursorLink()
        commit()
    }

    /// Paste over a selection: a pasted address (`NoteLinks.pastedAddress`) makes the selected text a link to it, one
    /// step of Undo; false lets the paste go on as usual (no selection, no address, a selected address, several lines,
    /// code, a link to an entry). Paste and Match Style replaces as before.
    func pasteLinkOverSelection(_ pasted: String) -> Bool {
        guard let textView, textView.isEditable, textView.selectedRange.length > 0, let url = NoteLinks.pastedAddress(pasted),
              let request = linkRequest(), request.range == textView.selectedRange, request.range.length > 0,
              NoteLinks.pastedAddress(request.original) == nil, !request.original.contains("\u{FFFC}") else { return false }
        return applyLink(LinkEditRequest(text: request.original, url: url, range: request.range, original: request.original, isEdit: request.isEdit),
                         text: request.original, url: url)
    }
}
