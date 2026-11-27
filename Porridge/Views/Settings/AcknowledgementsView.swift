import SwiftUI

/// The Settings row that opens the list (pushed onto the Settings page).
struct AcknowledgementsRow: View {

    @Environment(\.openListPage) private var openListPage

    var body: some View {
        SettingsLinkRow(title: "Acknowledgements") { openListPage(.acknowledgements) }
            .accessibilityIdentifier("SettingsAcknowledgements")
    }
}

struct AcknowledgementsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.usesSystemBars) private var usesSystemBars
    private let list = Acknowledgements.bundled
    /// Entries whose license text is open.
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    SettingsFootnote("Porridge is built with these open source packages and models. Thank you to everyone who made them.")
                    ForEach(list.sections) { section in
                        sectionView(section)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.appBackground)
        .brandNavigationTitle("Acknowledgements")
        // Our own bar (ChromeBar) replaces the system one, as in Settings (the iPad's Settings sheet keeps the system's).
        .toolbar(usesSystemBars ? .automatic : .hidden, for: .navigationBar)
    }

    /// A group as a Settings section: bold title over a hairline, rows separated by hairlines.
    private func sectionView(_ section: Acknowledgements.Section) -> some View {
        SettingsCard(title: section.title) {
            ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { CardDivider() }
                entryView(entry)
            }
        }
    }

    private func entryView(_ entry: Acknowledgements.Entry) -> some View {
        let isOpen = expanded.contains(entry.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    if isOpen { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.body)
                        Text([entry.version, entry.license].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Hides the license" : "Shows the license")

            if isOpen {
                if let url = URL(string: entry.url) {
                    Link(entry.url, destination: url)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(list.licenses[entry.text] ?? "")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .flatPanel(.secondary, padding: 12)
            }
        }
    }
}
