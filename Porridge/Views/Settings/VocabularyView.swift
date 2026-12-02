import SwiftUI

/// The names and terms Porridge should spell the user's way, one per line (`VocabularyStore`). Cancel throws the
/// changes away, Save keeps them.
struct VocabularyView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = VocabularyStore.shared.text

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.xxxl) {
                    SettingsCard(title: "Names and Terms") {
                        TextEditor(text: $text)
                            .font(.body)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 260)
                            .overlay(alignment: .topLeading) {
                                if text.isEmpty {
                                    Text("One name or term per line")
                                        .foregroundStyle(.tertiary)
                                        .padding(.top, Space.s)
                                        .padding(.leading, Space.xs)
                                        .allowsHitTesting(false)
                                }
                            }
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xs)
                            .background(Color.appSecondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .accessibilityIdentifier("VocabularyText")
                        if Vocabulary.isOverLimit(text) {
                            SettingsFootnote("Only the first \(Vocabulary.maxTerms) terms are kept.", isError: true)
                        }
                        SettingsFootnote("Names and terms Porridge should spell this way in transcripts and summaries. The people invited to a meeting and the voices Porridge knows are added by themselves.")
                    }
                }
                .padding(.horizontal, Space.pageMargin)
                .padding(.vertical, Space.l)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Color.appBackground)
            .scrollDismissesKeyboard(.interactively)
            .brandNavigationTitle("Vocabulary")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        VocabularyStore.shared.save(text)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
