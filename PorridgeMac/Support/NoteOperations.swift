import AppKit
import SwiftData

/// What can be done with notes from a list, a menu or the detail: pin, bowls, share, delete. The same for one note
/// or several selected ones. Notes are never archived, only bowls are.
@MainActor
enum NoteOperations {
    private static var library: Library { .shared }
    private static var context: ModelContext { library.context }

    /// The items of a row's context menu.
    static func addItems(for notes: [Note], to menu: NSMenu, state: WindowState, window: NSWindow?) {
        let deleted = notes.allSatisfy(\.isDeleted)
        if deleted {
            menu.add(EntryAction.recover.title(), symbol: EntryAction.recover.symbol) { recover(notes, state: state) }
            menu.addSeparator()
            menu.add(String(localized: "Delete Now"), symbol: "trash", isDestructive: true) { deleteNow(notes, state: state, in: window) }
            return
        }
        if notes.count == 1, let note = notes.first {
            menu.add(String(localized: "Open in New Window"), symbol: "macwindow") { NoteWindowController.open(note.id) }
            menu.addSeparator()
        }
        // In a bowl shared with me to view only: the pin (my own), copying and sharing, nothing that changes them.
        if notes.contains(where: { BowlSharing.shared.isReadOnly($0) }) {
            let pinned = notes.allSatisfy(\.isPinned)
            menu.add(EntryAction.pin(isPinned: pinned).title(), symbol: EntryAction.pin(isPinned: pinned).symbol) { setPinned(!pinned, notes) }
            menu.addSeparator()
            menu.add(String(localized: "Copy"), symbol: "doc.on.doc") { copy(notes) }
            let share = NSMenuItem(title: String(localized: "Share"), action: nil, keyEquivalent: "")
            share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            share.submenu = shareMenu(text: notes.map(\.exportText).joined(separator: "\n\n---\n\n"))
            menu.addItem(share)
            addSaveAsTemplate(for: notes, to: menu, window: window)
            return
        }
        // To-dos: done or not, and a note that becomes one (or stops being one).
        let todos = notes.filter(\.isTodo)
        if !todos.isEmpty, todos.count == notes.count {
            let done = todos.allSatisfy(\.isDone)
            menu.add(EntryAction.markDone(isDone: done).title(), symbol: EntryAction.markDone(isDone: done).symbol) {
                todos.forEach { TodoBridge.setDone(!done, $0) }
            }
        }
        if !todos.isEmpty, todos.count == notes.count {
            let due = NSMenuItem(title: String(localized: "Due Date"), action: nil, keyEquivalent: "")
            due.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
            due.submenu = DueDateMenu.make(for: todos, window: window)
            menu.addItem(due)
            menu.addItem(DueDateMenu.priorityItem(for: todos))
        }
        // The tasks of a summary as to-dos again (never from a saved page or file).
        if notes.count == 1, let note = notes.first, note.summary != nil, !note.isSaved, !note.isTodo {
            menu.add(String(localized: "Suggest To-dos"), symbol: "checklist") {
                TodoSuggestions.suggestAgain(note, in: context)
                state.reveal(note)
            }
        }
        if notes.count == 1, let note = notes.first, EntryAction.canConvert(note) {
            let convert = EntryAction.convert(isTodo: note.isTodo)
            menu.add(convert.title(), symbol: convert.symbol) { EntryAction.convert(note, in: context) }
        }
        let pinned = notes.allSatisfy(\.isPinned)
        menu.add(EntryAction.pin(isPinned: pinned).title(), symbol: EntryAction.pin(isPinned: pinned).symbol) { setPinned(!pinned, notes) }
        // The suggested bowl of an Inbox entry ("✦ Bowl" in its row): file there, or drop the suggestion.
        if notes.count == 1, let note = notes.first, let bowl = EntryMeta.suggestion(for: note, bowls: library.activeProjects) {
            let file = EntryAction.fileIntoSuggestion(bowl: bowl.name)
            menu.add(file.title(quoting: .quoted), symbol: file.symbol) { EntryAction.file([note], into: bowl, in: context) }
            menu.add(EntryAction.dropSuggestion.title(), symbol: EntryAction.dropSuggestion.symbol) { EntryAction.dropSuggestion(note, in: context) }
        }
        // The appointments an Inbox entry's summary suggests (the navy line in its row): dismissed from here too, from
        // four on after asking, as on the summary tab.
        if notes.count == 1, let note = notes.first, EntryAction.canFile(note) {
            let events = note.pendingEventSuggestions
            if !events.isEmpty {
                menu.add(String(localized: "Dismiss Suggested Appointments"), symbol: "xmark") {
                    guard events.count > 3, let window else { return SummaryEvents.mark(events, SummaryEvents.dismissed, on: note, in: context) }
                    Alerts.confirm(
                        String(localized: "Dismiss \(events.count) Appointments?"), message: String(localized: "They are not suggested again. Your calendar is not changed."),
                        action: String(localized: "Dismiss All"), in: window
                    ) {
                        SummaryEvents.mark(events, SummaryEvents.dismissed, on: note, in: context)
                    }
                }
            }
        }
        // Into one bowl (in place of the one they are in) or back to the inbox, all selected at once.
        let buckets = NSMenuItem(title: notes.count == 1 ? String(localized: "Bowl") : String(localized: "Bowl of \(notes.count)"), action: nil, keyEquivalent: "")
        buckets.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        buckets.submenu = bucketMenu(for: notes, window: window)
        menu.addItem(buckets)
        // Its appointment, as the inspector's row and Entry › Appointment: one entry at a time, of any kind.
        if notes.count == 1, let note = notes.first, AppointmentEntryChoice.canChangeAppointment(of: note, isReadOnly: false) {
            let linked = AppointmentLinks.shared.appointment(for: note.id) != nil
            let choose = NSMenuItem(title: AppointmentEntryChoice.chooseTitle(isLinked: linked), action: nil, keyEquivalent: "")
            choose.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
            // "Remove Appointment" stands beside it, as in the Entry menu.
            choose.submenu = AppointmentActions.linkMenu(for: note, offersRemoving: false)
            menu.addItem(choose)
            if linked {
                menu.add(String(localized: "Remove Appointment"), symbol: "calendar.badge.minus", isDestructive: true) {
                    AppointmentLinks.shared.link(note, to: nil, in: nil)
                }
            }
        }
        addDocumentItems(for: notes, to: menu, window: window)
        menu.addSeparator()
        menu.add(String(localized: "Copy"), symbol: "doc.on.doc") { copy(notes) }
        let share = NSMenuItem(title: String(localized: "Share"), action: nil, keyEquivalent: "")
        share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        share.submenu = shareMenu(text: notes.map(\.exportText).joined(separator: "\n\n---\n\n"))
        menu.addItem(share)
        addSaveAsTemplate(for: notes, to: menu, window: window)
        menu.addSeparator()
        menu.add(notes.count == 1 ? EntryAction.delete.title() : String(localized: "Delete \(notes.count) Notes"), symbol: EntryAction.delete.symbol, isDestructive: true) {
            trash(notes, state: state)
        }
    }

    /// "Save as Template" for one note or to-do (not a link or a file).
    private static func addSaveAsTemplate(for notes: [Note], to menu: NSMenu, window: NSWindow?) {
        guard notes.count == 1, let note = notes.first, !note.isLink, !note.isStored else { return }
        menu.add(String(localized: "Save as Template"), symbol: "doc.badge.plus") { NoteTemplateActions.saveAsTemplate(note, in: window) }
    }

    /// The inbox and the bowls, ticked where all the notes are: a click moves them there (in place of their bowl;
    /// an entry is in one bowl at most).
    static func bucketMenu(for notes: [Note], window: NSWindow?) -> NSMenu {
        let menu = NSMenu()
        let inbox = menu.add(String(localized: "Inbox"), symbol: "tray") { Undoable.move(notes, toBowl: nil, named: nil, in: context) }
        inbox.state = notes.allSatisfy(\.isInInbox) ? .on : .off
        menu.addSeparator()
        // Not into a bowl shared with me to view only.
        for project in library.activeProjects where !BowlSharing.shared.isReadOnly(project.id) {
            let key = Projects.key(project)
            let item = menu.add(project.name, symbol: "folder") { Undoable.move(notes, toBowl: key, named: project.name, in: context) }
            item.state = notes.allSatisfy { $0.projectIDs == [key] } ? .on : (notes.contains { $0.projectIDs.contains(key) } ? .mixed : .off)
        }
        menu.addSeparator()
        menu.add(String(localized: "New Bowl")) {
            BucketActions.create(in: window) { project in
                Undoable.move(notes, toBowl: Projects.key(project), named: project.name, in: context)
            }
        }
        return menu
    }

    /// For documents: their kind and sender (all selected at once), their pages, merging several PDFs.
    private static func addDocumentItems(for notes: [Note], to menu: NSMenu, window: NSWindow?) {
        let documents = notes.filter { $0.isStored && !$0.attachments.isEmpty }
        guard !documents.isEmpty else { return }
        let kinds = NSMenuItem(title: String(localized: "Document Kind"), action: nil, keyEquivalent: "")
        kinds.image = NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        let kindMenu = NSMenu()
        kindMenu.add(String(localized: "Not Set")) { Undoable.apply(.kind(nil), to: documents, in: context) }
        kindMenu.addSeparator()
        for kind in DocumentKind.allCases {
            let item = kindMenu.add(kind.title, symbol: kind.symbol) { Undoable.apply(.kind(kind), to: documents, in: context) }
            item.state = documents.allSatisfy { $0.documentInfo?.kind == kind } ? .on : .off
        }
        kinds.submenu = kindMenu
        menu.addItem(kinds)
        menu.add(documents.count == 1 ? String(localized: "Set Sender") : String(localized: "Set Sender of \(documents.count)"), symbol: "person.crop.square") {
            let current = Set(documents.map { $0.documentInfo?.correspondent ?? "" })
            Alerts.ask(
                String(localized: "Sender"), message: String(localized: "Leave it empty to remove the sender."), placeholder: String(localized: "Company, office or person"),
                value: current.count == 1 ? current.first ?? "" : "", action: String(localized: "Set", comment: "Verb: the button that sets the sender"), validate: { _ in true }, in: window
            ) { sender in
                Undoable.apply(.sender(sender), to: documents, in: context)
            }
        }
        if documents.count == 1, let note = documents.first, DocumentFiles.pdf(of: note) != nil {
            menu.add(String(localized: "Edit Pages"), symbol: "doc.on.doc") { PDFPageEditorController.open(note, in: window) }
        }
        let mergeable = DocumentFiles.mergeable(documents)
        if mergeable.count >= 2 {
            menu.add(String(localized: "Merge \(mergeable.count) PDFs"), symbol: "arrow.triangle.merge", enabled: !DocumentFiles.isBusy) { merge(mergeable, in: window) }
        }
    }

    /// Asks which document the others go into, merges, then asks whether the others go to Recently Deleted.
    static func merge(_ notes: [Note], in window: NSWindow?) {
        let ordered = Documents.sorted(notes)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Merge \(ordered.count) PDFs")
        alert.informativeText = String(localized: "The pages of the others are added at the end of the chosen document, in the order of the list. It keeps what it is.")
        let target = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        target.addItems(withTitles: ordered.map(\.displayTitle))
        alert.accessoryView = target
        alert.addButton(withTitle: String(localized: "Merge"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        let run: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let into = ordered[max(0, target.indexOfSelectedItem)]
            let others = ordered.filter { $0.id != into.id }
            Task {
                do {
                    try await DocumentFiles.merge(others, into: into, context: context, processing: library.processing)
                    // Only entries that held nothing but the merged PDF are offered for deletion.
                    let deletable = DocumentFiles.deletableAfterMerge(others)
                    guard !deletable.isEmpty else { return }
                    Alerts.confirm(
                        String(localized: "Delete the Merged Documents?"), message: String(localized: "Their pages are in “\(into.displayTitle)” now."),
                        action: String(localized: "Move \(deletable.count) to Recently Deleted"), in: window
                    ) {
                        deletable.forEach { NoteStore.trash($0, in: context) }
                    }
                } catch {
                    Alerts.inform(String(localized: "Could Not Merge"), message: error.localizedDescription, in: window)
                }
            }
        }
        if let window, window.attachedSheet == nil { alert.beginSheetModal(for: window, completionHandler: run) } else { run(alert.runModal()) }
    }

    /// The sharing services for a text, as a submenu.
    static func shareMenu(text: String) -> NSMenu {
        let menu = NSMenu()
        for service in NSSharingService.sharingServices(forItems: [text]) {
            let item = menu.add(service.menuItemTitle) { service.perform(withItems: [text]) }
            item.image = service.image
        }
        return menu
    }

    static func setPinned(_ pinned: Bool, _ notes: [Note]) {
        EntryAction.setPinned(pinned, notes, in: library.context)
    }

    static func copy(_ notes: [Note]) {
        NotePasteboard.write(notes, to: .general)
    }

    /// Moves notes to Recently Deleted; they can come back from there for 30 days, so nothing asks first, and the
    /// toast (or ⌘Z) brings them back at once. Notes in a bowl shared with me to view only stay.
    static func trash(_ notes: [Note], state: WindowState) {
        let notes = notes.filter { !BowlSharing.shared.isReadOnly($0) }
        let ids = Set(notes.map(\.id))
        if let draft = state.draft, ids.contains(draft.id), draft.modelContext == nil { state.draft = nil }
        Undoable.trash(notes.filter { $0.modelContext != nil }, in: context)
        state.selection.removeAll { ids.contains($0) }
    }

    static func recover(_ notes: [Note], state: WindowState) {
        notes.forEach { NoteStore.restore($0, in: context) }
        let ids = Set(notes.map(\.id))
        state.selection.removeAll { ids.contains($0) }
    }

    /// Deleting for good always asks first.
    static func deleteNow(_ notes: [Note], state: WindowState, in window: NSWindow?) {
        Alerts.confirm(
            notes.count == 1 ? String(localized: "Delete Note Now?") : String(localized: "Delete \(notes.count) Notes Now?"),
            message: String(localized: "This cannot be undone."), action: String(localized: "Delete Now"), in: window
        ) {
            let ids = Set(notes.map(\.id))
            state.selection.removeAll { ids.contains($0) }
            NoteStore.deletePermanently(notes, in: context)
        }
    }

    static func confirmEmptyTrash(in window: NSWindow, state: WindowState) {
        Alerts.confirm(String(localized: "Delete All in Recently Deleted?"), message: String(localized: "This cannot be undone."), action: String(localized: "Delete All"), in: window) {
            let deleted = library.notes.filter(\.isDeleted)
            let ids = Set(deleted.map(\.id))
            state.selection.removeAll { ids.contains($0) }
            NoteStore.deletePermanently(deleted, in: context)
        }
    }
}

/// Bowls: create, rename, archive, delete.
@MainActor
enum BucketActions {
    private static var library: Library { .shared }

    static func create(in window: NSWindow?, then: @escaping (NoteFolder) -> Void = { _ in }) {
        Alerts.ask(String(localized: "New Bowl"), placeholder: String(localized: "Name"), action: String(localized: "Create"), in: window) { name in
            if let project = Projects.create(name, in: library.context) {
                library.reload()
                then(project)
            }
        }
    }

    static func rename(_ project: NoteFolder, in window: NSWindow?) {
        Alerts.ask(String(localized: "Rename Bowl"), placeholder: String(localized: "Name"), value: project.name, action: String(localized: "Rename"), in: window) { name in
            Projects.rename(project, to: name, in: library.context)
        }
    }

    static func confirmDelete(_ project: NoteFolder, state: WindowState, in window: NSWindow) {
        // A bowl someone shared with me is left, not deleted: the owner keeps it.
        if BowlSharing.shared.isSharedWithMe(project.id) {
            BowlShareMac.shared.confirmLeave(project, state: state, in: window)
            return
        }
        let message = BowlSharing.shared.isShared(project.id)
            ? String(localized: "Its meetings, notes, to-dos, links and files stay and go to the Inbox. The people you shared it with lose access.")
            : String(localized: "Its meetings, notes, to-dos, links and files stay and go to the Inbox.")
        Alerts.confirm(String(localized: "Delete “\(project.name)”?"), message: message, action: String(localized: "Delete Bowl"), in: window) {
            if state.page == .project(project.id) { state.page = .inbox }
            // A shared bowl stops being shared first, so its entries do not leave it one by one for the others.
            BowlSharing.shared.bowlWillBeDeleted(project.id)
            Projects.delete(project, in: library.context)
        }
    }

    /// The bowl's menu, the same on the sidebar row, the bowl's ⋯ in the list head and a row of the Bowls place (and
    /// on the iPhone): Open | Open in New Window | Pin, Rename | Ask About This Bowl | Manage Sharing (or Share Bowl),
    /// Copy Link, Export Bowl | Archive, Stop Sharing, Delete Bowl (Leave Bowl for one shared with me). A bowl I
    /// may only view keeps Pin, Ask, Manage Sharing, Copy Link, Export and Leave. `rename` renames in place (the sidebar).
    static func addItems(
        for project: NoteFolder, to menu: NSMenu, state: WindowState, window: NSWindow?, opens: Bool = true,
        rename renameInPlace: (() -> Void)? = nil
    ) {
        let readOnly = BowlSharing.shared.isReadOnly(project.id)
        if opens {
            menu.add(String(localized: "action.open", defaultValue: "Open", comment: "Verb: open the entry, file, bowl or recipe; not the state of a to-do"), symbol: "folder") { state.page = .project(project.id) }
        }
        // `commandTitle`: the name in Search or Ask, for the rows whose own does not say enough there.
        menu.add(String(localized: "Open in New Window"), symbol: "macwindow.badge.plus", commandTitle: String(localized: "Open Bowl in New Window")) {
            let next = WindowState()
            next.page = .project(project.id)
            MainWindowController.open(state: next)
        }
        menu.addSeparator()
        if !project.isArchived {
            menu.add(
                project.isPinned ? String(localized: "Unpin") : String(localized: "Pin"), symbol: project.isPinned ? "pin.slash" : "pin",
                commandTitle: project.isPinned ? String(localized: "Unpin Bowl") : String(localized: "Pin Bowl")
            ) {
                project.isPinned.toggle()
                project.updatedAt = Date()
                library.save()
            }
        }
        if !readOnly {
            menu.add(String(localized: "Rename"), symbol: "pencil") { renameInPlace?() ?? rename(project, in: window) }
        }
        menu.addSeparator()
        menu.add(String(localized: "Ask About This Bowl"), symbol: "bubble.left.and.text.bubble.right") {
            state.openChat(about: Projects.key(project), threads: library.threads)
        }
        menu.addSeparator()
        let info = BowlSharing.isAvailable ? BowlSharing.shared.info(for: project.id) : nil
        if BowlSharing.isAvailable {
            if info != nil {
                // Also for a bowl I may only see: the system's sheet shows its people and lets me leave it.
                menu.add(String(localized: "Manage Sharing"), symbol: "person.2") { BowlShareMac.shared.manage(project, in: window) }
                menu.add(String(localized: "Copy Link"), symbol: "link", commandTitle: String(localized: "Copy Bowl Link")) {
                    BowlShareMac.shared.copyLink(project, in: window)
                }
            } else if !readOnly {
                menu.add(String(localized: "Share Bowl"), symbol: "person.crop.circle.badge.plus", enabled: !BowlSharing.shared.preparing.contains(project.id)) {
                    BowlShareMac.shared.share(project, in: window)
                }
            }
        }
        menu.add(String(localized: "Export Bowl"), symbol: "square.and.arrow.up") {
            ExportSheetController.export(.bowl(project.id), title: String(localized: "Export “\(project.name)”"), in: window)
        }
        menu.addSeparator()
        if !readOnly {
            menu.add(
                project.isArchived ? String(localized: "Unarchive") : String(localized: "action.archive", defaultValue: "Archive", comment: "Verb: archive the bowl; not the place"), symbol: project.isArchived ? "tray.and.arrow.up" : "archivebox",
                commandTitle: project.isArchived ? String(localized: "Unarchive Bowl") : String(localized: "Archive Bowl")
            ) {
                Archive.set(!project.isArchived, project, in: library.context)
            }
        }
        if let info, info.role == .owner, info.endingSince == nil {
            menu.add(String(localized: "Stop Sharing"), symbol: "person.2.slash", isDestructive: true) { BowlShareMac.shared.confirmStopSharing(project, in: window) }
        }
        let leaves = BowlSharing.shared.isSharedWithMe(project.id)
        menu.add(leaves ? String(localized: "Leave Bowl") : String(localized: "Delete Bowl"), symbol: leaves ? "rectangle.portrait.and.arrow.right" : "trash", isDestructive: true) {
            guard let window else { return }
            confirmDelete(project, state: state, in: window)
        }
    }
}
