import SwiftUI

// MARK: - Today's timeline

/// The measures of Today's timeline: the time column, the guide line with its dot, and the gap to the row.
enum TodayTimeline {
    static let timeWidth: CGFloat = 50
    static let dotWidth: CGFloat = 8
    static let gap: CGFloat = 10
    /// How far a row of the timeline is moved in for the column.
    static var inset: CGFloat { timeWidth + dotWidth + gap }
}

/// A row of Today's timeline as an entry's row takes it (`ListRowLink` sets the column inside its row, before the
/// card list's insets: set from outside around the entry's row, the list gave that row narrower insets).
struct TimelineSlotStyle: Equatable {
    var time: String?
    var dot: Color?
    /// Moved in further, under its appointment (`underAppointment`).
    var isUnderAppointment = false
}

private struct TimelineSlotKey: EnvironmentKey {
    static let defaultValue: TimelineSlotStyle? = nil
}

private struct TimelineLinesKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var timelineSlot: TimelineSlotStyle? {
        get { self[TimelineSlotKey.self] }
        set { self[TimelineSlotKey.self] = newValue }
    }

    /// The timeline draws its guide line (`TodayPlan.showsTimelineLines`); without it the column keeps the times and
    /// the dots.
    var timelineShowsLines: Bool {
        get { self[TimelineLinesKey.self] }
        set { self[TimelineLinesKey.self] = newValue }
    }
}

extension View {
    /// An entry's row in Today's timeline (`NoteListRow`): the column is drawn inside its `ListRowLink`.
    func entryTimelineSlot(time: String?, dot: Color?, isUnderAppointment: Bool = false) -> some View {
        environment(\.timelineSlot, TimelineSlotStyle(time: time, dot: dot, isUnderAppointment: isUnderAppointment))
            .listRowSeparator(.hidden)
    }

    /// The column of `timelineSlot` when one is set, else the row as it is.
    @ViewBuilder
    func timelineSlotIfAny(_ style: TimelineSlotStyle?) -> some View {
        if let style {
            (style.isUnderAppointment ? AnyView(underAppointment()) : AnyView(self))
                .timelineSlot(time: style.time, dot: style.dot)
        } else {
            self
        }
    }

    /// A row of Today's timeline: the time (nil: none, an entry under its appointment) in a column of 50 pt before it,
    /// a guide line through the column with a dot in the color of the kind (nil: no dot), grey once over; a running
    /// appointment gets a navy wash. The row itself is set in unchanged (its swipes, menu and taps stay). With the
    /// largest text sizes there is no column: the time is a line of its own above the row (`TimelineTimeRow`). Once
    /// nothing at a time is ahead (`timelineShowsLines` false) the guide line is left out.
    func timelineSlot(time: String?, dot: Color?, isDimmed: Bool = false, isRunning: Bool = false) -> some View {
        modifier(TimelineSlot(time: time, dot: dot, isDimmed: isDimmed, isRunning: isRunning))
    }
}

private struct TimelineSlot: ViewModifier {
    let time: String?
    let dot: Color?
    let isDimmed: Bool
    let isRunning: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.timelineShowsLines) private var showsLines

    func body(content: Content) -> some View {
        // One shape of view for every text size (no `if`), so the row keeps its list traits; the largest sizes only
        // drop the column.
        let column = !typeSize.isAccessibilitySize
        content
            .background { runningWash }
            .padding(.leading, column ? TodayTimeline.inset : 0)
            .overlay(alignment: .topLeading) {
                HStack(alignment: .top, spacing: 0) {
                    Text(time ?? "")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isDimmed ? Color.secondary.opacity(0.6) : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: TodayTimeline.timeWidth, alignment: .leading)
                        .padding(.top, 2)
                    ZStack(alignment: .top) {
                        // The guide runs through the row's insets, so the rows' lines meet.
                        Rectangle()
                            .fill(Look.hairline)
                            .frame(width: 1)
                            .padding(.vertical, -11)
                            .opacity(showsLines ? 1 : 0)
                        if let dot {
                            Circle()
                                .fill(isDimmed ? Color.secondary.opacity(0.5) : dot)
                                .frame(width: TodayTimeline.dotWidth, height: TodayTimeline.dotWidth)
                                .padding(.top, 6)
                        }
                    }
                    .frame(width: TodayTimeline.dotWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .opacity(column ? 1 : 0)
                .accessibilityHidden(true)
            }
            // The card list's insets, set again here: those of the row inside did not always reach the list.
            .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
            .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private var runningWash: some View {
        if isRunning {
            RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
                .fill(Color.brandNavy.opacity(0.08))
                .padding(.horizontal, -8)
                .padding(.vertical, -6)
        }
    }
}

/// The largest text sizes: the time of the next row as a line of its own, whole ("10:00–10:30", never broken at "–").
struct TimelineTimeRow: View {
    let time: String

    var body: some View {
        Text(time)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 0, trailing: 20))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
    }
}

/// The line of now in Today's timeline (today only): the time and a dot in sky, then a sky line across the row. Sky,
/// not red: red means late, deleting and recording in Porridge. The page draws it again every minute.
struct NowLine: View {
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let time = TodayPlan.time(now)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Now \(time)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.brandSky.readable)
                    Rectangle().fill(Color.brandSky).frame(height: 2)
                }
            } else {
                HStack(spacing: 0) {
                    Text(time)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.brandSky.readable)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: TodayTimeline.timeWidth, alignment: .leading)
                    Circle()
                        .fill(Color.brandSky)
                        .frame(width: TodayTimeline.dotWidth, height: TodayTimeline.dotWidth)
                    Rectangle()
                        .fill(Color.brandSky)
                        .frame(height: 2)
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .selectionDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Now, \(time)"))
        .accessibilityIdentifier("TodayNowLine")
    }
}

/// Appointments over for more than an hour, folded into one row ("3 Earlier Appointments"); a tap shows them again
/// after it, another folds them.
struct EarlierAppointmentsRow: View {
    let count: Int
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                Text("\(count) Earlier Appointments")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? String(localized: "Shown") : String(localized: "Folded"))
        .accessibilityIdentifier("EarlierAppointments")
        .timelineSlot(time: nil, dot: .secondary, isDimmed: true)
        .cardListRow()
        .selectionDisabled()
    }
}
