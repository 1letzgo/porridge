import Foundation
import SwiftData
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Makes the to-dos of "Make To-do" for one note's editor (`LineTodos`): set by the note's page on its editor's
/// controller (`NoteEditorController.lineTodoMaker`). Without one (a summary's editor) the menu has no Make To-do.
@MainActor
final class LineTodoMaker {
    let note: Note
    let context: ModelContext
    var toast: UndoToast = .shared

    init(note: Note, context: ModelContext) {
        self.note = note
        self.context = context
    }

    /// Never in saved links and files (their text never makes tasks), in Recently Deleted or a bowl seen only.
    var canMake: Bool { !note.isSaved && !note.isDeleted && !BowlSharing.shared.isReadOnly(note) }

    /// The note is a to-do: its checklist lines are subtasks (Make Separate To-do).
    var isTodo: Bool { note.isTodo }

    /// The to-dos, with the ids their links name.
    @discardableResult
    func create(_ made: [LineTodos.Made], ids: [UUID], now: Date = Date()) -> [Note] {
        let notes = zip(made, ids).map { Todos.make($0, id: $1, from: note, in: context, now: now) }
        try? context.save()
        // A time typed with the day is a reminder: the first one asks whether Porridge may notify.
        if made.contains(where: { $0.remind != nil }) { TodoReminderScheduler.shared.reminderWasSet() }
        return notes
    }

    /// Takes the to-dos away again (Undo): they were made a moment ago, nothing goes to Recently Deleted.
    func remove(_ ids: [UUID]) {
        var removed = false
        for id in ids {
            let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
            for todo in (try? context.fetch(descriptor)) ?? [] {
                context.delete(todo)
                removed = true
            }
        }
        if removed { try? context.save() }
    }

    // MARK: Undo

    /// The toast of the last Make To-do: dismissed when the editor's Undo takes it back.
    private var offerID: UUID?

    /// The editor's step of Undo takes the to-dos away with the text; Redo makes them again with the same ids.
    func registerUndo(_ made: [LineTodos.Made], ids: [UUID], with undo: UndoManager, remove: Bool) {
        undo.registerUndo(withTarget: self) { maker in
            MainActor.assumeIsolated {
                if remove {
                    maker.remove(ids)
                    if maker.toast.current?.id == maker.offerID { maker.toast.dismiss() }
                } else {
                    maker.create(made, ids: ids)
                }
                maker.registerUndo(made, ids: ids, with: undo, remove: !remove)
            }
        }
    }

    /// "To-do made" with Undo: puts the lines back and takes the to-dos away. Undo of the editor itself when nothing
    /// changed since (so Redo still knows it); else the lines found by their links. Also when the page has gone.
    func offerToast(_ target: LineTodos.Target, ids: [UUID], after markdown: String, coordinator: NoteTextCoordinator,
                    undo: UndoManager?, actionName: String) {
        let count = ids.count
        let message = count == 1 ? String(localized: "To-do made") : String(localized: "\(count) to-dos made")
        // Only the toast's Undo: the editor's own step is ⌘Z on the Mac, not a second one for the same change.
        let provider = toast.undoManagerProvider
        toast.undoManagerProvider = nil
        toast.offer(message, systemImage: "checklist") { [weak self, weak coordinator, weak undo] in
            self?.undoFromToast(target, ids: ids, after: markdown, coordinator: coordinator, undo: undo, actionName: actionName)
        }
        toast.undoManagerProvider = provider
        offerID = toast.current?.id
    }

    private func undoFromToast(_ target: LineTodos.Target, ids: [UUID], after markdown: String, coordinator: NoteTextCoordinator?,
                               undo: UndoManager?, actionName: String) {
        if let coordinator, coordinator.controller.lineTodoMaker === self, let storage = coordinator.storage {
            let current = NoteMarkdown.markdown(from: storage)
            if current == markdown, let undo, undo.canUndo, undo.undoActionName == actionName {
                undo.undo()
                remove(ids)
                return
            }
            let reverted = LineTodos.reverting(target, ids: ids, in: current)
            if reverted != current {
                coordinator.load(reverted)
                coordinator.flush()
            }
        } else {
            let reverted = LineTodos.reverting(target, ids: ids, in: note.text)
            if reverted != note.text {
                note.text = reverted
                note.updatedAt = Date()
                if note.modelContext != nil { try? context.save() }
            }
        }
        remove(ids)
    }
}

extension NoteTextCoordinator {
    /// What "Make To-do" would make of the cursor's line or the selection; nil where it is not offered (no maker, a
    /// saved link or file, an editor that cannot be written to, nothing to make there).
    func lineTodoTarget() -> LineTodos.Target? {
        guard let textView, textView.isEditable, let storage, let maker = controller.lineTodoMaker, maker.canMake else { return nil }
        let selection = textView.selectedRange
        guard selection.location + selection.length <= storage.length else { return nil }
        let markdown = NoteMarkdown.markdown(from: storage)
        let start = lineTodoOffset(of: selection.location, in: storage, afterMark: true)
        let end = selection.length > 0 ? lineTodoOffset(of: selection.location + selection.length, in: storage, afterMark: false) : start
        return LineTodos.target(in: markdown, selection: min(start, end)..<max(start, end), inTodo: maker.isTodo)
    }

    /// Makes the to-dos and puts their links in place of the lines: one step of Undo ("Make To-do") that takes the
    /// to-dos away with the text, and the toast "To-do made". Returns the to-dos.
    @discardableResult
    func makeLineTodos(now: Date = Date()) -> [Note] {
        guard let textView, let storage, let maker = controller.lineTodoMaker, let target = lineTodoTarget() else { return [] }
        let markdown = NoteMarkdown.markdown(from: storage)
        let ids = target.items.map { _ in UUID() }
        let made = target.items.map { LineTodos.made($0, now: now) }
        let links = zip(ids, made).map { EntryLinks.markdown(id: $0, title: $1.title) }
        guard let result = LineTodos.applying(target, links: links, to: markdown) else { return [] }
        let actionName = target.menuTitle
        let undo = textView.undoManager
        #if os(macOS)
        textView.breakUndoCoalescing()
        #endif
        undo?.beginUndoGrouping()
        let notes = maker.create(made, ids: ids, now: now)
        if let undo { maker.registerUndo(made, ids: ids, with: undo, remove: true) }
        let attributed = NoteMarkdown.attributed(from: result.markdown)
        let cursor = min(NoteMarkdown.attributed(from: String(result.markdown.prefix(result.end))).length, attributed.length)
        swapContents(to: attributed, selection: NSRange(location: cursor, length: 0), actionName: actionName, undoManager: undo)
        undo?.endUndoGrouping()
        undo?.setActionName(actionName)
        updateUndoState()
        maker.offerToast(target, ids: ids, after: NoteMarkdown.markdown(from: storage), coordinator: self, undo: undo, actionName: actionName)
        return notes
    }

    /// A place in the view as a character offset in the Markdown (as `cursorOffset`); `afterMark`: at the start of a
    /// heading or quote, after its hidden "# " or "> ".
    private func lineTodoOffset(of location: Int, in storage: NSTextStorage, afterMark: Bool) -> Int {
        if location >= storage.length { return NoteMarkdown.markdown(from: storage).count }
        let before = NoteMarkdown.markdown(from: storage.attributedSubstring(from: NSRange(location: 0, length: location)), openEnded: true).count
        let paragraph = paragraphRange(at: location)
        guard afterMark, location == paragraph.location else { return before }
        let (kind, _) = kind(of: paragraph)
        guard kind == .quote || kind.headingLevel > 0 else { return before }
        return before + NoteBlock(kind: kind, indent: 0, text: "", marker: listMark(of: paragraph).marker).mark(number: 1).count
    }
}
