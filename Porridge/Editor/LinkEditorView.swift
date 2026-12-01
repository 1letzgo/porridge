import SwiftUI

/// Add Link… and Edit Link…: the text of the link and its address. An address without a scheme gets `https://`
/// (`NoteLinks.normalized`). The same view on iOS (a sheet) and the Mac (a sheet of the window).
struct LinkEditorView: View {
    let request: LinkEditRequest
    /// Done: the text and the address as typed; nil: cancelled. Remove Link: an empty address.
    let finish: (_ result: (text: String, url: String)?) -> Void

    @State private var text: String
    @State private var url: String
    @FocusState private var focus: Field?

    private enum Field { case text, url }

    init(request: LinkEditRequest, finish: @escaping (_ result: (text: String, url: String)?) -> Void) {
        self.request = request
        self.finish = finish
        _text = State(initialValue: request.text)
        _url = State(initialValue: request.url)
    }

    private var canSave: Bool { !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { finish(nil) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text(request.isEdit ? "Edit Link" : "Add Link").font(.headline)
                Spacer()
                Button(request.isEdit ? "Save" : "Add") { finish((text, url)) }
                    .fontWeight(.semibold)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .accessibilityIdentifier("LinkDone")
            }
            .padding()
            Divider()
            VStack(alignment: .leading, spacing: Space.m) {
                TextField("Text", text: $text, prompt: Text("Text to show"))
                    .focused($focus, equals: .text)
                    .accessibilityIdentifier("LinkText")
                TextField("URL", text: $url, prompt: Text("example.com"))
                    .focused($focus, equals: .url)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    #endif
                    .onSubmit { if canSave { finish((text, url)) } }
                    .accessibilityIdentifier("LinkURL")
                if request.isEdit {
                    Button(role: .destructive) { finish((text, "")) } label: { Label("Remove Link", systemImage: "xmark.circle") }
                        .padding(.top, Space.xs)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding()
            Spacer(minLength: 0)
        }
        .onAppear { focus = request.text.isEmpty ? .text : .url }
        #if os(macOS)
        .frame(width: 400, height: request.isEdit ? 210 : 170)
        #endif
    }
}
