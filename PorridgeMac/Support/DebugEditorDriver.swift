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
/// - `ed-seed-proof`: (test data only) "Proof Target" and "Proof Editor" (a table, a link to "Proof Target", two
///   checkboxes, an HTML link `<a href>`), the latter opened.
/// - `ed-open <title>`: the note of that title opened (Inbox).
/// - `ed-attachments`: the attachments of the text (n, offset, their attributes).
/// - `ed-attrs <text>`: the editor's attributes on the first character of that shown text (link address, block, code
///   kind, math, key, callout, escape, entity, image symbol, underline, attachment), to read what it is shown as.
/// - `ed-click <n>` / `ed-click-box <n>`: a real click, a mouse-down and mouse-up event through `NSWindow.sendEvent`,
///   on the n-th attachment or the n-th checkbox (from 1), so it goes through the attachment's view as a click with the
///   mouse does; then logs the open note, the table sheet and the Undo step.
/// - `ed-table-set <row> <column> <text>`: Done in the table sheet with that cell changed (row 0 the header).
@MainActor
enum DebugEditorDriver {
    private static func log(_ text: String) { DebugDriver.log(text) }

    static func run(_ command: String, _ argument: String, controller: MainWindowController) {
        // Each command is an event of its own for Undo (a click on a menu is one), as each key is.
        func done() {
            endOfEvent()
            log("#done \(command)")
        }
        guard ["ed-new", "ed-seed-proof", "ed-open"].contains(command) || controller.split.detail.noteDetail != nil else { log("\(command): no note open"); done(); return }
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
        case "ed-seed-proof":
            guard DataLocation.testFolder != nil else { log("ed-seed-proof: test data only"); done(); return }
            let library = Library.shared
            let target = Note()
            target.title = "Proof Target"
            target.titleIsCustom = true
            target.source = .note
            target.text = "The entry a link points to."
            library.context.insert(target)
            let note = Note()
            note.title = "Proof Editor"
            note.titleIsCustom = true
            note.source = .note
            note.text = """
            Proof editor

            | Fruit | Count |
            |---|---|
            | Apple | 1 |

            See \(EntryLinks.markdown(id: target.id, title: "Proof Target"))

            - [ ] first box
            - [ ] second box

            Visit <a href="https://example.com">the site</a> now
            """
            library.context.insert(note)
            library.save()
            controller.state.page = .inbox
            controller.state.selection = [note.id]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                log("ed-seed-proof: target \(target.id.uuidString) note \(note.id.uuidString) open=\(controller.split.detail.noteDetail?.note.title ?? "-")")
                done()
            }
        case "ed-open":
            guard let note = Library.shared.notes.first(where: { $0.title == argument }) else { log("ed-open: no note \(argument)"); done(); return }
            controller.state.page = .inbox
            controller.state.selection = [note.id]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                log("ed-open: open=\(controller.split.detail.noteDetail?.note.title ?? "-")")
                done()
            }
        case "ed-attachments":
            guard let textView = editorTextView(controller), let storage = textView.textStorage else { done(); return }
            for (n, index) in attachments(storage).enumerated() {
                let keys = storage.attributes(at: index, effectiveRange: nil).keys.map(\.rawValue).sorted().joined(separator: ",")
                log("ed-attachments \(n + 1): offset \(index) [\(keys)]")
            }
            done()
        case "ed-attrs":
            guard let textView = editorTextView(controller), let storage = textView.textStorage else { done(); return }
            let range = (textView.string as NSString).range(of: argument)
            guard range.location != NSNotFound else { log("ed-attrs: \(argument.debugDescription) not shown"); done(); return }
            let keys: [NSAttributedString.Key] = [.noteLinkURL, .noteLink, .noteBlock, .noteCodeKind, .noteMath, .noteKeyboard, .noteCallout,
                                                  .noteCalloutLabel, .noteCalloutKind, .noteEscape, .noteEntity, .noteImageSymbol, .underlineStyle, .attachment]
            let attributes = storage.attributes(at: range.location, effectiveRange: nil)
            let found = keys.compactMap { key in attributes[key].map { "\(key.rawValue)=\(String(describing: $0).prefix(60))" } }
            log("ed-attrs \(argument.debugDescription) at \(range.location): \(found.joined(separator: " "))")
            done()
        case "ed-click", "ed-click-box":
            guard let textView = editorTextView(controller), let window = textView.window else { done(); return }
            // As a click with the mouse finds it: the app in front and the window key and laid out (a click into a
            // window in the background only brings it forward; it may move and lay out as it comes forward).
            // Asked for on purpose: also in a test run (`TestDefaults.allowsActivation`).
            TestDefaults.allowsActivation = true
            NSApp.activate()
            TestDefaults.allowsActivation = false
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                click(command, argument, textView: textView, window: window, controller: controller, then: done)
            }
        case "ed-table-set":
            let pieces = argument.split(separator: " ", maxSplits: 2).map(String.init)
            guard pieces.count == 3, let row = Int(pieces[0]), let column = Int(pieces[1]), let editor = controller.split.detail.noteDetail?.debugEditor else {
                log("ed-table-set: <row> <column> <text>")
                done()
                return
            }
            let finished = editor.debugFinishTable(row: row, column: column, text: pieces[2])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                editor.flush()
                log("ed-table-set: finished=\(finished) undo=\(editor.debugTextView.undoManager?.undoActionName.debugDescription ?? "-") stored=\((controller.split.detail.noteDetail?.note.text ?? "").debugDescription)")
                done()
            }
        default:
            log("\(command): unknown")
            done()
        }
    }

    /// `ed-click` / `ed-click-box`: a mouse-down and mouse-up event at the attachment's middle, through the window.
    private static func click(_ command: String, _ argument: String, textView: NotePlatformTextView, window: NSWindow,
                              controller: MainWindowController, then done: @escaping () -> Void) {
        guard let storage = textView.textStorage, let coordinator = textView.coordinator else { done(); return }
        let all = attachments(storage)
        let candidates = command == "ed-click-box" ? all.filter { storage.attribute(.noteChecked, at: $0, effectiveRange: nil) != nil } : all
        guard let n = Int(argument), n >= 1, n <= candidates.count, let frame = coordinator.frame(ofCharacterAt: candidates[n - 1]) else {
            log("\(command): no \(argument) of \(candidates.count)")
            done()
            return
        }
        let before = controller.split.detail.noteDetail?.note.title ?? "-"
        let inView = CGPoint(x: frame.midX + textView.textContainerOrigin.x, y: frame.midY + textView.textContainerOrigin.y)
        let point = textView.convert(inView, to: nil)
        let root = window.contentView?.superview ?? window.contentView
        let hit = root?.hitTest(root?.superview?.convert(point, from: nil) ?? point)
        log("\(command) \(n): offset \(candidates[n - 1]) key=\(window.isKeyWindow) active=\(NSApp.isActive) index \(textView.characterIndexForInsertion(at: inView)) hit \(hit.map { "\(Swift.type(of: $0))" } ?? "-")")
        let time = ProcessInfo.processInfo.systemUptime
        func mouse(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = mouse(.leftMouseDown), let up = mouse(.leftMouseUp) else { done(); return }
        // The mouse-up waits in the queue for the text view's own tracking after the mouse-down.
        NSApp.postEvent(up, atStart: false)
        if window.isKeyWindow {
            window.sendEvent(down)
        } else if let hit {
            // macOS kept the app in the background: the window would take the click as the one that brings it
            // forward. The view the window's own hit test found gets it, as from the window.
            log("\(command) \(n): window not key, the event goes to \(Swift.type(of: hit)).mouseDown")
            hit.mouseDown(with: down)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let table = controller.split.detail.noteDetail?.debugEditor.debugTableSheet
            log("\(command) \(n): before=\(before.debugDescription) open=\((controller.split.detail.noteDetail?.note.title ?? "-").debugDescription) tableSheet=\(table?.shown ?? false) table=\(table?.table.map { "\($0.header) \($0.rows)" } ?? "-") undo=\(textView.undoManager?.undoActionName.debugDescription ?? "-") stored=\((controller.split.detail.noteDetail?.note.text ?? "").debugDescription)")
            done()
        }
    }

    /// The offsets of the text's attachments (tables, dividers, images, links to entries, checkboxes …), in order.
    private static func attachments(_ storage: NSTextStorage) -> [Int] {
        var found: [Int] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard value != nil else { return }
            found += Array(range.location..<NSMaxRange(range))
        }
        return found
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
