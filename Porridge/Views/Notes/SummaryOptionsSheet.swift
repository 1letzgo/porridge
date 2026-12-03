import SwiftUI

/// What a meeting is summarized with: the model, for this one summary, and the template. Tapping a template starts.
struct SummaryOptionsSheet: View {
    let replacesSummary: Bool
    /// Templates shape only a meeting summary; a note or a link starts with the model alone.
    var showsTemplates = true
    /// What goes to a cloud model, for the hint.
    var material = Material.transcript
    /// Asks for the model of an enhance (a plain note's text is rewritten) instead of a summary.
    var enhances = false
    let onStart: (SummaryTemplate, SummaryModel) -> Void

    enum Material { case transcript, note, page }

    @Environment(\.dismiss) private var dismiss
    @State private var model = SummaryModel.current

    /// The default is always there, also when it still has to download.
    private var options: [(value: SummaryModel, title: String)] {
        var models = SummaryModel.available
        if !models.contains(SummaryModel.current) { models.insert(SummaryModel.current, at: 0) }
        return models.map { (value: $0, title: $0.menuTitle) }
    }

    private var hint: String? {
        switch model {
        case .cloud(let provider, _): sendsHint(to: provider)
        case .local(let local): model.isOnHand ? nil : String(localized: "The model downloads first (\(local.sizeText)).")
        }
    }

    private func sendsHint(to provider: AIProvider) -> String {
        let isOwnServer = provider == .custom
        return switch material {
        case .transcript: isOwnServer ? String(localized: "The transcript goes to your server.") : String(localized: "The transcript goes to \(provider.label).")
        case .note: isOwnServer ? String(localized: "The note goes to your server.") : String(localized: "The note goes to \(provider.label).")
        case .page: isOwnServer ? String(localized: "The page goes to your server.") : String(localized: "The page goes to \(provider.label).")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    MenuRow(title: String(localized: "Model"), selection: $model, options: options)
                    if let hint {
                        Text(hint).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !showsTemplates {
                        Button {
                            dismiss()
                            onStart(.general, model)
                        } label: {
                            if enhances {
                                Label("Enhance", systemImage: "wand.and.stars")
                            } else {
                                Label(replacesSummary ? "Summarize Again" : "Summarize", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(ChunkyButtonStyle())
                        .padding(.top, Space.s)
                    } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Template")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.brandSkyText)
                            .padding(.top, Space.s)
                            .padding(.bottom, Space.s)
                        Rectangle().fill(Look.hairline).frame(height: 0.5)
                        ForEach(SummaryTemplate.all) { template in
                            Button {
                                dismiss()
                                onStart(template, model)
                            } label: {
                                Text(template.name)
                                    .font(.body)
                                    .foregroundStyle(Color.brandNavy)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, Space.m)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(Look.hairline).frame(height: 0.5)
                        }
                    }
                    }
                    if enhances {
                        Text("AI fixes mistakes, gives the note structure and marks tasks as checkboxes. Your text is replaced; Undo brings it back.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if replacesSummary {
                        Text("This replaces the current summary; your edits to it are lost.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(Space.xl)
            }
            .background(Color.appBackground)
            .brandNavigationTitle(enhances ? String(localized: "Enhance") : replacesSummary ? String(localized: "Summarize Again") : String(localized: "Summarize"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
