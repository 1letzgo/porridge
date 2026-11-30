import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dragging a to-do onto a day (woday stage 5)

extension UTType {
    /// Entries dragged inside the app (their ids), the type the Mac's pasteboard uses too. Declared in the app's
    /// Info.plist; only this app reads it, so a row dropped on a text field or another app brings nothing.
    static let porridgeNoteIDs = UTType(exportedAs: "de.letzgo.porridge.note-ids")
}

/// The drag of an open to-do going on (iPhone, iPad): what is dragged, whether the drag really moves (the agenda then
/// shows its empty days as places, `Todos.agenda(emptyDays:)`), the places a drop can land on and the one under the
/// finger (its highlight). SwiftUI says when a drag begins (`onDrag`) but not when it ends: the item's provider goes
/// when the drag is over (`DayDragProvider`), and a drop ends it too.
///
/// A list (`List`) hands a drop to none of its rows, nor to a drop target on the list itself: while a to-do is dragged
/// a clear layer lies over such a list and takes the drop (`dayDropCatcher`), finding the place under the finger by the
/// frames its rows report (`dayDropPlace`). Outside a list (the iPhone's week strip) a place takes drops itself
/// (`dayDropTarget`).
@MainActor
@Observable
final class DayDragState {
    static let shared = DayDragState()

    /// A place a drop can land on: a day of the strip, a block of the agenda, the sidebar's Today.
    struct Place {
        /// The catcher it belongs to (its coordinate space).
        let space: String
        /// The place's name in `targeted` ("agenda-today", "strip-2026-12-03", "sidebar-today").
        let id: String
        /// What it takes (nil: nothing, as Overdue).
        let target: DayDrop.Target?
        let frame: CGRect
    }

    /// The entries dragged.
    private(set) var notes: [Note] = []
    /// The drag has moved over a list that takes drops (not only a long press that opened the menu).
    private(set) var isActive = false
    /// The place under the finger.
    var targeted: String?
    /// Where the places are, by their row. Not observed: it changes with every scroll.
    @ObservationIgnored var places: [String: Place] = [:]
    @ObservationIgnored private var session = 0

    /// A drag is going on (or a long press that may become one).
    var hasDrag: Bool { !notes.isEmpty }

    /// A drag begins with these entries: the provider of its item ends it again when it goes.
    func begin(_ notes: [Note]) -> NSItemProvider {
        // A list may ask another row for a drag item while one is dragged over it: the drag stays the first one's.
        if isActive, !self.notes.isEmpty {
            let provider = NSItemProvider()
            return provider
        }
        session += 1
        let current = session
        self.notes = notes
        isActive = false
        targeted = nil
        let provider = DayDragProvider { [weak self] in self?.end(current) }
        let ids = notes.map(\.id.uuidString).joined(separator: "\n")
        provider.registerDataRepresentation(forTypeIdentifier: UTType.porridgeNoteIDs.identifier, visibility: .ownProcess) { done in
            done(Data(ids.utf8), nil)
            return nil
        }
        provider.suggestedName = notes.first?.displayTitle
        return provider
    }

    /// Where each catcher's layer lies on the screen: a drop's point is the layer's own, the places' frames the screen's.
    @ObservationIgnored var catcherOrigins: [String: CGPoint] = [:]

    /// The place under a point of a catcher's layer.
    func place(at point: CGPoint, in space: String) -> Place? {
        let origin = catcherOrigins[space] ?? .zero
        let onScreen = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        return places.values.first { $0.space == space && $0.frame.contains(onScreen) }
    }

    /// The drag is over a list that takes drops: the agenda's empty days come.
    func confirm() {
        guard !notes.isEmpty, !isActive else { return }
        isActive = true
    }

    /// The drag is over (dropped, cancelled, or the menu opened instead).
    func end(_ ending: Int? = nil) {
        guard ending == nil || ending == session else { return }
        notes = []
        isActive = false
        targeted = nil
    }

    /// Drops the dragged entries on a target (`DayDrop.perform`, with its undo toast) and ends the drag.
    /// The entries are read from the drop's own item (the list may ask a row for a drag item again while one is
    /// going on, so what `begin` was told last is not always what is dragged).
    func drop(on target: DayDrop.Target?, info: DropInfo, in context: ModelContext) -> Bool {
        let fallback = self.notes
        end()
        guard let target, let provider = info.itemProviders(for: [.porridgeNoteIDs]).first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.porridgeNoteIDs.identifier) { data, _ in
            let ids = data.flatMap { String(data: $0, encoding: .utf8) }?
                .split(separator: "\n").compactMap { UUID(uuidString: String($0)) } ?? []
            Task { @MainActor in
                let found = ids.isEmpty ? [] : ((try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { ids.contains($0.id) }))) ?? [])
                let notes = found.isEmpty ? fallback : found
                withAnimation(.snappy) { _ = DayDrop.perform(notes, on: target, in: context) }
            }
        }
        return true
    }

    /// Whether the dragged entries would change on a target (the drop is offered, the place lights up).
    func accepts(_ target: DayDrop.Target?) -> Bool {
        guard let target else { return false }
        return DayDrop.plan(notes, on: target).accepts
    }
}

/// The provider of a dragged to-do: it goes once the drag is over, which ends `DayDragState`.
final class DayDragProvider: NSItemProvider {
    private let onEnd: @MainActor () -> Void

    init(onEnd: @escaping @MainActor () -> Void) {
        self.onEnd = onEnd
        super.init()
    }

    deinit {
        let onEnd = onEnd
        Task { @MainActor in onEnd() }
    }
}

/// A place outside a list that takes a dragged to-do itself (the iPhone's week strip).
struct DayDropDelegate: DropDelegate {
    let target: DayDrop.Target?
    /// The place's name in `DayDragState.targeted`.
    let id: String
    let context: ModelContext

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.porridgeNoteIDs]) && DayDragState.shared.accepts(target)
    }

    func dropEntered(info: DropInfo) {
        DayDragState.shared.targeted = id
    }

    func dropExited(info: DropInfo) {
        if DayDragState.shared.targeted == id { DayDragState.shared.targeted = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        DayDragState.shared.drop(on: target, info: info, in: context)
    }
}

/// The clear layer over a list while a to-do is dragged (`dayDropCatcher`): the place under the finger lights up and
/// takes the drop.
private struct DayDropCatcherDelegate: DropDelegate {
    let space: String
    let context: ModelContext

    func validateDrop(info: DropInfo) -> Bool {
        guard info.hasItemsConforming(to: [.porridgeNoteIDs]) else { return false }
        DayDragState.shared.confirm()
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let state = DayDragState.shared
        guard let place = state.place(at: info.location, in: space), state.accepts(place.target) else {
            if state.targeted != nil { state.targeted = nil }
            return DropProposal(operation: .cancel)
        }
        if state.targeted != place.id { state.targeted = place.id }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        DayDragState.shared.targeted = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let state = DayDragState.shared
        let place = state.place(at: info.location, in: space)
        guard let place, state.accepts(place.target) else {
            state.end()
            return false
        }
        return state.drop(on: place.target, info: info, in: context)
    }
}

extension View {
    /// An open to-do's row can be dragged onto a day (not while choosing several, not in a bowl shared to view only).
    func dayDragSource(_ note: Note, enabled: Bool) -> some View {
        modifier(DayDragSource(note: note, enabled: enabled))
    }

    /// A place outside a list that takes a dragged to-do itself.
    func dayDropTarget(_ target: DayDrop.Target?, id: String, context: ModelContext) -> some View {
        onDrop(of: [.porridgeNoteIDs], delegate: DayDropDelegate(target: target, id: id, context: context))
    }

    /// A place inside a list (`dayDropCatcher` of the same `space`): it reports where it is on the screen.
    /// `enabled` false: it is not inside that list (the iPhone's strip stands above Today's list).
    ///
    /// Measured by a clear background of the same frame, not on the row itself: `onGeometryChange` and `onDisappear`
    /// straight on a list row hid its list traits from the list, which then gave the row its own insets (16 pt
    /// leading, about 15 pt above and below) instead of the card list's 20 and 10: the agenda began further out and
    /// its rows stood 10 pt taller than in the Inbox and Today (owner, 2026-11-29).
    /// Not enabled, nothing is measured (no work with every point of a scroll).
    func dayDropPlace(_ key: String, space: String, id: String, target: DayDrop.Target?, enabled: Bool = true) -> some View {
        background {
            if enabled {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        DayDragState.shared.places[space + "|" + key] = DayDragState.Place(space: space, id: id, target: target, frame: frame)
                    }
                    .onDisappear { DayDragState.shared.places[space + "|" + key] = nil }
                    .accessibilityHidden(true)
            }
        }
    }

    /// A list whose places (`dayDropPlace`) take a dragged to-do: while one is dragged a clear layer lies over it and
    /// takes the drop. A tap on the layer (no drag after all) takes it away.
    func dayDropCatcher(space: String, context: ModelContext) -> some View {
        overlay {
                if DayDragState.shared.hasDrag {
                    Color.clear
                        .contentShape(Rectangle())
                        .onDrop(of: [.porridgeNoteIDs], delegate: DayDropCatcherDelegate(space: space, context: context))
                        .onTapGesture { DayDragState.shared.end() }
                        .accessibilityHidden(true)
                        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin in
                            DayDragState.shared.catcherOrigins[space] = origin
                        }
                }
            }
    }
}

/// The names of the lists that take a dragged to-do (their places and their catcher).
enum DayDropSpace {
    static let agenda = "DayDrop-agenda"
    static let today = "DayDrop-today"
    static let sidebar = "DayDrop-sidebar"
}

private struct DayDragSource: ViewModifier {
    let note: Note
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.onDrag { DayDragState.shared.begin([note]) }
        } else {
            content
        }
    }
}

/// An empty day of the agenda while a to-do is dragged: the day column and a dashed place ("Due Thu 3 Dec" when the
/// finger is over it).
struct AgendaDropSlot: View {
    let block: Todos.AgendaBlock
    let isTargeted: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var width = TodoAgendaColumn.width

    var body: some View {
        let column = !typeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: TodoAgendaColumn.gap) {
            if column {
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.title)
                        .font(.footnote.weight(.heavy))
                        .foregroundStyle(block.isToday ? Color.brandTaskStrongText : .primary)
                    Text(block.date ?? "")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: min(width, TodoAgendaColumn.maxWidth), alignment: .leading)
            }
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.brandSky.opacity(isTargeted ? 1 : 0.6), style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.5, dash: isTargeted ? [] : [5, 4]))
                .background(Color.brandSky.opacity(isTargeted ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(height: 36)
                .overlay {
                    if isTargeted, let target = DayDrop.target(for: block.kind) {
                        Text(DayDrop.label(target, count: DayDragState.shared.notes.count))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.brandSkyText)
                    }
                }
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}
