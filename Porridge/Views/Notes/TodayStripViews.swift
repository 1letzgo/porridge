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
    /// The strip's height: the week and its grabber, more while the month opens (set by the UIKit strip as it moves,
    /// owner, 2026-12-04: "Today, kalenderleiste soll zur monatsandicht herunter gezogen werden können"). Not kept: the
    /// strip starts as the week at every launch.
    @State private var height = DayStripUIView.collapsedHeight

    var body: some View {
        // Read here so a to-do dragged over a day lights it up (only changes while a to-do is dragged).
        let targeted = DayDragState.shared.targeted
        let model = DayStripModel(
            index: index, shown: Calendar.current.startOfDay(for: shown), now: now, returns: returns,
            targetedKey: targeted.flatMap { $0.hasPrefix("strip-") ? String($0.dropFirst(6)) : nil },
            reportsDropPlaces: usesSystemBars
        )
        DayStripRepresentable(model: model, handle: handle, height: $height, onPick: onPick)
            .frame(height: height)
            // A to-do dragged onto a day gets it as its due day (woday stage 5). iPhone: the strip above the list takes
            // it; iPad: the list's catcher lies over it and asks the strip where its days are.
            .onDrop(of: [.porridgeNoteIDs], delegate: DayStripDropDelegate(handle: handle, context: context))
            // Direction 3: the week (and the month it opens into) on a pale blue surface, 4 pt inside the page's
            // margin; the grabber stays below it on the page.
            .padding(.horizontal, Space.pageMargin)
            .background(alignment: .top) {
                RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
                    .fill(Color.surfaceStrip)
                    .overlay(RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous).strokeBorder(Color.surfaceStripEdge, lineWidth: 1))
                    .frame(height: max(height - DayStripUIView.grabberHeight, 0))
                    .padding(.horizontal, Space.pageMargin - Space.xs)
                    .accessibilityHidden(true)
            }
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
    @Binding var height: CGFloat
    var onPick: (Date) -> Void

    func makeUIView(context: Context) -> DayStripUIView {
        let view = DayStripUIView()
        handle.view = view
        return view
    }

    func updateUIView(_ view: DayStripUIView, context: Context) {
        handle.view = view
        view.onPick = onPick
        // Every frame of an opening: the new height without an animation of SwiftUI's own (the strip moves itself).
        let height = $height
        view.onHeight = { new in
            guard abs(new - height.wrappedValue) > 0.01 else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { height.wrappedValue = new }
        }
        StripDiagnostics.shared.measure(.stripUpdate) { view.apply(model) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DayStripUIView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 375
        return CGSize(width: width, height: uiView.currentHeight)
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
        VStack(spacing: Space.s) {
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
        .padding(Space.cardPadding)
        .frame(minWidth: 320)
        .onChange(of: selection) { _, new in onPick(Calendar.current.startOfDay(for: new)) }
    }
}

extension View {
    /// A row on top of Today's list (the strip, the hint): across the whole width, on the page's ground.
    func todayTopRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()
    }
}
