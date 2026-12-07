import SwiftUI

// MARK: - Today's timeline

/// The measures of Today's timeline: the time column, the bar beside it (`TimelineTrack`) and the gap to the row. No
/// dots beside the time (owner, 2026-11-30: "Verzichte ganz auf die Punkte"): the icon tile tells the kind, the time's
/// grey tells what is over.
enum TodayTimeline {
    static let timeWidth: CGFloat = 46
    /// "All Day" in the time column: languages with a longer word have it on two lines ("Ganz-" "tags"), at the size of
    /// the times.
    static var allDay: String {
        String(localized: "time.allDayShort", defaultValue: "All Day",
               comment: "Very narrow time column of Today, about 6 characters a line: at most two lines, parted by a line break")
    }
    /// The bar's leading edge and its width (owner, 2026-11-30, from a screenshot: "Und die Art der Timeline Aufbau
    /// Markierung").
    static let barLeading: CGFloat = 50
    static let barWidth: CGFloat = 4
    /// From the bar to the row's icon.
    static let gap: CGFloat = 10
    /// How far a row of the timeline is moved in for the column and the bar.
    static var inset: CGFloat { barLeading + barWidth + gap }
    /// The list's room above and below a row of the timeline (`timelineSlot`): the lines between bars run through it.
    static let rowInset: CGFloat = 10
    /// The row of free time between two rows (`TimelineGapRow`): from bar to bar 32 pt with the two rooms around it.
    static let gapHeight: CGFloat = 12
}

/// A row of Today's timeline as an entry's row takes it (`ListRowLink` sets the column inside its row, before the
/// card list's insets: set from outside around the entry's row, the list gave that row narrower insets).
struct TimelineSlotStyle: Equatable {
    var time: String?
    /// The bar beside the time (an entry under an appointment: the appointment's bar running on).
    var bar: TimelineTrack.Bar?
}

private struct TimelineSlotKey: EnvironmentKey {
    static let defaultValue: TimelineSlotStyle? = nil
}

extension EnvironmentValues {
    var timelineSlot: TimelineSlotStyle? {
        get { self[TimelineSlotKey.self] }
        set { self[TimelineSlotKey.self] = newValue }
    }
}

extension View {
    /// An entry's row in Today's timeline (`NoteListRow`): the column is drawn inside its `ListRowLink`.
    func entryTimelineSlot(time: String?, bar: TimelineTrack.Bar? = nil) -> some View {
        environment(\.timelineSlot, TimelineSlotStyle(time: time, bar: bar))
            .listRowSeparator(.hidden)
    }

    /// The column of `timelineSlot` when one is set, else the row as it is.
    @ViewBuilder
    func timelineSlotIfAny(_ style: TimelineSlotStyle?) -> some View {
        if let style {
            timelineSlot(time: style.time, isDimmed: style.bar?.isOver == true && style.time != nil, bar: style.bar)
        } else {
            self
        }
    }

    /// A row of Today's timeline: the time (nil: none, an entry under its appointment) in a column of 50 pt before it,
    /// paler once over; a running appointment stands in the block of now (pale sky, an edge of sky) with its time in sky. No guide line (owner, 2026-11-30: "Wir wollen auf den
    /// Uhrzeit Strich auf Today komplett verzichten!") and no dots (owner, 2026-11-30: "Verzichte ganz auf die
    /// Punkte"). The row itself is set in unchanged (its swipes, menu and taps stay). With the largest text sizes there
    /// is no column: the time is a line of its own above the row (`TimelineTimeRow`). `bar`: the bar between the time
    /// and the row with its lines to the bars above and below (`TimelineTrack`; none with the largest text sizes).
    func timelineSlot(time: String?, isDimmed: Bool = false, isRunning: Bool = false, bar: TimelineTrack.Bar? = nil) -> some View {
        modifier(TimelineSlot(time: time, isDimmed: isDimmed, isRunning: isRunning, bar: bar))
    }
}

private struct TimelineSlot: ViewModifier {
    let time: String?
    let isDimmed: Bool
    let isRunning: Bool
    let bar: TimelineTrack.Bar?
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        // One shape of view for every text size (no `if`), so the row keeps its list traits; the largest sizes only
        // drop the column.
        let column = !typeSize.isAccessibilitySize
        content
            .padding(.leading, column ? TodayTimeline.inset : 0)
            .overlay(alignment: .topLeading) {
                Text(time ?? "")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(timeColor)
                    // Two lines only for an "All Day" that has them (`TodayTimeline.allDay`).
                    .lineLimit(time?.contains("\n") == true ? 2 : 1)
                    .minimumScaleFactor(0.5)
                    .frame(width: TodayTimeline.timeWidth, alignment: .leading)
                    .padding(.top, Space.xxs)
                    .opacity(column ? 1 : 0)
                .accessibilityHidden(true)
            }
            // Over the whole row and into the list's room above and below it, where the lines to the next bars run.
            .overlay(alignment: .topLeading) {
                if let bar, column {
                    TimelineBarView(bar: bar)
                        .padding(.vertical, -TodayTimeline.rowInset)
                        .offset(x: TodayTimeline.barLeading - TimelineBarView.slack)
                        .accessibilityHidden(true)
                }
            }
            // Behind the whole row with its time (owner, 2026-11-30: "uhrzeit bitte auch in die markierung des
            // aktuellen termins mit reinnehmen"): the time column keeps its place, so every time stays in one column.
            .background { runningWash }
            // The card list's insets, set again here: those of the row inside did not always reach the list.
            .listRowInsets(EdgeInsets(top: TodayTimeline.rowInset, leading: Space.pageMargin, bottom: TodayTimeline.rowInset, trailing: Space.pageMargin))
            .listRowSeparator(.hidden)
    }

    /// Sky on the block of now (readable in light and dark), paler once over, else grey.
    private var timeColor: Color {
        if isRunning { return Color.brandSkyText }
        return isDimmed ? Color.secondary.opacity(0.6) : Color.secondary
    }

    /// From the time to the ⋯ button, 10 pt beyond them on the sides so the time does not touch its edge.
    @ViewBuilder
    private var runningWash: some View {
        if isRunning {
            // Direction 3: the block of now, pale sky with an edge of sky (28 %).
            let shape = RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
            shape
                .fill(Color.surfaceNow)
                .overlay(shape.strokeBorder(Color.brandSky.opacity(0.28), lineWidth: 1))
                .padding(.horizontal, -10)
                .padding(.vertical, -8)
        }
    }
}

/// The bar of a row of Today's timeline in a frame as high as the row and the list's room above and below it
/// (`TodayTimeline.rowInset`): the bar over the row (rounded where it begins or ends, square where it runs on into an
/// entry under its appointment or from the appointment above), the line to the bar above and below in the room (solid
/// when joined, dashed when there is free time). A past row's bar paler; the lines a quiet grey.
struct TimelineBarView: View {
    let bar: TimelineTrack.Bar
    /// Room on either side of the bar for nothing (the frame is a little wider than the bar).
    static let slack: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let room = TodayTimeline.rowInset
            let x = Self.slack
            let width = TodayTimeline.barWidth
            let top = bar.startsHere ? room : 0
            let bottom = bar.endsHere ? size.height - room : size.height
            let radius = width / 2
            let rect = CGRect(x: x, y: top, width: width, height: max(bottom - top, width))
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: bar.startsHere ? radius : 0, bottomLeadingRadius: bar.endsHere ? radius : 0,
                bottomTrailingRadius: bar.endsHere ? radius : 0, topTrailingRadius: bar.startsHere ? radius : 0
            ).path(in: rect)
            context.fill(shape, with: .color(TimelineBarView.color(bar.tint).opacity(bar.isOver ? 0.35 : 1)))
            let middle = x + width / 2
            if bar.startsHere, let above = bar.above {
                Self.line(above, from: 0, to: top - 2, x: middle, in: &context)
            }
            if bar.endsHere, let below = bar.below {
                Self.line(below, from: bottom + 2, to: size.height, x: middle, in: &context)
            }
        }
        .frame(width: TodayTimeline.barWidth + 2 * Self.slack)
    }

    /// The thin line between two bars: solid, or dashed over free time.
    static func line(_ link: TimelineTrack.Link, from top: CGFloat, to bottom: CGFloat, x: CGFloat, in context: inout GraphicsContext) {
        guard bottom > top else { return }
        var path = Path()
        path.move(to: CGPoint(x: x, y: top))
        path.addLine(to: CGPoint(x: x, y: bottom))
        let dash: [CGFloat] = link == .joined ? [] : [3, 3]
        context.stroke(path, with: .color(lineColor), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, dash: dash))
    }

    static var lineColor: Color { Color.secondary.opacity(0.45) }

    /// The bar's color: the calendar's, the bowls' violet, the appointments' navy or the to-do's kind.
    static func color(_ tint: TimelineTrack.Tint) -> Color {
        switch tint {
        case .calendar(let hex):
            guard let rgb = TimelineTrack.rgb(hex) else { return .brandNavy }
            return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
        case .bowl: return .brandProject
        case .appointment: return .brandNavy
        case .kind(let kind): return Color(kind)
        }
    }
}

/// The free time between two rows of Today's timeline: the dashed line on in the bar's track, without a word of how
/// much (owner, 2026-12-01: "Verzichte auf die Zeitangabe zwischen Terminen"); nothing for VoiceOver. Left out with the
/// largest text sizes (no column there).
struct TimelineGapRow: View {
    var body: some View {
        // A fixed, low row, the same for any length of free time (2026-11-30, after a look at the bars: "Lücken kompakt
        // machen"); the line runs through the whole row and the rooms around it.
        Color.clear
            .frame(maxWidth: .infinity, minHeight: TodayTimeline.gapHeight, maxHeight: TodayTimeline.gapHeight)
            .background(alignment: .topLeading) {
                Canvas { context, size in
                    TimelineBarView.line(.free, from: 0, to: size.height, x: TimelineBarView.slack + TodayTimeline.barWidth / 2,
                                         in: &context)
                }
                .frame(width: TodayTimeline.barWidth + 2 * TimelineBarView.slack)
                .offset(x: TodayTimeline.barLeading - TimelineBarView.slack)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: Space.pageMargin, bottom: 0, trailing: Space.pageMargin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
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
            .keepsListRowHeight(insets: 8)
            .listRowInsets(EdgeInsets(top: Space.s, leading: Space.pageMargin, bottom: 0, trailing: Space.pageMargin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
    }
}
