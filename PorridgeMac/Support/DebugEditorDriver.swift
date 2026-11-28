#if DEBUG
import AppKit

/// The debug driver's commands for the note editor (`DebugDriver`, `ed-…`): they work the real editor of the open note
/// as a user does, without keyboard or mouse access. Keys go through the text view's own way in (`insertText` for
/// characters, `doCommand(by:)` for Return, Tab, Backspace, a key event for Shift-Return), one key per turn of the run
/// loop so each is a key of its own for Undo; commands go by their selectors up the responder chain from the text view
/// (as the Format menu and the format bar send them); after each key an event goes through the app's event loop, which
/// closes that key's Undo group as after a real key. Each command logs what it did and ends with `#done <command>`.
/// Not part of release builds.
///
/// - `ed-new`: a new note (File › New Note), its body focused.
/// - `ed-focus`: the body focused, the cursor at its end.
/// - `ed-type <text>`: types it; `\n` Return, `\t` Tab, `\T` Shift-Tab, `\S` Shift-Return, `\b` Backspace, `\\` a backslash.
/// - `ed-select <text>` / `ed-cursor <text>` / `ed-cursor-start <text>` / `ed-cursor-end`: the selection (first place shown).
/// - `ed-sel <selector:>`: a command by its selector (`toggleBold:`, `toggleUnderline:`, `editLink:`, `moveLineUp:` …).
/// - `ed-undo` / `ed-redo`: Edit › Undo and Redo (the names of the steps logged).
/// - `ed-link <text>|<url>`: Done in the link sheet that `ed-sel editLink:` opened.
/// - `ed-callout <kind>`: Insert › Callout › Note … Caution.
/// - `ed-check <n>`: a click on the n-th checkbox (from 1).
/// - `ed-state`: the shown text, the Markdown of the editor and of the note, the selection, the names of Undo and Redo.
/// - `ed-shot <path.png>`: the window, and the editor alone at `<path>-editor.png` (the views' own drawing); logs the
///   window's number for the window server's picture (`screencapture -l <number>`), which shows attachments as drawn.
/// - `ed-views`: the text view's views (the views of attachments among them).
@MainActor
enum DebugEditorDriver {
    private static func log(_ text: String) { DebugDriver.log(text) }

    static func run(_ command: String, _ argument: String, controller: MainWindowController) {
        // Each command is an event of its own for Undo (a click on a menu is one), as each key is.
        func done() {
            endOfEvent()
            log("#done \(command)")
        }
        guard command == "ed-new" || controller.split.detail.noteDetail != nil else { log("\(command): no note open"); done(); return }
        switch command {
        case "ed-new":
            controller.newNote(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let editor = controller.split.detail.noteDetail?.debugEditor else { log("ed-new: no editor"); done(); return }
                focus(editor.debugTextView)
                log("ed-new: note \(controller.split.detail.noteDetail?.note.id.uuidString ?? "-")")
                done()
            }
        case "ed-focus":
            let textView = editorTextView(controller)
            focus(textView)
            textView?.setSelectedRange(NSRange(location: textView?.string.utf16.count ?? 0, length: 0))
            done()
        case "ed-type":
            guard let textView = editorTextView(controller) else { done(); return }
            type(keys(argument), into: textView) {
                log("ed-type: \(argument.debugDescription) → shown \(textView.string.debugDescription)")
                done()
            }
        case "ed-select", "ed-cursor", "ed-cursor-start":
            guard let textView = editorTextView(controller) else { done(); return }
            let range = (textView.string as NSString).range(of: argument)
            if range.location == NSNotFound {
                log("\(command): \(argument.debugDescription) not shown")
            } else {
                let location = command == "ed-cursor" ? NSMaxRange(range) : range.location
                textView.setSelectedRange(command == "ed-select" ? range : NSRange(location: location, length: 0))
                log("\(command): \(textView.selectedRange())")
            }
            done()
        case "ed-cursor-end":
            guard let textView = editorTextView(controller) else { done(); return }
            textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
            done()
        case "ed-sel":
            guard let textView = editorTextView(controller) else { done(); return }
            let performed = textView.tryToPerform(Selector(argument), with: nil)
            // A command may answer later (a sheet, a renumbering): its state after a turn of the run loop.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                log("ed-sel \(argument): performed=\(performed) undo=\(textView.undoManager?.undoActionName.debugDescription ?? "-") sheet=\(textView.window?.attachedSheet != nil || textView.window?.contentViewController?.presentedViewControllers?.isEmpty == false)")
                done()
            }
        case "ed-undo", "ed-redo":
            guard let textView = editorTextView(controller), let undo = textView.undoManager else { done(); return }
            let name = command == "ed-undo" ? undo.undoActionName : undo.redoActionName
            let possible = command == "ed-undo" ? undo.canUndo : undo.canRedo
            // As Edit › Undo sends it: up the responder chain from the text view (the window answers with its manager).
            let selector = command == "ed-undo" ? Selector(("undo:")) : Selector(("redo:"))
            if possible, !textView.tryToPerform(selector, with: nil) {
                if command == "ed-undo" { undo.undo() } else { undo.redo() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                log("\(command): step \(name.debugDescription) possible=\(possible) → shown \(textView.string.debugDescription)")
                done()
            }
        case "ed-link":
            let pieces = argument.components(separatedBy: "|")
            guard pieces.count == 2, let editor = controller.split.detail.noteDetail?.debugEditor else { log("ed-link: <text>|<url>"); done(); return }
            let finished = editor.debugFinishLink(text: pieces[0], url: pieces[1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                log("ed-link: finished=\(finished) undo=\(editor.debugTextView.undoManager?.undoActionName.debugDescription ?? "-")")
                done()
            }
        case "ed-callout":
            guard let editor = controller.split.detail.noteDetail?.debugEditor else { done(); return }
            // The Insert menu's Callout › <kind>: focus, then the command.
            editor.focus()
            editor.controller.perform(.insertCallout(argument))
            log("ed-callout \(argument): undo=\(editor.debugTextView.undoManager?.undoActionName.debugDescription ?? "-")")
            done()
        case "ed-check":
            guard let textView = editorTextView(controller), let coordinator = textView.coordinator, let storage = textView.textStorage else { done(); return }
            var boxes: [Int] = []
            storage.enumerateAttribute(.noteChecked, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
                guard value != nil else { return }
                for index in range.location..<NSMaxRange(range) where storage.attribute(.attachment, at: index, effectiveRange: nil) != nil { boxes.append(index) }
            }
            guard let n = Int(argument), n >= 1, n <= boxes.count, let frame = coordinator.frame(ofCharacterAt: boxes[n - 1]) else {
                log("ed-check: no box \(argument) of \(boxes.count)")
                done()
                return
            }
            // Where a click on the box lands (`NotePlatformTextView.mouseDown` asks the coordinator the same).
            let ticked = coordinator.toggleCheckbox(near: boxes[n - 1], at: CGPoint(x: frame.midX, y: frame.midY))
            log("ed-check \(n): ticked=\(ticked) undo=\(textView.undoManager?.undoActionName.debugDescription ?? "-")")
            done()
        case "ed-state":
            guard let detail = controller.split.detail.noteDetail, let textView = editorTextView(controller), let storage = textView.textStorage else { done(); return }
            let editorMarkdown = NoteMarkdown.markdown(from: storage)
            detail.debugEditor.flush()
            let undo = textView.undoManager
            log("ed-state shown=\(textView.string.debugDescription)")
            log("ed-state markdown=\(editorMarkdown.debugDescription)")
            log("ed-state stored=\(detail.note.text.debugDescription)")
            log("ed-state selection=\(textView.selectedRange()) undo=\(undo?.undoActionName.debugDescription ?? "-") redo=\(undo?.redoActionName.debugDescription ?? "-")")
            done()
        case "ed-views":
            // The views the text view draws attachments in (TextKit 2's view providers) and its layout's fragments.
            guard let textView = editorTextView(controller) else { done(); return }
            func list(_ view: NSView, _ depth: Int) {
                log(String(repeating: "  ", count: depth) + "\(Swift.type(of: view)) \(view.frame) hidden=\(view.isHidden)")
                for sub in view.subviews { list(sub, depth + 1) }
            }
            list(textView, 0)
            done()
        case "ed-shot":
            guard let textView = editorTextView(controller) else { done(); return }
            shot(controller.window?.contentView?.superview ?? controller.window?.contentView, argument)
            shot(textView.enclosingScrollView, (argument as NSString).deletingPathExtension + "-editor.png")
            // The window server's own picture of the window: `screencapture -l <number>`.
            log("ed-shot window=\(controller.window?.windowNumber ?? 0)")
            done()
        default:
            log("\(command): unknown")
            done()
        }
    }

    private static func editorTextView(_ controller: MainWindowController) -> NotePlatformTextView? {
        let textView = controller.split.detail.noteDetail?.debugEditor.debugTextView
        if textView == nil { log("no editor") }
        return textView
    }

    private static func focus(_ textView: NotePlatformTextView?) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: Keys

    private enum Key {
        case text(String)
        case command(Selector)
        case shiftReturn
    }

    private static func keys(_ text: String) -> [Key] {
        var result: [Key] = []
        var escaped = false
        for character in text {
            if escaped {
                escaped = false
                switch character {
                case "n": result.append(.command(#selector(NSResponder.insertNewline(_:))))
                case "t": result.append(.command(#selector(NSResponder.insertTab(_:))))
                case "T": result.append(.command(#selector(NSResponder.insertBacktab(_:))))
                case "b": result.append(.command(#selector(NSResponder.deleteBackward(_:))))
                case "S": result.append(.shiftReturn)
                default: result.append(.text(String(character)))
                }
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(.text(String(character)))
            }
        }
        return result
    }

    /// One key per turn of the run loop: the text view's Undo groups by event as with real typing.
    private static func type(_ keys: [Key], into textView: NotePlatformTextView, then finish: @escaping () -> Void) {
        guard let key = keys.first else { finish(); return }
        switch key {
        case .text(let text):
            textView.insertText(text, replacementRange: textView.selectedRange())
        case .command(let selector):
            textView.doCommand(by: selector)
        case .shiftReturn:
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: textView.window?.windowNumber ?? 0, context: nil, characters: "\r",
                                            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                textView.keyDown(with: event)
            }
        }
        endOfEvent()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { type(Array(keys.dropFirst()), into: textView, then: finish) }
    }

    /// AppKit closes the Undo group of an event once the event is handled (`groupsByEvent`), not on a turn of the run
    /// loop: an application-defined event goes through the event loop after each key, so each key's changes are a
    /// group of their own, as with real keys (else a whole typed text would be one step of Undo).
    private static func endOfEvent() {
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, subtype: 0, data1: 0, data2: 0) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    // MARK: Pictures

    private static func shot(_ view: NSView?, _ path: String) {
        guard let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { log("ed-shot: no view"); return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            log("ed-shot: \(path)")
        } catch {
            log("ed-shot: \(error.localizedDescription)")
        }
    }
}
#endif
