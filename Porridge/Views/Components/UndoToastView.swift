import SwiftUI

/// The one undo toast at the bottom of the screen (iOS): a navy capsule with what just happened and "Undo", the same
/// for deleting, moving, bundling, splitting, enhancing and the chat's changes. It goes by itself after a few seconds
/// (`UndoToast.duration`); a swipe down closes it at once.
struct UndoToastView: View {
    var toast = UndoToast.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            if let offer = toast.current {
                let large = typeSize.isAccessibilitySize
                // With the largest text sizes "Undo" goes under the message, which keeps the whole width.
                (large ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Space.xxs)) : AnyLayout(HStackLayout(spacing: Space.m))) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Image(systemName: offer.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .accessibilityHidden(true)
                        // The message wraps instead of being cut ("2 chan…"); "Undo" keeps its one line.
                        Text(offer.message)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(large ? 8 : 3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, large ? Space.s : 0)
                    Button {
                        withAnimation(.snappy) { toast.undo() }
                    } label: {
                        Text("Undo")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, Space.chipVertical)
                            .background(.white.opacity(0.16), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)
                }
                .padding(.leading, Space.l)
                .padding(.trailing, Space.s)
                .frame(minHeight: 50)
                .frame(maxWidth: 520)
                .padding(.vertical, large ? Space.xs : 0)
                // A capsule on one line; with more lines its ends stay round instead of bulging.
                .background(Color.toastFill, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
                .shadow(color: .black.opacity(0.3), radius: 15, y: 10)
                .padding(.horizontal, Space.l)
                .id(offer.id)
                .transition(Motion.slide(.move(edge: .bottom).combined(with: .opacity)))
                .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                    if value.translation.height > 20 { withAnimation(.snappy) { toast.dismiss() } }
                })
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Undo") { toast.undo() }
                .onAppear { UIAccessibility.post(notification: .announcement, argument: offer.message) }
            }
        }
        .animation(.snappy, value: toast.current)
    }
}

/// The hint of the day above the Inbox's list: one quiet line, opened with a tap, closed with the cross. Direction 3:
/// a tinted bar with a corner of 8, red with red words for late to-dos, else sky.
struct DailyHintBanner: View {
    let hint: DailyHint
    var onOpen: () -> Void

    private var isLate: Bool { hint.kind == .overdue }
    private var ink: Color { isLate ? .brandDangerText : .brandSkyText }

    var body: some View {
        HStack(spacing: Space.m) {
            Button {
                DailyHints.shared.open()
                onOpen()
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: hint.systemImage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ink)
                        .accessibilityHidden(true)
                    Text(hint.message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(isLate ? ink : .primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(.snappy) { DailyHints.shared.close() }
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Hint")
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.xs)
        .padding(.vertical, Space.xxs)
        .background((isLate ? Color.red : Color.brandSky).opacity(isLate ? 0.13 : 0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, Space.pageMargin)
        .padding(.bottom, Space.s)
    }
}

/// The selection bar (Move, Done, More) stands at the bottom: the undo toast keeps above it instead of lying over it
/// (an iPad of regular width, where the toast otherwise sits close to the bottom edge).
struct SelectionBarShownKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The bars over an editor (`NoteKeyboardBar`, the link suggestions above it, the title's Done): the undo toast stands
/// above the highest of them, never over "Done" or the format bar. Without a software keyboard (a hardware keyboard, a
/// keyboard put away) the editor's bar stays above the tab bar where the toast stood, and a tap on Done hit Undo.
struct EditorBarBoundsKey: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

extension View {
    /// The undo toast keeps above this bar while it shows (`EditorBarBoundsKey`).
    func keepsUndoToastAbove() -> some View {
        anchorPreference(key: EditorBarBoundsKey.self, value: .bounds) { [$0] }
    }
}

/// Where the selection bar stands (global coordinates): on an iPad of regular width the undo toast centers over it, in
/// the list column, instead of in the middle of the window across the list and the entry.
struct SelectionBarFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}
