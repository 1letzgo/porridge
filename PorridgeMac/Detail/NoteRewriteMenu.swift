import AppKit

extension NoteTextCoordinator {
    /// On top of the text's context menu: Open Link and Copy Link on a link (Edit Link…, Remove Link while it can be
    /// edited), Add Link… over a selection; "Rewrite with AI…" when something is selected.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        var index = 0
        func insert(_ item: NSMenuItem) {
            menu.insertItem(item, at: index)
            index += 1
        }
        let clicked = link(at: charIndex)
        if let clicked {
            let address = clicked.url
            let url = NoteLinks.openableURL(address)
            let open = ActionMenuItem(String(localized: "Open Link"), symbol: "safari") { if let url { NoteLinks.open(url) } }
            open.isEnabled = url != nil
            insert(open)
            insert(ActionMenuItem(String(localized: "Copy Link"), symbol: "doc.on.doc") { NoteLinks.copy(url?.absoluteString ?? address) })
        }
        if view.isEditable, clicked != nil || view.selectedRange().length > 0 {
            let selection = view.selectedRange()
            if let clicked, selection.location < clicked.range.location || NSMaxRange(selection) > NSMaxRange(clicked.range) {
                // The cursor goes into the link clicked, so Edit Link… and Remove Link are about it.
                view.setSelectedRange(NSRange(location: clicked.range.location, length: 0))
            }
            let own = clicked?.isOwn == true
            let edit = NSMenuItem(title: own ? String(localized: "Edit Link…") : String(localized: "Add Link…"),
                                  action: #selector(NoteEditorView.editLink(_:)), keyEquivalent: "")
            edit.image = NSImage(systemSymbolName: "link.badge.plus", accessibilityDescription: nil)
            insert(edit)
            if own {
                let remove = NSMenuItem(title: String(localized: "Remove Link"), action: #selector(NoteEditorView.removeLink(_:)), keyEquivalent: "")
                insert(remove)
            }
        }
        if index > 0 { insert(.separator()) }
        guard view.isEditable, view.selectedRange().length > 0 else { return menu }
        let item = NSMenuItem(title: "Rewrite with AI…", action: #selector(NoteEditorView.rewriteWithAI(_:)), keyEquivalent: "j")
        item.keyEquivalentModifierMask = .command
        item.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
        menu.insertItem(item, at: index)
        menu.insertItem(.separator(), at: index + 1)
        return menu
    }
}
