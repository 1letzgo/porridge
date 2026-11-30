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
                VStack(alignment: .leading, spacing: 6) {
                    title
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        symbol
                        count
                        Spacer(minLength: 8)
                        hide
                    }
                }
            } else {
                HStack(spacing: 8) {
                    symbol
                    title
                    count
                    Spacer(minLength: 8)
                    hide
                }
            }
        }
        // Today's list keeps no 44 pt rows of its own (free time is lower, `TimelineGapRow`): 44 pt with its insets, as before.
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(card.notes.count == 1 ? String(localized: "\(card.title), 1 to-do") : String(localized: "\(card.title), \(card.notes.count) to-dos"))
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: Text(card.mainTitle), onMain)
        .accessibilityAction(named: Text("Hide"), onHide)
        .accessibilityIdentifier("TodayCard")
        .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 4, trailing: 20))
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
            .font(.subheadline.weight(.bold))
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
            .accessibilityIdentifier("TodayCardHide")
    }
}

/// The buttons under a card's to-dos: the main one ("Move to Today", "Move to Tomorrow") as a sky wash, and the menu
/// of other days ("Pick a Day": Tomorrow, This Weekend, Next Week, Pick Date…; in the evening "Other Day" without
/// Tomorrow). With the largest text sizes they stand one under the other.
struct TodayCardActions: View {
    let card: TodayPlan.Card
    var onMain: () -> Void
    var onDay: (Todos.DueChoice) -> Void
    var onPickDate: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))) {
            Button(action: onMain) {
                Label(card.mainTitle, systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.readable)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(Color.brandSky.opacity(0.24), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("TodayCardMain")
            Menu {
                ForEach(card.otherChoices, id: \.self) { choice in
                    Button { onDay(choice) } label: { Label(choice.title, systemImage: choice.systemImage) }
                }
                Button(action: onPickDate) { Label("Pick Date…", systemImage: "calendar") }
            } label: {
                HStack(spacing: 4) {
                    Text(card.otherTitle)
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brandNavy.readable)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            .accessibilityIdentifier("TodayCardOther")
            Spacer(minLength: 0)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 14, trailing: 20))
        .listRowSeparator(.hidden)
        .listRowBackground(TodayCardWash(kind: card.kind, edge: .bottom))
        .selectionDisabled()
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
        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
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
        .padding(.horizontal, 8)
        .padding(.top, edge == .top ? 4 : 0)
        .padding(.bottom, edge == .bottom ? 4 : 0)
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

// MARK: - Done and Captured

/// "3 done today" ("4 done on this day"): one quiet line, no done rows in Today; a tap opens the Logbook.
struct TodayDoneRow: View {
    let count: Int
    let isToday: Bool
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brandTask.readable)
                Text(isToday ? String(localized: "\(count) done today") : String(localized: "\(count) done on this day"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text("Logbook")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            // 44 pt with its insets, as before Today's list let rows be lower (`TimelineGapRow`).
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the Logbook")
        .accessibilityIdentifier("TodayDoneRow")
        .cardListRow()
        .lastInSection(true)
        .selectionDisabled()
    }
}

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
