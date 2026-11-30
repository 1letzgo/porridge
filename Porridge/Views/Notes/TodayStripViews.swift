import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The day strip

/// The week under Today's bar (`DayStrip`): seven days of the week of the day shown, today in a filled sky circle with
/// its navy number, the day shown (when not today) in a sky ring, up to three dots under each (navy appointments, green
/// to-dos due, red late ones today), and a green ring around today for what is done of it. A tap shows the day. The
/// strip pages sideways a week at a time, the finger taking it along (owner, 2026-11-29: "Die wochenweise auf Today
/// sollte schiebbar sein"); the day shown stays. Below 300 pt of width five days, from the day before the one shown.
/// Left out with the largest text sizes (the bar's day picker stays).
///
/// The strip itself is UIKit (`DayStripUIView`, a paging `UICollectionView`; owner, 2026-11-30, from the iPhone: "Springt
/// nicht zurück. Das Scrollen ist immer noch ruckelig"): nothing in SwiftUI is evaluated or written while it moves, and
/// a press on Today (`returns`) is a command it carries out every time.
struct DayStripView: View, Equatable {
    /// The dots and rings of every day (`DayStrip.index`).
    let index: DayStrip.Index
    /// The day Today shows.
    let shown: Date
    let now: Date
    /// Counts the presses on Today (its tab, its title, its row of the sidebar, ⌘1, Choose Day's Today): each change
    /// brings the week of the day shown (then today) back into sight, whatever the strip is doing (owner, 2026-11-30).
    var returns = 0
    var onPick: (Date) -> Void

    nonisolated static func == (a: DayStripView, b: DayStripView) -> Bool {
        a.index == b.index && a.returns == b.returns && Calendar.current.isDate(a.shown, inSameDayAs: b.shown)
            && Calendar.current.isDate(a.now, inSameDayAs: b.now)
    }

    @Environment(\.modelContext) private var context
    /// iPad: the strip is a row of Today's list, which takes the drop for it (`dayDropCatcher`).
    @Environment(\.usesSystemBars) private var usesSystemBars
    /// The UIKit strip, for the drop (the day under the finger).
    @State private var handle = DayStripHandle()

    var body: some View {
        // Read here so a to-do dragged over a day lights it up (only changes while a to-do is dragged).
        let targeted = DayDragState.shared.targeted
        let model = DayStripModel(
            index: index, shown: Calendar.current.startOfDay(for: shown), now: now, returns: returns,
            targetedKey: targeted.flatMap { $0.hasPrefix("strip-") ? String($0.dropFirst(6)) : nil },
            reportsDropPlaces: usesSystemBars
        )
        DayStripRepresentable(model: model, handle: handle, onPick: onPick)
            .frame(height: DayStripUIView.height)
            // A to-do dragged onto a day gets it as its due day (woday stage 5). iPhone: the strip above the list takes
            // it; iPad: the list's catcher lies over it and asks the strip where its days are.
            .onDrop(of: [.porridgeNoteIDs], delegate: DayStripDropDelegate(handle: handle, context: context))
    }
}

/// The UIKit strip of a `DayStripView`, kept across its updates (not observed).
@MainActor
final class DayStripHandle {
    weak var view: DayStripUIView?
}

private struct DayStripRepresentable: UIViewRepresentable {
    let model: DayStripModel
    let handle: DayStripHandle
    var onPick: (Date) -> Void

    func makeUIView(context: Context) -> DayStripUIView {
        let view = DayStripUIView()
        handle.view = view
        return view
    }

    func updateUIView(_ view: DayStripUIView, context: Context) {
        handle.view = view
        view.onPick = onPick
        StripDiagnostics.shared.measure(.stripUpdate) { view.apply(model) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DayStripUIView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 375
        return CGSize(width: width, height: DayStripUIView.height)
    }
}

/// A to-do dropped on a day of the strip: the day under the finger lights up and takes it.
private struct DayStripDropDelegate: DropDelegate {
    let handle: DayStripHandle
    let context: ModelContext

    private func key(_ info: DropInfo) -> String? {
        guard let key = handle.view?.dayKey(at: info.location), DayDragState.shared.accepts(.day(key)) else { return nil }
        return key
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.porridgeNoteIDs])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let state = DayDragState.shared
        guard let key = key(info) else {
            if state.targeted?.hasPrefix("strip-") == true { state.targeted = nil }
            return DropProposal(operation: .cancel)
        }
        if state.targeted != "strip-" + key { state.targeted = "strip-" + key }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if DayDragState.shared.targeted?.hasPrefix("strip-") == true { DayDragState.shared.targeted = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let key = key(info) else {
            DayDragState.shared.end()
            return false
        }
        return DayDragState.shared.drop(on: .day(key), info: info, in: context)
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
