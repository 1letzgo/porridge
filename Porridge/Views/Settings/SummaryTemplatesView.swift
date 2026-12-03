import SwiftUI

/// The user's own meeting templates: a name and what the summary should look at. Built like the note templates
/// (`NoteTemplatesView`): tap to edit, swipe to delete, "+" for a new one.
struct SummaryTemplatesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var templates = SummaryTemplate.custom
    @State private var editing: SummaryTemplateDraft?
    @State private var deleting: SummaryTemplate?

    var body: some View {
        NavigationStack {
            List {
                if !templates.isEmpty {
                    Section {
                        ForEach(templates) { template in
                            row(template)
                                .lastInSection(template.id == templates.last?.id)
                        }
                    } header: {
                        ListHeader(title: String(localized: "Summary Templates"), count: templates.count, tint: .brandNavy, isFirst: true)
                    }
                }
            }
            .cardList()
            .overlay {
                if templates.isEmpty {
                    EmptyStateView(
                        title: String(localized: "No Templates"),
                        message: String(localized: "Your own templates tell the summary what to look at, for example “Note every price that is mentioned”. Tap + to make one.")
                    )
                }
            }
            .alert(
                "Delete “\(deleting?.name ?? "")”?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { template in
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    templates.removeAll { $0.id == template.id }
                    SummaryTemplate.custom = templates
                }
            } message: { _ in
                Text("This cannot be undone.")
            }
            .brandNavigationTitle(String(localized: "Summary Templates"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editing = SummaryTemplateDraft(template: SummaryTemplate(id: UUID().uuidString, name: "", focus: "", sections: nil), isNew: true)
                    } label: {
                        Label("New Template", systemImage: "plus")
                    }
                    .accessibilityIdentifier("AddSummaryTemplate")
                }
            }
            .sheet(item: $editing) { draft in
                TemplateEditor(draft: draft) { saved in
                    if let index = templates.firstIndex(where: { $0.id == saved.id }) {
                        templates[index] = saved
                    } else {
                        templates.append(saved)
                    }
                    SummaryTemplate.custom = templates
                }
            }
        }
        // A sheet: its empty view centers in the sheet, whatever page opened it.
        .emptyStateSheet()
    }

    private func row(_ template: SummaryTemplate) -> some View {
        Button { editing = SummaryTemplateDraft(template: template, isNew: false) } label: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(template.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(template.focus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardListRow()
        // No row icon here: the line between rows starts with the text.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deleting = template } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button { editing = SummaryTemplateDraft(template: template, isNew: false) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
            Divider()
            Button(role: .destructive) { deleting = template } label: { Label("Delete", systemImage: "trash") }
        }
        .accessibilityIdentifier("SummaryTemplate-\(template.name)")
    }
}

/// What the editor works on: a new template or one that exists.
private struct SummaryTemplateDraft: Identifiable {
    let id = UUID()
    var template: SummaryTemplate
    var isNew: Bool
}

/// A summary template's name and what the summary should look at. Cancel throws the changes away, Save keeps them.
private struct TemplateEditor: View {
    let onSave: (SummaryTemplate) -> Void
    private let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var template: SummaryTemplate

    init(draft: SummaryTemplateDraft, onSave: @escaping (SummaryTemplate) -> Void) {
        self.onSave = onSave
        isNew = draft.isNew
        _template = State(initialValue: draft.template)
    }

    private var canSave: Bool {
        !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !template.focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.xxxl) {
                    SettingsCard(title: String(localized: "Template")) {
                        TextField("Name", text: $template.name)
                            .brandField()
                    }
                    SettingsCard(title: String(localized: "Focus")) {
                        TextEditor(text: $template.focus)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 140)
                            .overlay(alignment: .topLeading) {
                                if template.focus.isEmpty {
                                    Text("What should the summary look at?")
                                        .foregroundStyle(.tertiary)
                                        .padding(.top, Space.s)
                                        .padding(.leading, Space.xs)
                                        .allowsHitTesting(false)
                                }
                            }
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xs)
                            .background(Color.appSecondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, Space.pageMargin)
                .padding(.vertical, Space.l)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Color.appBackground)
            .scrollDismissesKeyboard(.interactively)
            .brandNavigationTitle(isNew ? String(localized: "New Template") : String(localized: "Edit Template"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(template)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
        }
    }
}
