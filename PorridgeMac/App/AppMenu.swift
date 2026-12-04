import AppKit

/// The menu bar. Every command of the toolbars is here too, with its shortcut; what does not apply right now is
/// dimmed, not hidden. Commands go up the responder chain (text view, note, window, app).
@MainActor
enum AppMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(formatMenu()))
        main.addItem(submenu(viewMenu()))
        main.addItem(submenu(entryMenu()))
        main.addItem(submenu(aiMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: String(localized: "Help", comment: "The Help menu of the menu bar: Apple’s standard term"))
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private static func item(
        _ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
        symbol: String? = nil, tag: Int = 0
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? .symbol(symbol) }
        return item
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Porridge")
        item(menu, String(localized: "About Porridge", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        menu.addItem(.separator())
        item(menu, String(localized: "Settings", comment: "Apple’s standard term in the menu bar"), #selector(AppDelegate.showSettings(_:)), ",")
        menu.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services", comment: "Apple’s standard term in the menu bar"))
        let servicesItem = item(menu, String(localized: "Services", comment: "Apple’s standard term in the menu bar"), nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        item(menu, String(localized: "Hide Porridge", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.hide(_:)), "h")
        item(menu, String(localized: "Hide Others", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        item(menu, String(localized: "Show All", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.unhideAllApplications(_:)))
        menu.addItem(.separator())
        item(menu, String(localized: "Quit Porridge", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.terminate(_:)), "q")
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "menu.file", defaultValue: "File", comment: "The File menu of the menu bar: Apple’s standard term"))
        item(menu, String(localized: "New Note"), #selector(MainWindowController.newNote(_:)), "n")
        item(menu, String(localized: "New To-do"), #selector(MainWindowController.newTodo(_:)), "n", [.command, .shift], symbol: "checklist")
        item(menu, String(localized: "Record Meeting"), #selector(MainWindowController.recordMeeting(_:)), "r")
        item(menu, String(localized: "Add Link"), #selector(MainWindowController.addLink(_:)), "l")
        item(menu, String(localized: "New Appointment"), #selector(MainWindowController.newAppointment(_:)), symbol: "calendar.badge.plus")
        item(menu, String(localized: "New Bowl"), #selector(MainWindowController.newBucket(_:)), "n", [.command, .control])
        menu.addItem(.separator())
        item(menu, String(localized: "Import Audio"), #selector(MainWindowController.importAudio(_:)))
        item(menu, String(localized: "Import Photo"), #selector(MainWindowController.importPhoto(_:)))
        item(menu, String(localized: "Import File"), #selector(MainWindowController.importFile(_:)), "i", [.command, .shift])
        // Continuity Camera: the system fills it with "Take Photo" and "Scan Documents" of the iPhone or iPad nearby.
        let device = NSMenuItem(title: String(localized: "Import from iPhone or iPad"), action: nil, keyEquivalent: "")
        device.identifier = NSMenuItem.importFromDeviceIdentifier
        menu.addItem(device)
        menu.addItem(.separator())
        item(menu, String(localized: "New Window"), #selector(MainWindowController.newWindow(_:)), "n", [.command, .option])
        item(menu, String(localized: "Open in New Window"), #selector(MainWindowController.openNoteInNewWindow(_:)), "o")
        item(menu, String(localized: "Close", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.performClose(_:)), "w")
        menu.addItem(.separator())
        item(menu, String(localized: "action.export", defaultValue: "Export", comment: "Verb: the menu item or button that exports; not the title of the section or sheet"), #selector(MainWindowController.noteCommand(_:)), "e", [.command, .shift], tag: NoteCommand.export.rawValue)
        item(menu, String(localized: "Export Bowl"), #selector(MainWindowController.exportBowl(_:)))
        item(menu, String(localized: "Export Everything"), #selector(MainWindowController.exportEverything(_:)))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "menu.edit", defaultValue: "Edit", comment: "The Edit menu of the menu bar: Apple’s standard term; not the button that edits"))
        item(menu, String(localized: "Undo", comment: "Apple’s standard term in the menu bar"), Selector(("undo:")), "z")
        item(menu, String(localized: "Redo", comment: "Apple’s standard term in the menu bar"), Selector(("redo:")), "z", [.command, .shift])
        menu.addItem(.separator())
        item(menu, String(localized: "Cut", comment: "Apple’s standard term in the menu bar"), #selector(NSText.cut(_:)), "x")
        item(menu, String(localized: "Copy", comment: "Apple’s standard term in the menu bar"), #selector(NSText.copy(_:)), "c")
        item(menu, String(localized: "Paste", comment: "Apple’s standard term in the menu bar"), #selector(NSText.paste(_:)), "v")
        item(menu, String(localized: "Paste and Match Style", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        item(menu, String(localized: "Delete"), #selector(NSText.delete(_:)))
        item(menu, String(localized: "Select All", comment: "Apple’s standard term in the menu bar"), #selector(NSText.selectAll(_:)), "a")
        menu.addItem(.separator())
        item(menu, String(localized: "Paste as New Note"), #selector(MainWindowController.pasteAsNote(_:)), "v", [.command, .shift])
        menu.addItem(.separator())
        let find = NSMenu(title: String(localized: "Find", comment: "Apple’s standard term in the menu bar"))
        item(find, String(localized: "Find", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.performFindPanelAction(_:)), "f", tag: Int(NSFindPanelAction.showFindPanel.rawValue))
        item(find, String(localized: "Find Next", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.performFindPanelAction(_:)), "g", tag: Int(NSFindPanelAction.next.rawValue))
        item(find, String(localized: "Find Previous", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift], tag: Int(NSFindPanelAction.previous.rawValue))
        item(find, String(localized: "Use Selection for Find", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.performFindPanelAction(_:)), "e", tag: Int(NSFindPanelAction.setFindString.rawValue))
        item(menu, String(localized: "Find", comment: "Apple’s standard term in the menu bar"), nil).submenu = find
        let spelling = NSMenu(title: String(localized: "Spelling and Grammar", comment: "Apple’s standard term in the menu bar"))
        item(spelling, String(localized: "Show Spelling and Grammar", comment: "Apple’s standard term in the menu bar"), #selector(NSText.showGuessPanel(_:)), ":")
        item(spelling, String(localized: "Check Document Now", comment: "Apple’s standard term in the menu bar"), #selector(NSText.checkSpelling(_:)), ";")
        item(spelling, String(localized: "Check Spelling While Typing", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.toggleContinuousSpellChecking(_:)))
        item(menu, String(localized: "Spelling and Grammar", comment: "Apple’s standard term in the menu bar"), nil).submenu = spelling
        let substitutions = NSMenu(title: String(localized: "Substitutions", comment: "Apple’s standard term in the menu bar"))
        item(substitutions, String(localized: "Smart Quotes", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)))
        item(substitutions, String(localized: "Smart Dashes", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.toggleAutomaticDashSubstitution(_:)))
        item(substitutions, String(localized: "Text Replacement", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.toggleAutomaticTextReplacement(_:)))
        item(menu, String(localized: "Substitutions", comment: "Apple’s standard term in the menu bar"), nil).submenu = substitutions
        let speech = NSMenu(title: String(localized: "Speech", comment: "Apple’s standard term in the menu bar"))
        item(speech, String(localized: "Start Speaking", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.startSpeaking(_:)))
        item(speech, String(localized: "Stop Speaking", comment: "Apple’s standard term in the menu bar"), #selector(NSTextView.stopSpeaking(_:)))
        item(menu, String(localized: "Speech", comment: "Apple’s standard term in the menu bar"), nil).submenu = speech
        return menu
    }

    private static func formatMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Format", comment: "Apple’s standard term in the menu bar"))
        item(menu, String(localized: "Bold", comment: "Apple’s standard term in the menu bar"), #selector(NoteEditorView.toggleBold(_:)), "b")
        item(menu, String(localized: "Italic", comment: "Apple’s standard term in the menu bar"), #selector(NoteEditorView.toggleItalic(_:)), "i")
        item(menu, String(localized: "Underline", comment: "Apple’s standard term in the menu bar"), #selector(NoteEditorView.toggleUnderline(_:)), "u")
        item(menu, String(localized: "Strikethrough"), #selector(NoteEditorView.toggleStrikethrough(_:)), "x", [.command, .shift])
        item(menu, String(localized: "Highlight"), #selector(NoteEditorView.toggleHighlight(_:)), "h", [.command, .shift])
        item(menu, String(localized: "Code"), #selector(NoteEditorView.toggleCode(_:)), "c", [.command, .option])
        menu.addItem(.separator())
        // ⌘K is Search or Ask (the sidebar's Search place), ⇧⌘K New Chat: links take ⌥⌘K. The title says Edit Link in a link (`validateMenuItem`).
        item(menu, String(localized: "Insert Link"), #selector(NoteEditorView.editLink(_:)), "k", [.command, .option], symbol: "link.badge.plus")
        item(menu, String(localized: "Remove Link"), #selector(NoteEditorView.removeLink(_:)))
        menu.addItem(.separator())
        item(menu, String(localized: "style.title", defaultValue: "Title", comment: "Text style: the largest heading; not the title of an entry"), #selector(NoteEditorView.makeHeading1(_:)), "1", [.command, .option])
        item(menu, String(localized: "Heading", comment: "Text style"), #selector(NoteEditorView.makeHeading2(_:)), "2", [.command, .option])
        item(menu, String(localized: "Subheading", comment: "Text style"), #selector(NoteEditorView.makeHeading3(_:)), "3", [.command, .option])
        // `####` to `######`, in a submenu of their own (their shortcuts work all the same).
        let headings = NSMenu(title: String(localized: "More Headings"))
        item(headings, String(localized: "Heading 4"), #selector(NoteEditorView.makeHeading4(_:)), "4", [.command, .option])
        item(headings, String(localized: "Heading 5"), #selector(NoteEditorView.makeHeading5(_:)), "5", [.command, .option])
        item(headings, String(localized: "Heading 6"), #selector(NoteEditorView.makeHeading6(_:)), "6", [.command, .option])
        item(menu, String(localized: "More Headings"), nil).submenu = headings
        item(menu, String(localized: "Body", comment: "Text style"), #selector(NoteEditorView.makeBody(_:)), "0", [.command, .option])
        menu.addItem(.separator())
        item(menu, String(localized: "Bulleted List"), #selector(NoteEditorView.makeBulleted(_:)), "8", [.command, .shift])
        item(menu, String(localized: "Numbered List"), #selector(NoteEditorView.makeNumbered(_:)), "7", [.command, .shift])
        item(menu, String(localized: "Checklist"), #selector(NoteEditorView.makeChecklist(_:)), "l", [.command, .shift])
        item(menu, String(localized: "Quote"), #selector(NoteEditorView.makeQuote(_:)), "'", [.command, .shift])
        menu.addItem(.separator())
        item(menu, String(localized: "Indent"), #selector(NoteEditorView.indentItems(_:)), "]")
        item(menu, String(localized: "Outdent"), #selector(NoteEditorView.outdentItems(_:)), "[")
        menu.addItem(.separator())
        item(menu, String(localized: "Move Line Up"), #selector(NoteEditorView.moveLineUp(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option])
        item(menu, String(localized: "Move Line Down"), #selector(NoteEditorView.moveLineDown(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option])
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "menu.view", defaultValue: "View", comment: "The View menu of the menu bar: Apple’s standard term"))
        item(menu, String(localized: "Search or Ask"), #selector(MainWindowController.showCommandBar(_:)), "k", symbol: "magnifyingglass")
        menu.addItem(.separator())
        // The five places, then the two fixed rows at the end of the sidebar.
        item(menu, String(localized: "Today"), #selector(MainWindowController.showToday(_:)), "1", symbol: "calendar")
        item(menu, String(localized: "Inbox"), #selector(MainWindowController.showInbox(_:)), "2", symbol: "tray")
        item(menu, String(localized: "Recipes", comment: "Page of the recipes (saved filters); Recipes stays English, like Bowl"), #selector(MainWindowController.showSmart(_:)), "3", symbol: PageKind.smart.symbol)
        item(menu, String(localized: "Bowls"), #selector(MainWindowController.showBowls(_:)), "4", symbol: Places.bowlsSymbol)
        // Search and Chat are one place, the sidebar's row Search (owner, 2026-12-04).
        item(menu, String(localized: "Search", comment: "Page title"), #selector(MainWindowController.showSearch(_:)), "5", symbol: "magnifyingglass")
        item(menu, String(localized: "Archive", comment: "Noun: the place of the archived bowls"), #selector(MainWindowController.showArchive(_:)), "6", symbol: "archivebox")
        item(menu, String(localized: "Recently Deleted"), #selector(MainWindowController.showTrash(_:)), "7", symbol: "trash")
        menu.addItem(.separator())
        // Today a week back or on (only while Today shows; in text ⌥← and ⌥→ still move by words).
        item(menu, String(localized: "Previous Week"), #selector(MainWindowController.previousWeek(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.option])
        item(menu, String(localized: "Next Week"), #selector(MainWindowController.nextWeek(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!), [.option])
        item(menu, String(localized: "Triage Inbox"), #selector(MainWindowController.triageInbox(_:)), "", symbol: "keyboard")
        menu.addItem(.separator())
        item(menu, String(localized: "Summary"), #selector(MainWindowController.noteCommand(_:)), "1", [.command, .control], tag: NoteCommand.showSummary.rawValue)
        item(menu, String(localized: "Note"), #selector(MainWindowController.noteCommand(_:)), "2", [.command, .control], tag: NoteCommand.showNote.rawValue)
        item(menu, String(localized: "Transcript"), #selector(MainWindowController.noteCommand(_:)), "3", [.command, .control], tag: NoteCommand.showTranscript.rawValue)
        item(menu, String(localized: "Article"), #selector(MainWindowController.noteCommand(_:)), "4", [.command, .control], tag: NoteCommand.showArticle.rawValue)
        menu.addItem(.separator())
        item(menu, String(localized: "Details"), #selector(MainWindowController.showDetailsInspector(_:)), "i", [.command, .option], symbol: "info.circle")
        item(menu, String(localized: "Record", comment: "Verb: start a recording"), #selector(MainWindowController.showRecordInspector(_:)), "r", [.command, .option], symbol: "mic")
        // The inspector's third mode (woday stage 6): the Inbox rail.
        item(menu, String(localized: "Inbox Rail"), #selector(MainWindowController.showInboxRail(_:)), "b", [.command, .option], symbol: "sidebar.right")
        menu.addItem(.separator())
        item(menu, String(localized: "Show Sidebar", comment: "Apple’s standard term in the menu bar"), #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control])
        item(menu, String(localized: "Show Toolbar", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option])
        item(menu, String(localized: "Customize Toolbar", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.runToolbarCustomizationPalette(_:)))
        menu.addItem(.separator())
        item(menu, String(localized: "Enter Full Screen", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        return menu
    }

    /// The Entry menu (was "Note"): what is done to the selected entries, by verb. What does not apply is dimmed; the
    /// toolbar's ⋯ shows only the short More of the entry's kind (`EntryMenus.more`).
    static func entryMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Entry"))
        let command = #selector(MainWindowController.noteCommand(_:))
        item(menu, String(localized: "Pin"), #selector(MainWindowController.togglePin(_:)), "p", [.command, .shift], symbol: "pin")
        item(menu, String(localized: "Mark as Done"), command, "d", [.command, .shift], symbol: "checkmark.square", tag: NoteCommand.toggleTodo.rawValue)
        item(menu, String(localized: "Convert to To-do"), command, "", symbol: "checklist", tag: NoteCommand.convertTodo.rawValue)
        menu.addItem(.separator())
        // Into one bowl or back to the Inbox.
        let bowl = item(menu, String(localized: "Bowl"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "folder", tag: EntrySubmenu.bowl.rawValue)
        bowl.submenu = BucketsMenu.make()
        // The due day of the selected to-dos, and how they repeat.
        let due = NSMenu(title: String(localized: "Due Date"))
        let dueAction = #selector(MainWindowController.setDueDate(_:))
        item(due, String(localized: "Today"), dueAction, "t", [.command, .control], symbol: "star", tag: 0)
        item(due, String(localized: "Tomorrow"), dueAction, "m", [.command, .control], symbol: "sunrise", tag: 1)
        item(due, String(localized: "This Weekend"), dueAction, symbol: "sofa", tag: 5)
        item(due, String(localized: "Next Week"), dueAction, "w", [.command, .control], symbol: "calendar.badge.clock", tag: 2)
        item(due, String(localized: "Pick Date"), dueAction, "p", [.command, .control], symbol: "calendar", tag: 3)
        let repeatItem = item(due, String(localized: "Repeat"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "repeat", tag: EntrySubmenu.repeatRule.rawValue)
        repeatItem.submenu = DynamicMenu.make(String(localized: "Repeat")) { menu, controller in
            let todos = controller.selectedNotes.filter { $0.isTodo && $0.modelContext != nil && !$0.isDeleted }
            guard let sub = DueDateMenu.repeatItem(for: todos, window: controller.window).submenu else { return }
            DynamicMenu.move(sub, into: menu)
        }
        due.addItem(.separator())
        item(due, String(localized: "Clear Due Date"), dueAction, "\u{8}", [.command, .control], symbol: "calendar.badge.minus", tag: 4)
        item(menu, String(localized: "Due Date"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "calendar", tag: EntrySubmenu.due.rawValue).submenu = due
        item(menu, String(localized: "Add Tag"), command, "t", [.command, .shift], symbol: "number", tag: NoteCommand.addTag.rawValue)
        menu.addItem(.separator())
        // The appointment the entry belongs to.
        let appointment = NSMenu(title: String(localized: "Appointment"))
        let link = item(appointment, String(localized: "Link Appointment"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "calendar.badge.plus", tag: EntrySubmenu.linkAppointment.rawValue)
        link.submenu = DynamicMenu.make(String(localized: "Link Appointment")) { menu, controller in
            guard let note = controller.openNote, note.modelContext != nil, !note.isDeleted else { return }
            // "Remove Appointment" has its own row beside.
            DynamicMenu.move(AppointmentActions.linkMenu(for: note, offersRemoving: false), into: menu)
        }
        item(appointment, String(localized: "Remove Appointment"), command, symbol: "calendar.badge.minus", tag: NoteCommand.removeAppointment.rawValue)
        item(menu, String(localized: "Appointment"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "calendar", tag: EntrySubmenu.appointment.rawValue).submenu = appointment
        // A stored document: its kind, sender and the rest of its details.
        let document = NSMenu(title: String(localized: "Document"))
        let kind = item(document, String(localized: "Kind"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "tag", tag: EntrySubmenu.documentKind.rawValue)
        kind.submenu = DynamicMenu.make(String(localized: "Kind")) { menu, controller in
            let documents = controller.selectedNotes.filter { $0.isStored && !$0.attachments.isEmpty && !$0.isDeleted && $0.modelContext != nil }
            guard !documents.isEmpty else { return }
            let context = Library.shared.context
            let none = menu.add(String(localized: "Not Set")) { Undoable.apply(.kind(nil), to: documents, in: context) }
            none.state = documents.allSatisfy { $0.documentInfo?.kind == nil } ? .on : .off
            menu.addItem(.separator())
            for kind in DocumentKind.allCases {
                let item = menu.add(kind.title, symbol: kind.symbol) { Undoable.apply(.kind(kind), to: documents, in: context) }
                item.state = documents.allSatisfy { $0.documentInfo?.kind == kind } ? .on : .off
            }
        }
        item(document, String(localized: "Set Sender"), command, symbol: "person.crop.square", tag: NoteCommand.setSender.rawValue)
        item(document, String(localized: "Edit Details"), command, symbol: "doc.text", tag: NoteCommand.editDocument.rawValue)
        item(menu, String(localized: "Document"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "doc.text", tag: EntrySubmenu.document.rawValue).submenu = document
        // A meeting's recording.
        let recording = NSMenu(title: String(localized: "recording.item", defaultValue: "Recording", comment: "The recording itself: the menu of what can be done with it; not the activity and not the settings page"))
        item(recording, String(localized: "Continue Recording"), command, "", symbol: "mic.badge.plus", tag: NoteCommand.continueRecording.rawValue)
        item(recording, String(localized: "Transcribe Again"), #selector(MainWindowController.transcribeAgain(_:)), "", symbol: "waveform")
        item(recording, String(localized: "Merge with"), command, "", symbol: "arrow.triangle.merge", tag: NoteCommand.merge.rawValue)
        item(recording, String(localized: "Copy Transcript"), #selector(MainWindowController.copyTranscript(_:)), "c", [.command, .shift], symbol: "doc.on.doc")
        recording.addItem(.separator())
        item(recording, String(localized: "Delete Recording"), command, "", symbol: "waveform.slash", tag: NoteCommand.deleteRecording.rawValue)
        item(menu, String(localized: "recording.item", defaultValue: "Recording", comment: "The recording itself: the menu of what can be done with it; not the activity and not the settings page"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "waveform", tag: EntrySubmenu.recording.rawValue).submenu = recording
        // A PDF's pages.
        let pages = NSMenu(title: String(localized: "Pages"))
        item(pages, String(localized: "Edit Pages"), command, symbol: "doc.on.doc", tag: NoteCommand.editPages.rawValue)
        let addPages = NSMenu(title: String(localized: "Add Pages"))
        item(addPages, String(localized: "From a File"), command, symbol: "doc.badge.plus", tag: NoteCommand.addPagesFromFile.rawValue)
        item(pages, String(localized: "Add Pages"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "plus.rectangle.on.rectangle", tag: EntrySubmenu.addPages.rawValue).submenu = addPages
        item(pages, String(localized: "Merge PDFs"), #selector(MainWindowController.mergePDFs(_:)), symbol: "arrow.triangle.merge")
        item(menu, String(localized: "Pages"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "doc.on.doc", tag: EntrySubmenu.pages.rawValue).submenu = pages
        item(menu, String(localized: "Load Page Again"), command, "", symbol: "arrow.clockwise", tag: NoteCommand.loadPageAgain.rawValue)
        menu.addItem(.separator())
        item(menu, String(localized: "Dictate"), command, "d", [.command, .option], symbol: "mic", tag: NoteCommand.dictate.rawValue)
        item(menu, String(localized: "Copy as Markdown"), command, "", symbol: "doc.plaintext", tag: NoteCommand.copyAsMarkdown.rawValue)
        item(menu, String(localized: "Save as Template"), command, "", symbol: "doc.badge.plus", tag: NoteCommand.saveAsTemplate.rawValue)
        menu.addItem(.separator())
        // Only for entries in Recently Deleted (hidden otherwise); Delete then reads "Delete Now".
        item(menu, String(localized: "Recover"), #selector(MainWindowController.recoverNote(_:)), "", symbol: "arrow.uturn.backward")
        item(menu, String(localized: "Delete"), #selector(MainWindowController.deleteNote(_:)), "\u{8}", .command, symbol: "trash")
        return menu
    }

    /// The AI menu: chats, and what a model does to the open entry.
    static func aiMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "AI"))
        let command = #selector(MainWindowController.noteCommand(_:))
        item(menu, String(localized: "New Chat"), #selector(MainWindowController.newChat(_:)), "k", [.command, .shift], symbol: "bubble.left.and.bubble.right")
        item(menu, String(localized: "Ask About This Bowl"), #selector(MainWindowController.askAboutBowl(_:)), symbol: "bubble.left.and.text.bubble.right")
        menu.addItem(.separator())
        item(menu, String(localized: "Summarize with AI"), command, "s", [.command, .shift], symbol: "sparkles", tag: NoteCommand.summarize.rawValue)
        item(menu, String(localized: "Suggest To-dos"), command, "", symbol: "checklist", tag: NoteCommand.suggestTodos.rawValue)
        item(menu, String(localized: "Enhance with AI"), command, "", symbol: "wand.and.stars", tag: NoteCommand.enhance.rawValue)
        item(menu, String(localized: "Undo Enhance"), command, "", symbol: "arrow.uturn.backward", tag: NoteCommand.undoEnhance.rawValue)
        item(menu, String(localized: "Split into Bowl"), command, "", symbol: "square.split.2x2", tag: NoteCommand.splitIntoBowl.rawValue)
        item(menu, String(localized: "Rewrite with AI"), #selector(NoteEditorView.rewriteWithAI(_:)), "j", symbol: "pencil.line")
        menu.addItem(.separator())
        let summary = NSMenu(title: String(localized: "Summary"))
        item(summary, String(localized: "Edit Summary"), command, "", symbol: "pencil", tag: NoteCommand.editSummary.rawValue)
        item(summary, String(localized: "Insert into Note"), command, "", symbol: "text.insert", tag: NoteCommand.insertSummary.rawValue)
        item(summary, String(localized: "Copy Summary"), command, "", symbol: "doc.on.doc", tag: NoteCommand.copySummary.rawValue)
        summary.addItem(.separator())
        item(summary, String(localized: "Delete Summary"), command, "", symbol: "trash", tag: NoteCommand.deleteSummary.rawValue)
        item(menu, String(localized: "Summary"), #selector(MainWindowController.entrySubmenu(_:)), symbol: "text.alignleft", tag: EntrySubmenu.summary.rawValue).submenu = summary
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window", comment: "The Window menu of the menu bar: Apple’s standard term"))
        item(menu, String(localized: "Minimize", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.performMiniaturize(_:)), "m")
        item(menu, String(localized: "Zoom", comment: "Apple’s standard term in the menu bar"), #selector(NSWindow.performZoom(_:)))
        menu.addItem(.separator())
        item(menu, "Porridge", #selector(AppDelegate.showMainWindow(_:)), "0")
        menu.addItem(.separator())
        item(menu, String(localized: "Bring All to Front", comment: "Apple’s standard term in the menu bar"), #selector(NSApplication.arrangeInFront(_:)))
        return menu
    }
}

/// The submenus of the Entry and AI menus: their row is dimmed when nothing in them applies to the selection.
enum EntrySubmenu: Int {
    case bowl = 1, due, repeatRule, linkAppointment, appointment, documentKind, document, recording, addPages, pages, summary
}

/// A submenu filled when it opens, for the entries selected in the window in front (Entry › Repeat, …).
@MainActor
final class DynamicMenu: NSObject, NSMenuDelegate {
    /// Every menu keeps its own delegate; they stay alive here.
    private static var all: [DynamicMenu] = []
    let menu: NSMenu
    private let fill: (NSMenu, MainWindowController) -> Void

    private init(_ title: String, fill: @escaping (NSMenu, MainWindowController) -> Void) {
        menu = NSMenu(title: title)
        self.fill = fill
        super.init()
        menu.delegate = self
    }

    static func make(_ title: String, fill: @escaping (NSMenu, MainWindowController) -> Void) -> NSMenu {
        let dynamic = DynamicMenu(title, fill: fill)
        all.append(dynamic)
        return dynamic.menu
    }

    /// The items of one menu moved into another (an item belongs to one menu at a time).
    static func move(_ source: NSMenu, into menu: NSMenu) {
        for item in source.items {
            source.removeItem(item)
            menu.addItem(item)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let controller = MainWindowController.frontIfAny { fill(menu, controller) }
        if menu.items.isEmpty {
            menu.addItem(withTitle: String(localized: "Nothing Here"), action: nil, keyEquivalent: "").isEnabled = false
        }
    }
}

/// The bowls as a menu for the open note (Entry › Bowl): ticked where it is in, a click puts it in or takes it out.
@MainActor
final class BucketsMenu: NSObject, NSMenuDelegate {
    /// Every menu keeps its own (a menu can be the submenu of one item only); the delegates stay alive here.
    private static var all: [BucketsMenu] = []
    let menu = NSMenu(title: String(localized: "Bowl"))

    static func make() -> NSMenu {
        let buckets = BucketsMenu()
        all.append(buckets)
        return buckets.menu
    }

    override init() {
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let controller = MainWindowController.frontIfAny else { return }
        let notes = controller.selectedNotes.filter { $0.modelContext != nil && !$0.isDeleted }
        guard !notes.isEmpty else {
            menu.addItem(withTitle: String(localized: "No Entry Selected"), action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for item in NoteOperations.bucketMenu(for: notes, window: controller.window).items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }
}

extension MainWindowController {
    /// The window in front, if any.
    static var frontIfAny: MainWindowController? {
        if let key = NSApp.keyWindow?.windowController as? MainWindowController { return key }
        if let main = NSApp.mainWindow?.windowController as? MainWindowController { return main }
        return all.first { $0.window?.isVisible == true }
    }
}
