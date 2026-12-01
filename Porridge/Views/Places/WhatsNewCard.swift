import SwiftUI

/// The one-time "What's New" card at the top of Today (`WhatsNew`): the places with "+" beside the tab bar, Details,
/// Search or Ask with the chat button, Triage, the Inbox swipes, the selection bar, Today showing what is open. "Got It" or × puts it away for
/// good (on this device).
struct WhatsNewCard: View {
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Label(WhatsNew.title, systemImage: "sparkles")
                    .font(.cardTitle)
                    .foregroundStyle(Color.brandNavy)
                Spacer(minLength: Space.s)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -Space.m)
                .accessibilityLabel("Close What’s New")
            }
            ForEach(WhatsNew.items(mac: false), id: \.self) { item in
                HStack(alignment: .top, spacing: Space.m) {
                    SymbolImage(item.symbol, textStyle: .subheadline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.brandSkyText)
                        .frame(minWidth: 22)
                        .fixedSize()
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Text(item.text).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button("Got It", action: onDismiss)
                .buttonStyle(ChunkyButtonStyle())
                .accessibilityIdentifier("WhatsNewDone")
        }
        .padding(Space.cardPadding)
        .background(Color.brandSky.opacity(0.1), in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("WhatsNew")
    }
}
