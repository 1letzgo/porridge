import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The body of a note: one text view with headings, lists, checklists and bold/italic, stored as Markdown
/// (see `NoteMarkdown`). The format bar sits above the keyboard.
struct NoteBodyEditor: View {
    @Binding var text: String
    var isEditable = true
    let controller: NoteEditorController
    /// Shown in the empty editor, under the format bar.
    var placeholder: String?
    /// iOS: as tall as its text, for a page that scrolls as a whole; that page then shows `NoteKeyboardBar` itself.
    var growsWithText = false
    /// The least height while it grows with its text (`NoteTextView.minimumGrowingHeight`).
    var minimumGrowingHeight: CGFloat = 480
    /// Room under the last line (`NoteTextView.bottomSpace`).
    var bottomSpace: CGFloat = 200

    var body: some View {
        VStack(spacing: 0) {
            // The text view shows the placeholder itself: an overlay here read `controller.isEmpty`, which the
            // editor sets while SwiftUI is updating (loading a note), and could stay over the text.
            NoteTextView(text: $text, isEditable: isEditable, controller: controller, placeholder: placeholder, growsWithText: growsWithText, minimumGrowingHeight: minimumGrowingHeight, bottomSpace: bottomSpace)
        }
        .modifier(NoteEditorPresentations(controller: controller))
        #if DEBUG
        // UI tests with `-editorProbe YES` read the note's Markdown here (the text view's value is the text as shown).
        .background(alignment: .topLeading) {
            if ProcessInfo.processInfo.arguments.contains("-editorProbe") {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier("EditorMarkdownProbe")
                    .accessibilityValue(text)
            }
        }
        #endif
        .overlay(alignment: .bottom) {
            if controller.isEditing, isEditable, !growsWithText {
                // The note screen has 16 pt of padding all around; the bar reaches out to 12 pt from the edge, 6 pt above the keyboard.
                NoteKeyboardBar(controller: controller)
                    .padding(.horizontal, -Space.xs)
                    .padding(.bottom, -10)
            }
        }
    }

}

/// One glass bar over the keyboard with fixed places (design stage 7): Aa (format) · Checklist · ⊕ Insert (with Link
/// to Entry "[[") · ✦ Rewrite (the selection, `AIRewriteView`) · Outdent · Indent · Mic (dictation, where the page
/// offers it) · Done. Like a tab bar its symbols stop growing at the largest text sizes; a long press shows them big.
struct NoteKeyboardBar: View {
    let controller: NoteEditorController
    /// Starts dictating into the note (the note page); nil leaves the mic out.
    var dictate: (() -> Void)?
    /// What Done does: the summary edited in place ends editing and keeps the text; nil only hides the keyboard.
    var done: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        // Undo and Redo get places of their own where the bar is wide enough (iPad); on the iPhone they lead the
        // "Aa" menu. ⌘Z and ⇧⌘Z work everywhere (the text view's own).
        let wide = sizeClass == .regular
        let buttons = NoteFormatButtons(controller: controller, undoInMenu: !wide)
        HStack(spacing: 0) {
            if wide {
                buttons.undoButton.barSlot("Undo", systemImage: "arrow.uturn.backward")
                buttons.redoButton.barSlot("Redo", systemImage: "arrow.uturn.forward")
            }
            buttons.formatMenu.barSlot("Format", systemImage: "textformat")
            buttons.checklistButton.barSlot("Checklist", systemImage: "checklist")
            buttons.insertMenu.barSlot("Insert", systemImage: "plus.circle")
            Button {
                controller.rewriteOrAsk()
            } label: {
                Image(systemName: "sparkles")
            }
            .foregroundStyle(Color.brandProjectText)
            .accessibilityLabel("Rewrite with AI")
            .accessibilityIdentifier("EditorRewrite")
            .barSlot("Rewrite with AI", systemImage: "sparkles")
            buttons.outdentButton.barSlot("Outdent", systemImage: "decrease.indent")
            buttons.indentButton.barSlot("Indent", systemImage: "increase.indent")
            if let dictate {
                Button(action: dictate) { Image(systemName: "mic") }
                    .accessibilityLabel("Dictate")
                    .accessibilityIdentifier("EditorDictate")
                    .barSlot("Dictate", systemImage: "mic")
            }
            Button("Done") { if let done { done() } else { controller.blur() } }
                .fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, Space.xs)
                .accessibilityIdentifier("EditorDone")
        }
        .font(.title3)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, Space.l)
        .frame(height: 52)
        .modifier(BarBackground())
        // The undo toast ("To-do made") stands above the bar, not over Done.
        .keepsUndoToastAbove()
        .transition(Motion.slide(.move(edge: .bottom).combined(with: .opacity)))
    }
}

private extension View {
    /// One place of the editor bar: the same width for each, and the large content viewer for a long press.
    func barSlot(_ title: LocalizedStringKey, systemImage: String) -> some View {
        frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }
}

@MainActor
private struct NoteFormatButtons {
    let controller: NoteEditorController
    /// Undo and Redo at the top of the "Aa" menu (the iPhone's bar has no room for them).
    var undoInMenu = false

    var undoButton: some View {
        Button { controller.undo() } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!controller.canUndo)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("EditorUndo")
    }

    var redoButton: some View {
        Button { controller.redo() } label: { Image(systemName: "arrow.uturn.forward") }
            .disabled(!controller.canRedo)
            .accessibilityLabel("Redo")
            .accessibilityIdentifier("EditorRedo")
    }

    var formatMenu: some View {
        Menu {
            if undoInMenu {
                ControlGroup {
                    Button { controller.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(!controller.canUndo)
                        .accessibilityIdentifier("EditorUndo")
                    Button { controller.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .disabled(!controller.canRedo)
                        .accessibilityIdentifier("EditorRedo")
                }
                Divider()
            }
            // The shortcuts (⌘B, ⇧⌘X, ⌥⌘1 …) are the text view's own (`NoteKeyCommands`): they work with a keyboard
            // whether this bar shows or not.
            // Two rows of three, first: the menu opens upward from the bar over the keyboard with its first items next
            // to "Aa", and is taller than the room above an iPhone's keyboard; next to "Aa" both rows are whole (the
            // headings further up scroll). Underline writes `<u>…</u>`, Markdown has none of its own.
            ControlGroup {
                Button { controller.perform(.toggleInline("**")) } label: { Label("Bold", systemImage: "bold") }
                Button { controller.perform(.toggleInline("*")) } label: { Label("Italic", systemImage: "italic") }
                Button { controller.perform(.toggleInline("<u>")) } label: { Label("Underline", systemImage: "underline") }
            }
            ControlGroup {
                Button { controller.perform(.toggleInline("~~")) } label: { Label("Strikethrough", systemImage: "strikethrough") }
                Button { controller.perform(.toggleInline("==")) } label: { Label("Highlight", systemImage: "highlighter") }
                Button { controller.perform(.toggleInline("`")) } label: { Label("Code", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
            Divider()
            Button(String(localized: "style.title", defaultValue: "Title", comment: "Text style: the largest heading; not the title of an entry")) { controller.perform(.setKind(.heading(1))) }
            Button("Heading") { controller.perform(.setKind(.heading(2))) }
            Button("Subheading") { controller.perform(.setKind(.heading(3))) }
            // `####` to `######`, kept out of the way.
            Menu("More Headings") {
                Button("Heading 4") { controller.perform(.setKind(.heading(4))) }
                Button("Heading 5") { controller.perform(.setKind(.heading(5))) }
                Button("Heading 6") { controller.perform(.setKind(.heading(6))) }
            }
            Button("Body") { controller.perform(.setKind(.paragraph)) }
            Divider()
            Button { controller.perform(.setKind(.bullet)) } label: { Label("Bulleted List", systemImage: "list.bullet") }
            Button { controller.perform(.setKind(.numbered)) } label: { Label("Numbered List", systemImage: "list.number") }
            Button { controller.perform(.setKind(.quote)) } label: { Label("Quote", systemImage: "text.quote") }
            Divider()
            // One row (the menu is taller than a phone's screen): moving lines, and a line of the list item without a
            // mark (Shift-Return with a keyboard).
            ControlGroup {
                Button { controller.perform(.moveLine(up: true)) } label: { Label("Move Line Up", systemImage: "arrow.up") }
                Button { controller.perform(.moveLine(up: false)) } label: { Label("Move Line Down", systemImage: "arrow.down") }
                Button { controller.perform(.lineInItem) } label: { Label("New Line in Item", systemImage: "arrow.turn.down.right") }
            }
        } label: {
            Text("Aa").font(.title3.weight(.semibold))
        }
        .accessibilityLabel("Format")
    }

    /// Heading, checklist, table, image, divider, quote, code: one tap puts it at the cursor.
    var insertMenu: some View {
        Menu {
            // A link on the selection (or a new one at the cursor); in a link: edit, open, copy or remove it. First: the
            // menu opens upward from the bar with its first items next to "+", and is taller than the room above an
            // iPhone's keyboard.
            let link = controller.cursorLink
            Button { controller.beginLink() } label: {
                Label(link?.isOwn == true ? "Edit Link" : "Add Link", systemImage: "link.badge.plus")
            }
            .accessibilityIdentifier("EditorAddLink")
            if link != nil {
                Button { controller.openLink() } label: { Label("Open Link", systemImage: "safari") }
                Button { controller.copyLink() } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            }
            if link?.isOwn == true {
                Button(role: .destructive) { controller.removeLink() } label: { Label("Remove Link", systemImage: "xmark.circle") }
            }
            // "[[" at the cursor: the entries to link come up above the keyboard.
            Button { controller.beginEntryLink() } label: { Label("Link to Entry [[", systemImage: "link") }
            Divider()
            let images = controller.canInsertImages
            ForEach(NoteInsertItem.allCases.filter { images || !$0.isImage }) { item in
                if item == .callout {
                    // Note, Tip, Important, Warning, Caution (`> [!note]` …).
                    Menu {
                        ForEach(NoteInsertItem.calloutKinds, id: \.kind) { callout in
                            Button { controller.perform(.insertCallout(callout.kind)) } label: { Label(callout.title, systemImage: callout.symbol) }
                        }
                    } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                } else {
                    Button { controller.insert(item) } label: { Label(item.title, systemImage: item.systemImage) }
                }
            }
            // A note template's text at the cursor.
            let templates = NoteTemplateStore.shared.templates
            if !templates.isEmpty {
                Divider()
                Menu {
                    ForEach(templates) { template in
                        Button { controller.insertTemplate(template) } label: { Label(template.name, systemImage: template.kind.symbol) }
                    }
                } label: {
                    Label("Insert Template", systemImage: "doc.on.doc")
                }
            }
        } label: {
            Image(systemName: "plus.circle")
        }
        .accessibilityLabel("Insert")
    }

    var checklistButton: some View {
        Button { controller.perform(.setKind(.checklist(checked: false))) } label: { Image(systemName: "checklist") }
            .accessibilityLabel("Checklist")
    }

    var outdentButton: some View {
        Button { controller.perform(.shift(deeper: false)) } label: { Image(systemName: "decrease.indent") }
            .accessibilityLabel("Outdent")
    }

    var indentButton: some View {
        Button { controller.perform(.shift(deeper: true)) } label: { Image(systemName: "increase.indent") }
            .accessibilityLabel("Indent")
    }
}

/// What the editor asks the screen to show: the table editor, the link sheet, the photo picker, the file importer. On the editor
/// itself, so they stay while the keyboard and its bar go away.
private struct NoteEditorPresentations: ViewModifier {
    let controller: NoteEditorController

    @State private var photo: PhotosPickerItem?

    func body(content: Content) -> some View {
        @Bindable var controller = controller
        content
            .sheet(item: $controller.tableRequest) { request in
                TableEditorView(table: request.table, isNew: request.isNew) { table, delete in
                    controller.finishTable(request, table: table, delete: delete)
                }
                .interactiveDismissDisabled()
            }
            .sheet(item: $controller.linkRequest, onDismiss: { controller.refocus() }) { request in
                LinkEditorView(request: request) { result in
                    if let result { controller.finishLink(request, text: result.text, url: result.url) } else { controller.cancelLink() }
                }
                .presentationDetents([.medium])
            }
            .sheet(item: $controller.rewriteRequest) { request in
                AIRewriteView(request: request) { text, insertBelow in
                    controller.finishRewrite(request, text: text, insertBelow: insertBelow)
                } close: {
                    controller.rewriteRequest = nil
                }
            }
            .alert("Select Text to Rewrite", isPresented: $controller.rewriteNeedsSelection) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Select the words or lines to rewrite, then tap ✦ again.")
            }
            .photosPicker(isPresented: picking(.photos), selection: $photo, matching: .images, preferredItemEncoding: .compatible)
            .fileImporter(isPresented: picking(.files), allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls { controller.insertImage(fileAt: url) }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task { @MainActor in
                    guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                    controller.insertImage(data: data, fileExtension: InlineImages.fileExtension(of: data), name: "Photo")
                }
            }
    }

    private func picking(_ source: ImagePickerSource) -> Binding<Bool> {
        Binding(get: { controller.imagePicker == source }, set: { if !$0, controller.imagePicker == source { controller.imagePicker = nil } })
    }
}
