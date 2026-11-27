import SwiftUI

/// "+" right of the phone's tab bar (Today · Bowls · To-dos · Inbox · Search, then "+", `PlaceTabBar`; owner revision
/// of 2026-11-27, before it was the bar's raised middle): a round button of its own, exactly as tall as the bar and
/// level with it (same top and bottom edge), in a deeper sky with a navy "+" as large as the tabs' symbols. A tap opens the Add
/// sheet for where one is (in a bowl "Into: <bowl>", else the Inbox); a long press makes a note at once. Its size does
/// not follow the text size, like the tab bar's symbols; with the largest text sizes a long press shows it in the
/// large content viewer.
struct TabBarAddButton: View {
    let diameter: CGFloat
    var onTap: () -> Void
    var onLongPress: () -> Void

    /// The circle: as tall as the bar on every phone (`TabBarLayout.height`, 62 pt; owner, 2026-11-27: it was 64 pt,
    /// 58 pt on the iPhone SE, and stood above the bar), at least 44 pt to tap.
    static var diameter: CGFloat { max(TabBarLayout.height, 44) }
    /// The "+": as large as the tabs' symbols (22 pt, `PlaceTabBar.item`), a little bolder to read on the sky.
    static let symbolSize: CGFloat = 22

    /// The brand sky, deeper toward the bottom: stronger than the sky of the pills, the navy "+" stays readable.
    static let fill = LinearGradient(
        colors: [Color.brandSky, Color(red: 0.05, green: 0.6, blue: 0.86)], startPoint: .top, endPoint: .bottom
    )

    var body: some View {
        Button(action: onTap) {
            Image(systemName: "plus")
                .font(.system(size: Self.symbolSize, weight: .semibold))
                .foregroundStyle(Color.brandSky.onFill)
                .frame(width: diameter, height: diameter)
                .background(Self.fill, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                // A shadow as soft as the bar's, so the circle does not seem taller than the bar.
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(TabBarAddButtonStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in onLongPress() })
        .accessibilityLabel("Add")
        .accessibilityHint("Adds a note, to-do, meeting, link or file")
        .accessibilityIdentifier("PlaceAdd")
        .accessibilityAction(named: "New Note") { onLongPress() }
        .accessibilityShowsLargeContentViewer {
            Label("Add", systemImage: "plus")
        }
        .help("Add")
    }
}

private struct TabBarAddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}
