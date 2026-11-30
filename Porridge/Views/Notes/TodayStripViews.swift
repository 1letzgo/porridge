import SwiftUI

// MARK: - The day strip

/// The week under Today's bar (`DayStrip`): seven days of the week of the day shown, today in a filled sky circle with
/// its navy number, the day shown (when not today) in a sky ring, up to three dots under each (navy appointments, green
/// to-dos due, red late ones today), and a green ring around today for what is done of it. A tap shows the day. The
/// strip scrolls sideways a week at a time and snaps to each week, the finger taking it along (owner, 2026-11-29: "Die
/// wochenweise auf Today sollte schiebbar sein"); the day shown stays. Below 300 pt of width five days, from the day
/// before the one shown. Left out with the largest text sizes (the bar's day picker stays).
struct DayStripView: View {
    let notes: [Note]
    /// The day Today shows.
    let shown: Date
    let now: Date
    /// Counts the presses on Today (its tab, its row of the sidebar): each brings the week of the day shown (then today)
    /// back into sight, also when only the strip was paged away (owner, 2026-11-30).
    var returns = 0
    var onPick: (Date) -> Void

    /// The day the pages count from (`DayStrip.pages`, weeks from its week): the day shown when the strip came, and
    /// again when a day shown lies beyond the pages (or the strip has five days, which stand around the day shown).
    /// Another day shown within them keeps it, so the strip only moves to that day's week, never draws its week on a
    /// page that showed another one a moment before.
    @State private var anchor: Date?
    /// The week page in sight while it scrolls, as weeks from `anchor`.
    @State private var page: Int? = 0
    /// The page the strip rests on: where a drag starts from (`WeekPaging`).
    @State private var settled = 0
    /// Counts the drags that ended on another week: a light tick each time.
    @State private var snaps = 0
    @State private var width: CGFloat = 375
    /// Where the strip is scrolled to, for the paging (not drawn: it changes with every point of a drag).
    @State private var offset = WeekPaging.Offset()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let narrow = width < DayStrip.fiveDayWidth
        let base = anchor ?? shown
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(DayStrip.pages, id: \.self) { weeks in
                    week(weeks, from: base, narrow: narrow)
                        .containerRelativeFrame(.horizontal)
                        // Only the week in sight is read by VoiceOver (the strip's actions page it).
                        .accessibilityHidden(weeks != (page ?? settled))
                        .id(weeks)
                }
            }
            .scrollTargetLayout()
        }
        // As high as a week, not as high as the room offered (a scroll view takes all it gets).
        .fixedSize(horizontal: false, vertical: true)
        // A week at a time, from a third of the width on or with a flick, the same both ways; never two at once.
        .scrollTargetBehavior(WeekPaging(start: settled - (DayStrip.pages.first ?? 0), offset: offset))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in offset.x = x }
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .onScrollPhaseChange { old, new in
            offset.isDragging = new == .interacting
            guard new == .idle else { return }
            let rest = page ?? settled
            if rest != settled, old != .animating { snaps += 1 }
            settled = rest
        }
        .sensoryFeedback(.selection, trigger: snaps)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { if anchor == nil { anchor = shown } }
        // Another day shown (a tap, the picker, Today, a new day): its week comes into sight.
        .onChange(of: Calendar.current.startOfDay(for: shown)) { show(shown, narrow: narrow) }
        .onChange(of: narrow) { rebase(on: shown) }
        .onChange(of: returns) { show(shown, narrow: narrow) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Week")
        .accessibilityAction(named: Text("Previous Week")) { step(-1) }
        .accessibilityAction(named: Text("Next Week")) { step(1) }
        .accessibilityIdentifier("TodayDayStrip")
    }

    /// The week of the day shown: a week or two away the strip slides there, further it is there at once (no ride
    /// through many weeks); without motion when Reduce Motion is on. Five days stand around the day shown: they start
    /// again from it.
    private func show(_ day: Date, narrow: Bool) {
        let target = DayStrip.weeks(from: anchor ?? day, to: day)
        guard !narrow, DayStrip.clampedPage(target) == target else { return rebase(on: day) }
        let current = page ?? settled
        guard target != current else { return }
        if !reduceMotion, abs(target - current) <= DayStrip.slidingWeeks {
            withAnimation(.snappy) { page = target }
        } else {
            page = target
            settled = target
        }
    }

    /// The pages count from `day` again, its week in sight.
    private func rebase(on day: Date) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            anchor = day
            page = 0
            settled = 0
        }
    }

    private func step(_ weeks: Int) {
        let next = DayStrip.clampedPage((page ?? settled) + weeks)
        withAnimation(reduceMotion ? nil : .snappy) { page = next }
    }

    private func week(_ weeks: Int, from base: Date, narrow: Bool) -> some View {
        let calendar = TodayCalendar.shared
        let days = DayStrip.days(around: base, weeks: weeks, narrow: narrow)
        let appointments = calendar.status == .granted ? calendar.windowAppointments() : []
        let marks = DayStrip.marks(for: days, notes: notes, appointments: appointments, now: now)
        let weekend = DayStrip.weekendShapes(marks)
        return HStack(spacing: 0) {
            ForEach(Array(marks.enumerated()), id: \.element.id) { index, day in
                DayStripCell(day: day, isToday: TodayDay.isToday(day.date, now: now),
                             isShown: Calendar.current.isDate(day.date, inSameDayAs: shown), weekend: weekend[index], now: now) {
                    onPick(day.date)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10)
        // The cells' own 2 pt above and below (the weekend's wash) and these keep the strip as high as before.
        .padding(.bottom, 6)
    }
}

/// The strip's paging: from the page it rests on (`start`, its place among the pages) a drag pages one week when it
/// comes to rest a third of the width away or ends in a flick, either way, and never more than one (`DayStrip.settledPage`).
/// `.paging` before needed about half the width: a slow drag of 40 % sprang back to the old week.
private struct WeekPaging: ScrollTargetBehavior {
    /// Where the strip is when the finger lets go: the context's own target is the page the drag began on when the
    /// finger rests before it lifts, so the distance is measured from here.
    final class Offset {
        var x: CGFloat = 0
        /// A finger moves the strip: the target asked for is where its drag ends. Otherwise the strip is sent somewhere
        /// (another day shown, VoiceOver's Next Week, a new width) and goes there.
        var isDragging = false
    }

    let start: Int
    let offset: Offset

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let width = context.containerSize.width
        guard width > 0, offset.isDragging else { return }
        let first = DayStrip.pages.first ?? 0
        let travelled = (offset.x - CGFloat(start) * width) / width
        let page = DayStrip.settledPage(from: start + first, travelled: travelled, velocity: context.velocity.dx / width)
        target.rect.origin.x = CGFloat(page - first) * width
    }
}

/// Today's day picker (owner, 2026-11-29: "statt < und > ordentlichen Date picker"): a calendar of the month of the
/// day shown; a day tapped shows that day (and its week in the strip), "Today" goes back to today. iPhone: a sheet of
/// medium height; iPad: a popover by its bar button.
struct TodayDayPicker: View {
    let day: Date
    /// The day chosen; nil: today.
    var onPick: (Date?) -> Void
    @State private var selection: Date

    init(day: Date, onPick: @escaping (Date?) -> Void) {
        self.day = day
        self.onPick = onPick
        _selection = State(initialValue: day)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Choose Day")
                    .font(.headline)
                Spacer()
                Button("Today") { onPick(nil) }
                    .font(.body.weight(.semibold))
                    .accessibilityIdentifier("TodayPickerToday")
            }
            DatePicker("Day", selection: $selection, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Color.brandSky)
                .accessibilityIdentifier("TodayDatePicker")
        }
        .padding(16)
        .frame(minWidth: 320)
        .onChange(of: selection) { _, new in onPick(Calendar.current.startOfDay(for: new)) }
    }
}

/// One day of the strip: "MON", the number in its circle, the dots.
private struct DayStripCell: View {
    let day: DayStrip.Day
    let isToday: Bool
    let isShown: Bool
    /// A day of the weekend: its number quieter, on a light wash shared with the other weekend day beside it.
    var weekend: DayStrip.WeekendShape?
    let now: Date
    var onTap: () -> Void
    @Environment(\.modelContext) private var context
    /// iPad: the strip is a row of Today's list, which takes the drop for it (`dayDropCatcher`).
    @Environment(\.usesSystemBars) private var usesSystemBars

    var body: some View {
        // A to-do dragged onto the day gets it as its due day (woday stage 5): the day's circle lights up in sky.
        let key = Todos.dueKey(day.date)
        let place = "strip-" + key
        let isTargeted = DayDragState.shared.targeted == place
        Button(action: onTap) {
            VStack(spacing: 3) {
                Text(DayStrip.weekday(day.date))
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.2)
                    .foregroundStyle(isToday ? Color.brandSkyText : Color.secondary)
                ZStack {
                    if isTargeted {
                        Circle()
                            .strokeBorder(Color.brandSky, lineWidth: 2)
                            .background(Circle().fill(Color.brandSky.opacity(isToday ? 1 : 0.16)))
                            .padding(-5)
                            .overlay(Circle().stroke(Color.brandSky.opacity(0.25), lineWidth: 5).padding(-7))
                    }
                    if isToday {
                        Circle().fill(Color.brandSky)
                    } else if isShown {
                        Circle().strokeBorder(Color.brandSky, lineWidth: 2)
                    }
                    if let progress = day.progress {
                        // Today's ring: what is done of it, in green, around the circle.
                        Circle()
                            .stroke(Color.brandTask.opacity(0.2), lineWidth: 2.5)
                            .padding(-4)
                        Circle()
                            .trim(from: 0, to: progress.fraction)
                            .stroke(Color.brandTask, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(-4)
                    }
                    Text(DayStrip.number(day.date))
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                        // The weekend's numbers in the secondary color (large bold text, 3:1 and more on the wash); the
                        // day shown keeps the primary one in its ring.
                        .foregroundStyle(isToday ? Color.brandSky.onFill : weekend != nil && !isShown ? Color.secondary : Color.primary)
                }
                .frame(width: 36, height: 36)
                .padding(4)
                HStack(spacing: 3) {
                    if day.hasAppointments { Circle().fill(Color.brandNavy.opacity(0.7)).frame(width: 5, height: 5) }
                    if day.hasDue { Circle().fill(Color.brandTask).frame(width: 5, height: 5) }
                    if day.hasOverdue { Circle().fill(Color.red).frame(width: 5, height: 5) }
                }
                .frame(height: 5)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background {
                if let weekend {
                    // One wash for Saturday and Sunday side by side, rounded at its outer ends.
                    UnevenRoundedRectangle(
                        topLeadingRadius: weekend.joinsPrevious ? 0 : 12, bottomLeadingRadius: weekend.joinsPrevious ? 0 : 12,
                        bottomTrailingRadius: weekend.joinsNext ? 0 : 12, topTrailingRadius: weekend.joinsNext ? 0 : 12,
                        style: .continuous
                    )
                    .fill(Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DayStrip.accessibilityLabel(day, now: now))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("TodayStripDay-" + key)
        .dayDropTarget(.day(key), id: place, context: context)
        .dayDropPlace("strip-" + key, space: DayDropSpace.today, id: place, target: .day(key), enabled: usesSystemBars)
    }
}

// MARK: - The sentence of the day

/// The sentence of the day (`TodaySentence`) with its chips; a tap on a chip scrolls to its part of the page.
/// VoiceOver reads it as one sentence, the chips as its actions.
struct TodaySentenceView: View {
    let sentence: TodaySentence
    var onChip: (TodaySentence.Target) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SentenceFlow(spacing: 4, lineSpacing: 5) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                switch token {
                case .word(let word):
                    Text(word)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .layoutValue(key: JoinsPrevious.self, value: word.first.map { ".,:;".contains($0) } ?? false)
                case .chip(let text, let tone, let target):
                    Button { if let target { onChip(target) } } label: {
                        Text(text)
                            .font(.subheadline.weight(.semibold))
                            // The largest text sizes: a chip wider than the line wraps inside (whole words) instead
                            // of being cut ("Lunch with J…").
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                            .foregroundStyle(Self.text(tone))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .frame(minHeight: 24)
                            .background(Self.wash(tone), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sentence.text)
        .accessibilityActions {
            ForEach(Array(sentence.chips.enumerated()), id: \.offset) { _, chip in
                if let target = chip.target {
                    Button("Show \(chip.text)") { onChip(target) }
                }
            }
        }
        .accessibilityIdentifier("TodaySentence")
    }

    private enum Token {
        case word(String)
        case chip(String, TodaySentence.Tone, TodaySentence.Target?)
    }

    /// The words between the chips one by one, so the line can wrap between them.
    private var tokens: [Token] {
        sentence.parts.flatMap { part -> [Token] in
            switch part {
            case .text(let text): text.split(separator: " ").map { .word(String($0)) }
            case .chip(let text, let tone, let target): [.chip(text, tone, target)]
            }
        }
    }

    static func text(_ tone: TodaySentence.Tone) -> Color {
        switch tone {
        case .appointment: .brandNavy
        case .todo: .brandTaskText
        case .late: .brandDangerText
        }
    }

    static func wash(_ tone: TodaySentence.Tone) -> Color {
        switch tone {
        case .appointment: Color.brandNavy.opacity(0.12)
        case .todo: Color.brandTask.opacity(0.15)
        case .late: Color.red.opacity(0.12)
        }
    }
}

/// A token that follows the one before without a gap (".", ",").
private struct JoinsPrevious: LayoutValueKey {
    static let defaultValue = false
}

/// Words and chips side by side, wrapping into lines, each line's items centered on it.
private struct SentenceFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> [(items: [(index: Int, x: CGFloat, size: CGSize)], height: CGFloat)] {
        var lines: [(items: [(index: Int, x: CGFloat, size: CGSize)], height: CGFloat)] = [([], 0)]
        var x: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let joins = subview[JoinsPrevious.self]
            let gap = lines[lines.count - 1].items.isEmpty || joins ? 0 : spacing
            if !lines[lines.count - 1].items.isEmpty, !joins, x + gap + size.width > width {
                lines.append(([], 0))
                x = 0
            }
            let start = x + (lines[lines.count - 1].items.isEmpty ? 0 : gap)
            lines[lines.count - 1].items.append((index, start, size))
            lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
            x = start + size.width
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let lines = lines(width, subviews)
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(bounds.width, subviews) {
            for item in line.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: y + (line.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
            }
            y += line.height + lineSpacing
        }
    }
}

extension View {
    /// A row on top of Today's list (the strip, the sentence, the hint): across the whole width, on the page's ground.
    func todayTopRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()
    }
}
