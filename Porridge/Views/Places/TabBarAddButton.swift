import SwiftUI

/// The round button right of the phone's tab bar (Today · Inbox · Bowls · To-dos · Search, then the button,
/// `PlaceTabBar`; owner revision of 2026-11-27, before it was the bar's raised middle): a round button of its own,
/// exactly as tall as the bar and level with it (same top and bottom edge), in a deeper sky (New To-do: the to-dos'
/// green) with a navy symbol as large as the tabs' symbols. What it does depends on where one is (`TabBarAction`, owner
/// 2026-11-28): mostly "+", a tap opens the Add sheet for where one is (in a bowl "Into: <bowl>", else the Inbox) and a long press makes a note at
/// once; on To-dos New To-do, on Today during an appointment Record Meeting, on the chat page New Chat; on a note being
/// edited it is the record button (the note's dictation; red with stop while it runs). Its size
/// does not follow the text size, like the tab bar's symbols; with the largest text sizes a long press shows it in the
/// large content viewer.
struct TabBarAddButton: View {
    let diameter: CGFloat
    var action: TabBarAction = .add
    /// The running dictation's level, for the pulse behind the stop button.
    var recording: TabBarRecordSlot?
    var onTap: () -> Void
    var onLongPress: () -> Void

    /// The circle: as tall as the bar on every phone (`TabBarLayout.height`, 62 pt; owner, 2026-11-27: it was 64 pt,
    /// 58 pt on the iPhone SE, and stood above the bar), at least 44 pt to tap.
    static var diameter: CGFloat { max(TabBarLayout.height, 44) }
    /// The symbol: as large as the tabs' symbols (22 pt, `PlaceTabBar.item`), a little bolder to read on the sky.
    static let symbolSize: CGFloat = 22

    /// The brand sky, deeper toward the bottom: stronger than the sky of the pills, the navy "+" stays readable.
    static let fill = LinearGradient(
        colors: [Color.brandSky, Color(red: 0.05, green: 0.6, blue: 0.86)], startPoint: .top, endPoint: .bottom
    )
    /// New To-do (`TabBarAction.tint`): the to-dos' green, deeper toward the bottom by as much as the sky.
    static let todoFill = LinearGradient(
        colors: [Color.brandTask, Color(red: 0.09, green: 0.62, blue: 0.41)], startPoint: .top, endPoint: .bottom
    )

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Image(systemName: action.symbol)
                    .font(.system(size: Self.symbolSize, weight: .semibold))
                    .foregroundStyle(action.isRecording ? Color.red.onFill : action.tint.onFill)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(action == .polishing ? 0 : 1)
                if action == .polishing {
                    ProgressView().tint(Color.brandNavy)
                }
            }
            .frame(width: diameter, height: diameter)
            .background {
                ZStack {
                    if action.isRecording, let recording {
                        RecordPulse(slot: recording, diameter: diameter)
                    }
                    Circle().fill(Self.fill)
                    // Layered as the red, so the change of color is soft (`.animation` below).
                    Circle().fill(Self.todoFill).opacity(action.tint == .brandTask && !action.isRecording ? 1 : 0)
                    Circle().fill(Color.red).opacity(action.isRecording ? 1 : 0)
                }
            }
            .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
            // A shadow as soft as the bar's, so the circle does not seem taller than the bar.
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .contentShape(Circle())
        }
        .buttonStyle(TabBarAddButtonStyle())
        .disabled(!action.isEnabled)
        .animation(.snappy, value: action)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            if action.hasLongPress { onLongPress() }
        })
        .accessibilityLabel(action.label)
        .accessibilityHint(action.hint)
        .accessibilityIdentifier(action.identifier)
        .accessibilityActions {
            if action.hasLongPress {
                Button("New Note") { onLongPress() }
            }
        }
        .accessibilityShowsLargeContentViewer {
            Label(action.label, systemImage: action.symbol)
        }
        .help(action.label)
    }
}

/// Behind the red stop button: a soft red circle that grows with the voice, as behind the dictation's stop button.
/// A view of its own, so only it follows the levels.
private struct RecordPulse: View {
    let slot: TabBarRecordSlot
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(Color.red.opacity(0.25))
            .frame(width: diameter, height: diameter)
            .scaleEffect(Motion.isReduced ? 1 : 1 + slot.level * 0.35)
            .animation(.linear(duration: 0.1), value: slot.level)
    }
}

private struct TabBarAddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}
