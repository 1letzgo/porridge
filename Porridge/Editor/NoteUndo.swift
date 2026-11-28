import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Undo and Redo of the changes the editor makes itself (a new list item on Return, new numbers, a ticked box, a
/// moved line, a kind, a block): each is one step of the text view's own Undo, beside its typing steps, so ⌘Z takes
/// back just that change and the steps recorded before it stay. A step keeps only the part of the text that changed
/// (`NoteUndo.changedRanges`), never a copy of a long note.
extension NoteTextCoordinator {
    /// Runs `change` (an edit of the storage the editor makes itself) as one step of Undo named `actionName`
    /// ("Undo Move Line" in the Mac's Edit menu). Nested calls belong to the outermost: Return in a numbered list
    /// and its renumbering are one step. Nothing is recorded when nothing changed, or while Undo or Redo runs.
    func withStructuralUndo(_ actionName: String, _ change: () -> Void) {
        guard structuralUndoDepth == 0, let storage, let textView, let undo = textView.undoManager,
              undo.isUndoRegistrationEnabled, !undo.isUndoing, !undo.isRedoing else {
            change()
            return
        }
        let before = NSAttributedString(attributedString: storage)
        let selection = textView.selectedRange
        let typing = textView.typingAttributes
        #if os(macOS)
        textView.breakUndoCoalescing()
        #endif
        structuralUndoDepth += 1
        change()
        structuralUndoDepth -= 1
        registerWholeTextUndo(before: before, selection: selection, actionName: actionName, typing: typing)
        #if os(macOS)
        // Typing after this is a step of its own, not more of the typing before it.
        textView.breakUndoCoalescing()
        #endif
    }

    /// The text view's Undo changed (a step recorded, undone or redone): the editor bar's Undo and Redo follow it,
    /// and a text brought back by Undo or Redo is written to the note.
    func observeUndo() {
        let names: [Notification.Name] = [.NSUndoManagerCheckpoint, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup]
        for name in names {
            appObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let replayed = note.name == .NSUndoManagerDidUndoChange || note.name == .NSUndoManagerDidRedoChange
                let manager = note.object as AnyObject?
                MainActor.assumeIsolated {
                    guard let self, let undo = self.textView?.undoManager, manager === undo else { return }
                    if replayed { self.commit() }
                    self.updateUndoState()
                }
            })
        }
    }

    /// Whether there is something to undo or redo in this editor, for the editor bar.
    func updateUndoState() {
        let undo = textView?.undoManager
        let canUndo = textView?.isEditable == true && undo?.canUndo == true
        let canRedo = textView?.isEditable == true && undo?.canRedo == true
        if controller.canUndo != canUndo { controller.canUndo = canUndo }
        if controller.canRedo != canRedo { controller.canRedo = canRedo }
    }

    /// The editor bar's Undo and Redo: the text view's own.
    func undo() {
        guard let undo = textView?.undoManager, undo.canUndo else { return }
        undo.undo()
        updateUndoState()
    }

    func redo() {
        guard let undo = textView?.undoManager, undo.canRedo else { return }
        undo.redo()
        updateUndoState()
    }

    /// Undo or Redo is replaying a step: the editing rules (markers, shortcuts, numbers) stay out of it.
    var isReplayingUndo: Bool {
        guard let undo = textView?.undoManager else { return false }
        return undo.isUndoing || undo.isRedoing
    }

    /// An edit the editor made itself (a link chosen after "[[", a template put in, a paste, see also
    /// `withStructuralUndo`) as one step of Undo: undoing it brings back the text and selection from before, so the
    /// steps recorded before it (typing, a rewrite) still fit and are not thrown away. Call after the edit, with the
    /// text and selection from before it. Only the changed part is kept.
    /// - Parameter typing: the typing attributes from before, put back when Undo leaves the cursor on an empty last line
    ///   (it has no characters to read its kind from).
    func registerWholeTextUndo(before old: NSAttributedString, selection oldSelection: NSRange, actionName: String,
                               typing: [NSAttributedString.Key: Any]? = nil) {
        guard let storage, let undo = textView?.undoManager, undo.isUndoRegistrationEnabled else { return }
        guard let (oldRange, newRange) = NoteUndo.changedRanges(from: old, to: storage) else { return }
        registerUndoStep(range: newRange, piece: old.attributedSubstring(from: oldRange), selection: oldSelection, actionName: actionName,
                         typing: typing, undo: undo)
    }

    /// Puts `replacement` in place of `range` as one step of Undo named `actionName`, when the editor knows the part it
    /// changes (a span formatted as it is typed): only that part is kept, nothing of the rest is compared or copied
    /// (a key in a long note stays quick). Like `withStructuralUndo` otherwise (inside one, it belongs to that step).
    func replaceAsUndoStep(_ range: NSRange, with replacement: NSAttributedString, actionName: String, then: () -> Void = {}) {
        guard let storage, let textView else { return }
        let old = storage.attributedSubstring(from: range)
        let selection = textView.selectedRange
        let typing = textView.typingAttributes
        let records = structuralUndoDepth == 0 && textView.undoManager.map { $0.isUndoRegistrationEnabled && !$0.isUndoing && !$0.isRedoing } == true
        #if os(macOS)
        if records { textView.breakUndoCoalescing() }
        #endif
        isAdjusting = true
        storage.replaceCharacters(in: range, with: replacement)
        isAdjusting = false
        then()
        guard records, let undo = textView.undoManager else { return }
        registerUndoStep(range: NSRange(location: range.location, length: replacement.length), piece: old, selection: selection, actionName: actionName,
                         typing: typing, undo: undo)
        #if os(macOS)
        textView.breakUndoCoalescing()
        #endif
    }

    private func registerUndoStep(range: NSRange, piece: NSAttributedString, selection: NSRange, actionName: String,
                                  typing: [NSAttributedString.Key: Any]?, undo: UndoManager) {
        undoStepsManager = undo
        undo.registerUndo(withTarget: self) { coordinator in
            MainActor.assumeIsolated {
                coordinator.replayUndoStep(range: range, piece: piece, selection: selection, actionName: actionName, typing: typing, undo: undo)
            }
        }
        undo.setActionName(actionName)
    }

    /// Puts `piece` in place of `range` (one step of Undo or Redo), records the opposite step and writes the note. The
    /// typing attributes of the state brought back come back too, as long as the cursor stays there: Redo of a span
    /// formatted as typed types on without its format, as after the format itself; a heading made from a typed Setext
    /// underline leaves the cursor on an empty last line that Redo must not make a heading.
    private func replayUndoStep(range: NSRange, piece: NSAttributedString, selection: NSRange, actionName: String,
                                typing: [NSAttributedString.Key: Any]?, undo: UndoManager) {
        guard let storage, let textView, NSMaxRange(range) <= storage.length else { return }
        let current = storage.attributedSubstring(from: range)
        let currentSelection = textView.selectedRange
        let currentTyping = textView.typingAttributes
        isAdjusting = true
        storage.replaceCharacters(in: range, with: piece)
        isAdjusting = false
        let location = min(selection.location, storage.length)
        textView.selectedRange = NSRange(location: location, length: min(selection.length, storage.length - location))
        if let typing, textView.selectedRange.length == 0 {
            // What is typed next is what it was in that state: after a span formatted as typed not the span's format
            // (`typingOverride`), on an empty last line its kind.
            textView.typingAttributes = typing
            typingOverride = (location, typing)
        }
        resetTypingAttributes()
        updateEmpty()
        textView.didRestyle()
        // The note gets the text as it is shown now.
        flush()
        registerUndoStep(range: NSRange(location: range.location, length: piece.length), piece: current, selection: currentSelection, actionName: actionName,
                         typing: currentTyping, undo: undo)
    }
}

enum NoteUndo {
    /// The smallest ranges that differ between two texts, in characters and attributes: `old` in `old`, `new` in
    /// `new`; nil when both are the same. Attachments count as the same when they are of one class and the rest of
    /// their attributes (ticked or not, a block's source, a link's entry) agree: a text loaded again (a moved line)
    /// does not count as changed everywhere.
    static func changedRanges(from old: NSAttributedString, to new: NSAttributedString) -> (old: NSRange, new: NSRange)? {
        let a = old.string as NSString, b = new.string as NSString
        let la = a.length, lb = b.length
        var bufferA = [unichar](repeating: 0, count: la), bufferB = [unichar](repeating: 0, count: lb)
        a.getCharacters(&bufferA, range: NSRange(location: 0, length: la))
        b.getCharacters(&bufferB, range: NSRange(location: 0, length: lb))
        let limit = min(la, lb)
        var prefix = 0
        while prefix < limit, bufferA[prefix] == bufferB[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, bufferA[la - 1 - suffix] == bufferB[lb - 1 - suffix] { suffix += 1 }

        // The same letters may carry other attributes (a kind, a tick, bold).
        var i = 0
        while i < prefix {
            var ra = NSRange(), rb = NSRange()
            let da = old.attributes(at: i, effectiveRange: &ra)
            let db = new.attributes(at: i, effectiveRange: &rb)
            guard same(da, db) else { break }
            i = min(NSMaxRange(ra), NSMaxRange(rb))
        }
        prefix = min(prefix, i)
        suffix = min(suffix, limit - prefix)
        var j = 0
        while j < suffix {
            var ra = NSRange(), rb = NSRange()
            let ia = la - 1 - j, ib = lb - 1 - j
            let da = old.attributes(at: ia, effectiveRange: &ra)
            let db = new.attributes(at: ib, effectiveRange: &rb)
            guard same(da, db) else { break }
            j += min(ia - ra.location, ib - rb.location) + 1
        }
        suffix = min(suffix, j)
        let oldRange = NSRange(location: prefix, length: la - prefix - suffix)
        let newRange = NSRange(location: prefix, length: lb - prefix - suffix)
        if oldRange.length == 0, newRange.length == 0 { return nil }
        return (oldRange, newRange)
    }

    private static func same(_ a: [NSAttributedString.Key: Any], _ b: [NSAttributedString.Key: Any]) -> Bool {
        if a.isEmpty, b.isEmpty { return true }
        guard a.count == b.count else { return false }
        guard let attachmentA = a[.attachment], let attachmentB = b[.attachment] else {
            return (a as NSDictionary).isEqual(to: b)
        }
        guard type(of: attachmentA) == type(of: attachmentB) else { return false }
        var a = a, b = b
        a[.attachment] = nil
        b[.attachment] = nil
        return (a as NSDictionary).isEqual(to: b)
    }
}
