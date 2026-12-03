import SwiftUI

// MARK: - Today's cards

/// The head of today's card ("From Yesterday 2", "Still Open Today 2"): its symbol, title and count, "Hide" on the
/// right (until tomorrow, on this device). VoiceOver reads the card as "From Yesterday, 2 to-dos" with the actions
/// of its buttons.
struct TodayCardHead: View {
    let card: TodayPlan.Card
    var onMain: () -> Void
    var onHide: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The largest text sizes: the title on lines of its own, whole words, the symbol, count and Hide under it
                // (beside them the title broke inside its words, "Fro/m/Yes-/ter-/day").
                // The symbol goes with them: beside it the line was too short for "from Earlier" ("Ear-/lier").
                VStack(alignment: .leading, spacing: Space.s) {
                    title
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        symbol
                        count
                        Spacer(minLength: Space.s)
                        hide
                    }
                }
            } else {
                HStack(spacing: Space.s) {
                    symbol
                    title
                    count
                    Spacer(minLength: Space.s)
                    hide
                }
            }
        }
        // Today's list keeps no 44 pt rows of its own (free time is lower, `TimelineGapRow`): 44 pt with its insets, as before.
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "\(card.title), \(card.notes.count) to-dos"))
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: Text(card.mainTitle), onMain)
        .accessibilityAction(named: Text("Hide"), onHide)
        .accessibilityIdentifier("TodayCard")
        .listRowInsets(EdgeInsets(top: Space.m, leading: Space.pageMargin, bottom: Space.xs, trailing: Space.pageMargin))
        .listRowSeparator(.hidden)
        .listRowBackground(TodayCardWash(kind: card.kind, edge: .top))
        .selectionDisabled()
    }

    private var symbol: some View {
        Image(systemName: card.systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy.readable)
    }

    private var title: some View {
        Text(card.title)
            .font(.cardTitle)
            .foregroundStyle(.primary)
    }

    private var count: some View {
        Text("\(card.notes.count)")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private var hide: some View {
        Button("Hide", action: onHide)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityIdentifier("TodayCardHide")
    }
}

/// The buttons under a card's to-dos: the main one ("Move to Today", "Move to Tomorrow") as a sky wash, and the menu
/// of other days ("Pick a Day": Tomorrow, This Weekend, Next Week, Pick Date; in the evening "Other Day" without
/// Tomorrow). With the largest text sizes, or where they do not fit side by side, they stand one under the other.
struct TodayCardActions: View {
    let card: TodayPlan.Card
    var onMain: () -> Void
    var onDay: (Todos.DueChoice) -> Void
    var onPickDate: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.s) { buttons }
            } else {
                ViewThatFits(in: .horizontal) {
                    // Each on one line, or they do not fit.
                    HStack(spacing: Space.s) { buttons }.fixedSize()
                    VStack(alignment: .leading, spacing: Space.s) { buttons }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: Space.s, leading: Space.pageMargin, bottom: Space.l, trailing: Space.pageMargin))
        .listRowSeparator(.hidden)
        .listRowBackground(TodayCardWash(kind: card.kind, edge: .bottom))
        .selectionDisabled()
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onMain) {
            // No Label: in a list its style has no width of its own to measure.
            HStack(spacing: Space.xl) {
                Image(systemName: "arrow.right").accessibilityHidden(true)
                Text(card.mainTitle)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy.readable)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 34)
            .background(Color.brandSky.opacity(0.24), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("TodayCardMain")
        Menu {
            ForEach(card.otherChoices, id: \.self) { choice in
                Button { onDay(choice) } label: { Label(choice.title, systemImage: choice.systemImage) }
            }
            Button(action: onPickDate) { Label("Pick Date", systemImage: "calendar") }
        } label: {
            HStack(spacing: Space.xs) {
                Text(card.otherTitle)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy.readable)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 34)
            .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .accessibilityIdentifier("TodayCardOther")
    }
}

/// A row of a card that is not a to-do: "And 4 More" (shows the rest).
struct TodayCardMoreRow: View {
    let kind: TodayPlan.CardKind
    let count: Int
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text("And \(count) More")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brandNavy.readable)
                // 44 pt with its insets, as before Today's list let rows be lower (`TimelineGapRow`).
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("TodayCardMore")
        .listRowInsets(EdgeInsets(top: Space.s, leading: Space.pageMargin, bottom: Space.s, trailing: Space.pageMargin))
        .listRowSeparator(.hidden)
        .listRowBackground(TodayCardWash(kind: kind, edge: .middle))
        .selectionDisabled()
    }
}

/// The ground of a card's head, extra rows and buttons: a quiet grey (in the evening with a navy touch), rounded at
/// the card's top and bottom. The to-dos between keep the list's own rows.
struct TodayCardWash: View {
    enum Edge { case top, middle, bottom }
    let kind: TodayPlan.CardKind
    let edge: Edge

    /// The color of a card of that kind.
    static func color(_ kind: TodayPlan.CardKind) -> Color {
        kind == .evening ? Color.brandNavy.opacity(0.1) : Color.secondary.opacity(0.08)
    }

    var body: some View {
        let radius = Look.cardRadius
        UnevenRoundedRectangle(
            topLeadingRadius: edge == .top ? radius : 0, bottomLeadingRadius: edge == .bottom ? radius : 0,
            bottomTrailingRadius: edge == .bottom ? radius : 0, topTrailingRadius: edge == .top ? radius : 0,
            style: .continuous
        )
        .fill(Self.color(kind))
        .padding(.horizontal, Space.s)
        .padding(.top, edge == .top ? Space.xs : 0)
        .padding(.bottom, edge == .bottom ? Space.xs : 0)
    }
}

private struct CardRowWashKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    /// The ground of an entry's row inside Today's card (`ListRowLink` draws it), so the card is one block.
    var cardRowWash: Color? {
        get { self[CardRowWashKey.self] }
        set { self[CardRowWashKey.self] = newValue }
    }
}

// MARK: - Captured

/// "Show All 12" under "Captured Today".
struct CapturedShowAllRow: View {
    let total: Int
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text("Show All \(total)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brandNavy.readable)
                // 44 pt with its insets, as before Today's list let rows be lower (`TimelineGapRow`).
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("CapturedShowAll")
        .cardListRow()
        .lastInSection(true)
        .selectionDisabled()
    }
}
