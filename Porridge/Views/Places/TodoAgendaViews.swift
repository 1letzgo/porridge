import SwiftUI

// MARK: - The To-dos agenda (woday stage 4)

/// The measures of the agenda's day column.
enum TodoAgendaColumn {
    /// The column at the default text size (it grows with the text up to `maxWidth`).
    static let width: CGFloat = 70
    static let maxWidth: CGFloat = 92
    static let gap: CGFloat = 10
}

/// A row of the agenda as an entry's row takes it (`ListRowLink` sets the column inside its row, as Today's timeline
/// does with its time; `NoteRow` leaves out the kind's icon, E5, and says the due day only where the column does not).
struct AgendaRowStyle: Equatable {
    enum Tone: Equatable { case late, today, plain, quiet }

    /// The column's words: only on the first row of a block; nil on the others (the column stays, so they line up).
    var title: String?
    var detail: String?
    var tone: Tone = .plain
    /// The footer says the due day (Overdue, Later); elsewhere the column says it.
    var showsDueDay = false
    /// A to-do in no bowl says "Inbox" in its footer (All Bowls); with a bowl filter the footer names no place.
    var namesInbox = false
    /// The last row of its block: the line under it runs across the row, closing the block.
    var endsBlock = false

    init(block: Todos.AgendaBlock, isFirst: Bool, isLast: Bool, namesInbox: Bool) {
        title = isFirst ? block.title : nil
        detail = isFirst ? block.detail : nil
        tone = block.isLate ? .late : block.isToday ? .today : block.kind == .done ? .quiet : .plain
        showsDueDay = block.showsDueDay
        self.namesInbox = namesInbox
        endsBlock = isLast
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
    /// An entry's row in the agenda (`NoteListRow`): the column is drawn inside its `ListRowLink`.
    func agendaRow(_ style: AgendaRowStyle) -> some View {
        environment(\.agendaRow, style)
    }

    /// The day column of `agendaRow` when one is set, else the row as it is.
    @ViewBuilder
    func agendaColumnIfAny(_ style: AgendaRowStyle?) -> some View {
        if let style {
            modifier(AgendaColumnModifier(style: style))
        } else {
            self
        }
    }

    /// The line under a row of the agenda: from the text on inside a block, across the row under its last row.
    @ViewBuilder
    func agendaSeparatorIfAny(_ style: AgendaRowStyle?) -> some View {
        if let style {
            modifier(AgendaSeparator(style: style))
        } else {
            self
        }
    }
}

private struct AgendaColumnModifier: ViewModifier {
    let style: AgendaRowStyle
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var width = TodoAgendaColumn.width
    /// The column's two lines: a row of one line (no footer) grows to them, so they are not squeezed.
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 36

    func body(content: Content) -> some View {
        // One shape of view for every text size (no `if`), so the row keeps its list traits; the largest sizes drop
        // the column (the block's head is then a section head over it).
        let column = !typeSize.isAccessibilitySize
        let shown = min(width, TodoAgendaColumn.maxWidth)
        content
            .frame(minHeight: column && style.title != nil ? height : 0, alignment: .topLeading)
            .padding(.leading, column ? shown + TodoAgendaColumn.gap : 0)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title ?? "")
                        .font(.footnote.weight(.heavy))
                        .foregroundStyle(tint)
                    Text(style.detail ?? "")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: shown, alignment: .leading)
                .padding(.top, 1)
                .opacity(column ? 1 : 0)
                // The block's head says it to VoiceOver (`AgendaBlockHead`).
                .accessibilityHidden(true)
            }
    }

    /// Overdue red, Today in the strong green (bold, 4.5:1 and more: `brandTaskText` is about 4.4:1 on white), a
    /// bowl's done ones grey, every other day the text's own color.
    private var tint: Color {
        switch style.tone {
        case .late: .brandDangerText
        case .today: .brandTaskStrongText
        case .plain: .primary
        case .quiet: .secondary
        }
    }
}

private struct AgendaSeparator: ViewModifier {
    let style: AgendaRowStyle
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var width = TodoAgendaColumn.width

    func body(content: Content) -> some View {
        let inset = typeSize.isAccessibilitySize || style.endsBlock ? 0 : min(width, TodoAgendaColumn.maxWidth) + TodoAgendaColumn.gap
        content
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + inset }
    }
}

/// The head of a block of the agenda. At the usual text sizes the day column says the day, so the head is a line no
/// one sees that VoiceOver reads as a heading ("Wednesday, 2 December", then "1 to-do"); with the largest text sizes
/// the column gives way and the head is a section head ("Wed 2 Dec 1").
struct AgendaBlockHead: View {
    let block: Todos.AgendaBlock
    var isFirst = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ListHeader(
                    title: block.heading, count: block.notes.count,
                    tint: block.isLate ? .red : block.kind == .done ? .secondary : .brandTask, isFirst: isFirst
                )
                .accessibilityElement(children: .ignore)
            } else {
                // A text, not a shape: a heading VoiceOver and the tests find, one point high and without color.
                Text(block.spoken)
                    .font(.caption2)
                    .foregroundStyle(.clear)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 1)
                    .clipped()
                    .listRowInsets(EdgeInsets())
            }
        }
        // A row of its own, not a section's head: a plain list keeps air above every head, which put a gap between
        // the blocks (the list sets `defaultMinListRowHeight` to 0 for it).
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .selectionDisabled()
        .accessibilityLabel(block.spoken)
        .accessibilityValue(Todos.countText(block.notes.count))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("AgendaBlock-" + block.title)
    }
}

/// The blocks of the agenda as rows of a card list: each block its head (`AgendaBlockHead`), then the ordinary entry
/// rows with the day column (`agendaRow`), their swipes, long press and box unchanged. The list sets
/// `defaultMinListRowHeight` to 0 (`agendaList`), so a head takes one point.
struct AgendaSections<Row: View>: View {
    let blocks: [Todos.AgendaBlock]
    /// "Inbox" in the footer of a to-do in no bowl.
    var namesInbox = true
    @ViewBuilder var row: (Note) -> Row

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
            AgendaBlockHead(block: block, isFirst: index == 0)
                .id("head-" + block.id)
            ForEach(block.notes) { note in
                let isLast = note.id == block.notes.last?.id
                row(note)
                    .agendaRow(AgendaRowStyle(block: block, isFirst: note.id == block.notes.first?.id, isLast: isLast, namesInbox: namesInbox))
                    // The last row of the page has no line under it; the last of a block a line across.
                    .listRowSeparator(isLast && index == blocks.count - 1 ? .hidden : .visible, edges: .bottom)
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
    /// A list that holds the agenda: rows may be lower than the usual minimum (the blocks' heads are one point high).
    func agendaList() -> some View {
        environment(\.defaultMinListRowHeight, 0)
    }
}
