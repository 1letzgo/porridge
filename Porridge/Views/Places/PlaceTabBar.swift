import SwiftUI

/// Where the parts of the phone's tab bar go (owner revision 6: the app draws its own bar, the system's gave a big
/// "+" no room; owner revision of 2026-11-27: five tabs and "+" beside the bar). A capsule of glass holds the five
/// tabs Today · Inbox · To-dos · Bowls · Search in even slots; the round "+" stands on its own right of it, as tall as
/// the bar and level with it.
struct TabBarLayout: Equatable {
    /// The screen's width.
    let width: CGFloat

    /// The bar's height, like the system's floating tab bar.
    static let height: CGFloat = 62
    /// From the bar's bottom edge to the screen's bottom edge (iPhone with a home indicator and iPhone SE alike).
    static let bottomGap: CGFloat = 21
    /// Inside the bar, before the first and after the last tab.
    static let padding: CGFloat = 4
    /// Room above the bar (or the circle) for the last row of a list.
    static let contentGap: CGFloat = 6
    /// Between the bar and the circle of "+".
    static let addGap: CGFloat = 8
    /// The tabs of the bar.
    static let tabCount = Place.tabs.count

    /// Beside the bar and the circle; narrower on the iPhone SE so the tabs keep their room.
    var margin: CGFloat { width < 390 ? 14 : 20 }
    /// The bar, the gap and the circle together; in landscape no wider than on a large phone in portrait.
    var groupWidth: CGFloat { min(width - 2 * margin, 440) }
    /// The circle of "+": as tall as the bar (same top and bottom edge).
    var diameter: CGFloat { TabBarAddButton.diameter }
    /// The capsule with the tabs.
    var barWidth: CGFloat { groupWidth - Self.addGap - diameter }
    /// Each of the five tabs.
    var tabWidth: CGFloat { (barWidth - 2 * Self.padding) / CGFloat(Self.tabCount) }
    /// The middle of tab `index` (0…4), from the bar's leading edge.
    func tabCenter(_ index: Int) -> CGFloat {
        Self.padding + tabWidth * (CGFloat(index) + 0.5)
    }
    /// From the screen's bottom edge to the middle of the bar, and of the circle beside it.
    static var barCenterFromBottom: CGFloat { bottomGap + height / 2 }
    /// From the screen's bottom edge to the top of the circle: the bar's top edge.
    var circleTopFromBottom: CGFloat { Self.barCenterFromBottom + diameter / 2 }
    /// What the pages keep free at the bottom: the bar (and the circle, as tall) and a small gap. Lists scroll under it.
    var contentInset: CGFloat { max(Self.bottomGap + Self.height, circleTopFromBottom) + Self.contentGap }

    /// The badge starts this far right of its tab's middle (over the symbol's top right corner).
    static let badgeLead: CGFloat = 2
    /// The symbol's frame in a tab (`PlaceTabBar.item`).
    static let symbolWidth: CGFloat = 30

    /// Where a badge of `width` on the Inbox ends, from the bar's leading edge.
    func inboxBadgeEnd(width badge: CGFloat) -> CGFloat {
        tabCenter(1) + Self.badgeLead + badge
    }

    /// Where the symbol of the tab right of the Inbox (To-dos, no badge) starts, from the bar's leading edge.
    var todosSymbolStart: CGFloat { tabCenter(2) - Self.symbolWidth / 2 }

    /// A badge "120": three digits of the badge font and its padding.
    static let threeDigitBadge: CGFloat = 36
}

/// The phone's tab bar, drawn by the app (owner revision of 2026-11-27): Today · Inbox · To-dos · Bowls · Search on a
/// floating capsule of glass, and the round "+" (`TabBarAddButton`) on its own right of it. Every tab has one page:
/// its name and symbol never change. The selected tab sits in a soft capsule; Today and the Inbox carry badges,
/// To-dos none (owner). Its symbols and words keep their size at every text size (a long press shows them in the
/// large content viewer), as in the system's tab bar. Tapping the tab in front takes its stack back to its start.
struct PlaceTabBar: View {
    let layout: TabBarLayout
    let selection: Place
    var badges: [Place: Int] = [:]
    var onSelect: (Place) -> Void
    var onAdd: () -> Void
    var onAddLongPress: () -> Void

    var body: some View {
        HStack(spacing: TabBarLayout.addGap) {
            HStack(spacing: 0) {
                ForEach(Place.tabs, id: \.self) { place in
                    item(place)
                        // A badge reaches over the next tab's edge: it is drawn above that tab's capsule.
                        .zIndex((badges[place] ?? 0) > 0 ? 1 : 0)
                }
            }
            .padding(.horizontal, TabBarLayout.padding)
            .frame(width: layout.barWidth, height: TabBarLayout.height)
            .background { barBackground }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
            .accessibilityIdentifier("PlaceTabBar")

            TabBarAddButton(diameter: layout.diameter, onTap: onAdd, onLongPress: onAddLongPress)
                .frame(width: layout.diameter, height: layout.diameter)
        }
        .frame(width: layout.groupWidth, height: TabBarLayout.height)
        // The bar's sizes do not follow the text size (as the system's tab bar).
        .dynamicTypeSize(.large)
    }

    @ViewBuilder
    private var barBackground: some View {
        if #available(iOS 26.0, *) {
            Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(.bar)
                .overlay(Capsule().strokeBorder(Look.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    private func item(_ place: Place) -> some View {
        let chosen = place == selection
        let count = badges[place] ?? 0
        let title = place.tabTitle
        return Button { onSelect(place) } label: {
            VStack(spacing: 3) {
                place.tabIcon(chosen: chosen)
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: TabBarLayout.symbolWidth, height: 27)
                    .overlay(alignment: .topLeading) {
                        if count > 0 { badge(count) }
                    }
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(chosen ? Color.accentColor : Color.primary)
            .frame(width: layout.tabWidth, height: TabBarLayout.height - 2 * TabBarLayout.padding)
            .background {
                if chosen {
                    Capsule().fill(Color.primary.opacity(0.08))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // One element per tab: its name and badge, not the symbol, badge and name as parts of their own.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count)" : "")
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
        .accessibilityIdentifier("Tab" + place.tabTitle)
        .accessibilityShowsLargeContentViewer {
            Label { Text(title) } icon: { place.tabIcon(chosen: true) }
        }
    }

    /// A red badge over the symbol's top right corner; it grows to the right, over the next tab's edge: a badge "120"
    /// on the Inbox ends before the symbol of To-dos (`TabBarLayout.inboxBadgeEnd`).
    private func badge(_ count: Int) -> some View {
        Text(count > 999 ? "999+" : "\(count)")
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.red, in: Capsule())
            .fixedSize()
            // From the symbol's middle (its frame is 30 pt wide) a little to the right, and above its top edge.
            .offset(x: TabBarLayout.symbolWidth / 2 + TabBarLayout.badgeLead, y: -7)
            .accessibilityHidden(true)
    }
}

extension Place {
    /// The place's name: the tab's in the bar, the iPad's sidebar row and the menu.
    var tabTitle: String {
        switch self {
        case .today: String(localized: "Today")
        case .inbox: String(localized: "Inbox")
        case .todos: String(localized: "To-dos")
        case .bowls: String(localized: "Bowls")
        case .search: String(localized: "Search")
        case .chat: String(localized: "Chat")
        }
    }

    /// The tab's symbol: an SF Symbol, for Bowls a bowl of the app's own (`BowlPlace`, `BowlPlaceFill` when chosen:
    /// SF Symbols has no bowl), drawn as large as the folder it replaces.
    @ViewBuilder
    func tabIcon(chosen: Bool) -> some View {
        if self == .bowls {
            Image(chosen ? Places.bowlsSymbol : "BowlPlace")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 22)
                .accessibilityHidden(true)
        } else {
            Image(systemName: tabSymbol)
        }
    }

    var tabSymbol: String {
        switch self {
        case .today: "calendar"
        case .inbox: "tray.fill"
        // The to-do's own symbol (`Note.kindSymbol`).
        case .todos: "checklist"
        case .bowls: Places.bowlsSymbol
        case .search: "magnifyingglass"
        case .chat: Places.chatSymbol
        }
    }
}
