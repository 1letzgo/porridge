import SwiftUI

// MARK: - The To-dos agenda (woday stage 4)

/// A row of the agenda as an entry's row takes it: its block says the day in its head (`AgendaBlockHead`), so the
/// footer says the due day only where the head does not (Overdue, Later), and a to-do in no bowl says "Inbox".
struct AgendaRowStyle: Equatable {
    /// The footer says the due day (Overdue, Later); elsewhere the block's head says it.
    var showsDueDay = false
    /// A to-do in no bowl says "Inbox" in its footer (All Bowls); with a bowl filter the footer names no place.
    var namesInbox = false
    /// A to-do dragged over the block (woday stage 5): its rows in a sky wash.
    var isTargeted = false

    init(block: Todos.AgendaBlock, namesInbox: Bool, isTargeted: Bool = false) {
        showsDueDay = block.showsDueDay
        self.namesInbox = namesInbox
        self.isTargeted = isTargeted
    }
}

private struct AgendaRowKey: EnvironmentKey {
    static let defaultValue: AgendaRowStyle? = nil
}

extension EnvironmentValues {
    var agendaRow: AgendaRowStyle? {
        get { self[AgendaRowKey.self] }
        set { self[AgendaRowKey.self] = newValue }
    }
}

extension View {
    /// An entry's row in the agenda (`NoteListRow`): its footer and the drag's wash are set inside its `ListRowLink`.
    func agendaRow(_ style: AgendaRowStyle) -> some View {
        environment(\.agendaRow, style)
    }

    /// A to-do dragged over the row's block (woday stage 5): the row in a sky wash, where it would land.
    func agendaTargetWashIfAny(_ style: AgendaRowStyle?) -> some View {
        background {
            if style?.isTargeted == true {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.brandSky.opacity(0.16))
                    .padding(-4)
            }
        }
    }
}

/// The head of a block of the agenda: a section head as everywhere else in the app (`ListHeader`: "Overdue 1",
/// "Today 3", "Mon 7 Dec 1", "No Date 7"), Overdue red, a bowl's Done grey, the rest the to-dos' green. From
/// 2026-11-29 to 2026-12-02 a day column beside the rows said the day and the head was a line no one saw, except with
/// the largest text sizes; the owner missed the headings (2026-12-02: "Todo View fehlen die Überschriften").
struct AgendaBlockHead: View {
    let block: Todos.AgendaBlock
    var isFirst = false

    var body: some View {
        ListHeader(
            title: block.heading, count: block.notes.count,
            tint: block.isLate ? .red : block.kind == .done ? .secondary : .brandTask, isFirst: isFirst
        )
        // One heading for VoiceOver: "Wednesday, 2 December", "1 to-do".
        .accessibilityElement(children: .combine)
        .accessibilityLabel(block.spoken)
        .accessibilityValue(Todos.countText(block.notes.count))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("AgendaBlock-" + block.title)
    }
}

/// The blocks of the agenda as sections of a card list, each under its head (`AgendaBlockHead`, pinned while its rows
/// scroll, as the sections of Group By Bowl or Priority; with the largest text sizes its first row, `CardSection`),
/// its rows the ordinary entry rows (`agendaRow`) with their swipes, long press and box.
///
/// Each block takes a dragged to-do (woday stage 5, `DayDrop`): a day sets that day, Later the first day after the
/// week (a later one keeps its own), No Date takes the day away; Overdue and Done take nothing. The list around it
/// takes the drop (`dayDropCatcher`) and finds the block by its rows' frames. While a to-do is dragged over it the
/// empty days of the week stand as dashed places (`Todos.agenda(emptyDays:)`, `AgendaDropSlot`).
struct AgendaSections<Row: View>: View {
    let blocks: [Todos.AgendaBlock]
    /// "Inbox" in the footer of a to-do in no bowl.
    var namesInbox = true
    @ViewBuilder var row: (Note) -> Row

    var body: some View {
        let drag = DayDragState.shared
        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
            let target = DayDrop.target(for: block.kind)
            let targeted = drag.targeted == "agenda-" + block.id
            CardSection {
                if block.notes.isEmpty {
                    // An empty day while a to-do is dragged.
                    AgendaDropSlot(block: block, isTargeted: targeted)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                        .dayDropPlace("slot-" + block.id, space: DayDropSpace.agenda, id: "agenda-" + block.id, target: target)
                }
                ForEach(block.notes) { note in
                    row(note)
                        .agendaRow(AgendaRowStyle(block: block, namesInbox: namesInbox, isTargeted: targeted))
                        // As in every section: no line under its last row (the next head has its own).
                        .lastInSection(note.id == block.notes.last?.id)
                        // The list finds the block under a dragged to-do by its rows (`dayDropCatcher` on the list).
                        .dayDropPlace("note-" + note.id.uuidString, space: DayDropSpace.agenda, id: "agenda-" + block.id, target: target)
                }
            } header: {
                AgendaBlockHead(block: block, isFirst: index == 0)
            }
        }
    }
}

/// What the To-dos page's Show narrows it to, as a chip under the search field: "Kitchen Renovation ×" (violet, the
/// bowl's folder) or "Inbox ×"; a tap shows every bowl again.
struct TodoShowChip: View {
    let name: String
    let isInbox: Bool
    let onClear: () -> Void

    var body: some View {
        HStack {
            Button(action: onClear) {
                HStack(spacing: 5) {
                    Image(systemName: isInbox ? "tray" : "folder")
                    Text(name)
                        .lineLimit(1)
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isInbox ? Color.brandSkyText : Color.brandProjectText)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background((isInbox ? Color.brandSky : Color.brandProject).opacity(0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Showing \(name)"))
            .accessibilityHint(String(localized: "Shows the to-dos of every bowl"))
            .accessibilityIdentifier("TodosShowChip")
            Spacer(minLength: 0)
        }
    }
}

extension View {
    /// A list that holds the agenda: rows may be lower than the usual minimum (an empty day's place while a to-do is
    /// dragged).
    func agendaList() -> some View {
        environment(\.defaultMinListRowHeight, 0)
    }
}
