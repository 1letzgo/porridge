import SwiftData
import SwiftUI

struct NoteRow: View {
    let note: Note
    let stage: String?
    /// Bowl names to show in the footer (a list of several bowls' notes); empty shows none.
    var buckets: [String] = []
    /// In the Inbox's list: how long the entry has been waiting there.
    var showsInboxAge = false
    /// The suggested bowl of an Inbox entry: "✦ Bowl" at the end of the footer, a tap files it (`onFile`).
    var suggestion: NoteFolder?
    var onFile: () -> Void = {}
    /// The appointments an Inbox entry's summary suggests: one navy line under the footer, a tap shows them (`onEvents`).
    var events: [EventSuggestion] = []
    var onEvents: () -> Void = {}
    /// The row's form: an entry's usual two lines, or one line under the appointment it is linked to.
    var form: Form = .standard

    enum Form: Equatable {
        case standard
        /// Under its appointment (Today, a bowl; owner, 2026-11-30: chose proposal A): one line, the kind's symbol in
        /// the flucht of the appointment's title (`LinkedEntryLayout`). `hasNext`: another entry of the appointment
        /// follows, a hairline from the text on parts them.
        case underAppointment(hasNext: Bool)
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Environment(\.ticksLeaveList) private var ticksLeaveList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editMode) private var editMode
    /// A row of a bowl's To-dos agenda (woday stage 4): the footer says the due day only where the block's head does not.
    @Environment(\.agendaRow) private var agendaRow

    /// The list is choosing several entries (`List(selection:)` in edit mode).
    private var isChoosing: Bool { editMode?.wrappedValue.isEditing == true }

    var body: some View {
        // An entry deleted for good while this view was alive (`Note.isGoneForGood`): drawn once more before its list
        // lets go of it, it draws nothing instead of reading what it no longer has.
        if note.isGoneForGood {
            EmptyView()
        } else if case .underAppointment(let hasNext) = form {
            LinkedEntryRow(note: note, stage: stage, hasNext: hasNext, isChoosing: isChoosing) {
                withAnimation(Todos.tickAnimation(reduceMotion: reduceMotion)) { Todos.tick(note, leavesList: ticksLeaveList, in: context) }
            }
        } else {
            row
        }
    }

    @ViewBuilder
    private var row: some View {
        // Plain notes are sky blue, recorded meetings navy, saved links orange, to-dos green.
        HStack(alignment: .top, spacing: ThingsRowIcon.spacing) {
            ThingsRowIcon(systemImage: note.kindSymbol, tint: tint, isPinned: note.isPinned)
                .accessibilityLabel(note.kindName)
                .padding(.top, Space.xxs)
            // Read once for the row, not in each footer `ViewThatFits` tries (code review, 2026-11-30).
            let model = EntryRowModel.current(note, bucketNames: buckets, showsInboxAge: showsInboxAge,
                                              agenda: agendaRow.map { .init(showsDueDay: $0.showsDueDay) },
                                              stage: stage, style: .phone)
            // No picture with the largest text sizes: the text needs the width.
            let thumbnail = note.attachmentsData == nil || typeSize.isAccessibilitySize ? nil : note.attachments.first(where: { $0.kind != .file })
            VStack(alignment: .leading, spacing: Space.xs) {
              VStack(alignment: .leading, spacing: Space.xs) {
                // Direction 3: the title semibold in navy; done, medium and grey, struck through.
                titleText
                    .font(.rowTitle.weight(note.isDone ? .medium : .semibold))
                    .foregroundStyle(note.isDone ? Color.secondary : Color.brandNavy.readable)
                    .strikethrough(note.isDone, color: .secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .accessibilityLabel(note.todoPriority.map { "\($0.accessibilityLabel), \(note.displayTitle)" } ?? note.displayTitle)
                // A document says what it is: "Invoice · Telekom · 119,00 € · 2 Mar 2026".
                let document = note.isDocument ? note.documentInfo.flatMap { $0.isEmpty ? nil : $0.line } : nil
                if let document {
                    Text(document)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.brandNavy)
                        .lineLimit(1)
                }
                if !note.preview.isEmpty {
                    Text(note.preview)
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                        .lineLimit(document == nil ? 2 : 1)
                }
              }
              // The footer must start below the picture, which is beside the text above it.
              .frame(minHeight: thumbnail == nil ? 0 : 52, alignment: .top)
                // The full line when there is room (narrow sidebar on the Mac); otherwise without domain and speakers.
                // With the largest text sizes the parts wrap onto as many lines as they need: one line would push the
                // row wider than the screen (and cut off its start).
                Group {
                    if typeSize.isAccessibilitySize {
                        WrapLayout(spacing: Space.s, lineSpacing: Space.xxs) { footer(model, compact: false, wraps: true) }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Space.s) { footer(model, compact: false) }
                            HStack(spacing: Space.s) { footer(model, compact: true) }
                            // Today's timeline in a longer language or a narrow column: a to-do's due day speaks for
                            // the date, which was cut to "3. Dez. 17…" before.
                            HStack(spacing: Space.s) { footer(model, compact: true, dueForDate: true) }
                        }
                        .lineLimit(1)
                    }
                }
                .font(.rowMeta)
                .foregroundStyle(.secondary)
                .padding(.top, Space.xxs)
                // Under a picture the line runs on to its trailing edge (the picture, the gap before it and the
                // spacing around the spacer), so the status ends where it does in rows without one.
                .padding(.trailing, thumbnail == nil ? 0 : -76)
                // Its summary's appointments, without opening it (owner, 2026-12-04).
                if !events.isEmpty {
                    EventSuggestionLine(events: events, action: onEvents)
                        .padding(.trailing, thumbnail == nil ? 0 : -76)
                }
                // Someone else added or changed it in a shared bowl, and it was not opened here since.
                if let activity = model.activity {
                    SharedActivityLabel(text: activity)
                }
            }
            // The first picture or PDF of the note, small.
            if let attachment = thumbnail {
                Spacer(minLength: 0)
                RowThumbnail(attachment: attachment)
            }
            // A to-do is ticked right in the list, with its box at the end of the row; a deleted one only shows it.
            if note.isTodo {
                Spacer(minLength: 0)
                TodoCheckbox(isDone: note.isDone, size: 26, progress: note.todoProgress) {
                    withAnimation(Todos.tickAnimation(reduceMotion: reduceMotion)) { Todos.tick(note, leavesList: ticksLeaveList, in: context) }
                }
                .disabled(note.isDeleted || BowlSharing.shared.isReadOnly(note))
                // While choosing several (Inbox, To-dos, a bowl) the box only shows the state: a tap chooses the row,
                // the selection circle at its start says so, and nothing is ticked by accident.
                .allowsHitTesting(!isChoosing)
                .accessibilityHidden(isChoosing)
                .frame(maxHeight: .infinity)
                .todoBoxColumn()
            }
        }
    }

    /// The title; a to-do with a priority has "!!!", "!!" or "!" before it in navy, the app's dark accent (red is late,
    /// orange is links), dimmed with the title once it is done.
    private var titleText: Text {
        guard let priority = note.todoPriority else { return Text(note.displayTitle) }
        let marks = Text(priority.marks).fontWeight(.bold).foregroundStyle(note.isDone ? Color.secondary : Color.brandNavy)
        return Text("\(marks) \(note.displayTitle)")
    }

    private var tint: Color { Color(note.kindColor) }

    /// The parts of the footer (`EntryRowModel`), drawn. `compact`: a narrow row, without the parts that give way
    /// (`Part.givesWayWhenNarrow`). `wraps`: laid out by a `WrapLayout` (largest text sizes), so no part keeps a width
    /// wider than the row and there is no spacer. `dueForDate`: the narrowest row, without the date where a due day stands.
    @ViewBuilder
    private func footer(_ model: EntryRowModel, compact: Bool, wraps: Bool = false, dueForDate: Bool = false) -> some View {
        let dueParts = model.parts.filter(\.isDuePart)
        let parts = model.parts.filter { !(compact && $0.givesWayWhenNarrow) && !(dueForDate && !dueParts.isEmpty && $0.role == .date) }
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            // The due day, its repeat and its bell are one group, spoken as one; it stands where its first part is.
            if part.isDuePart {
                if part.role == dueParts.first?.role { DueGroup(parts: dueParts, label: EntryRowModel.dueAccessibility(note)) }
            } else {
                FooterPart(part: part, compact: compact, wraps: wraps)
            }
        }
        if !wraps { Spacer(minLength: Space.s) }
        // The state keeps its width; the domain gives way first.
        Group {
            if let badge = model.badge {
                StatusBadge(badge)
            }
        }
        .keepsWidth(!wraps)
        // The suggested bowl as one violet word: a tap files the entry there (with Undo).
        if let suggestion {
            SuggestionWord(name: suggestion.name, onFile: onFile)
                .layoutPriority(1)
        }
    }
}

/// The measures of an entry's row under its appointment (Today, a bowl; owner, 2026-11-30: chose proposal A, "Bündig
/// am Titel"): the kind's symbol where the appointment's title starts (`ThingsRowIcon.titleLeading`), its title
/// `textOffset` after that, a to-do's box in the middle of the appointment's ⋯ button (`AppointmentRow.menuSize`).
enum LinkedEntryLayout {
    /// The symbol's column at the default text size (it grows with the text as the tiles do, up to `maxSymbolWidth`).
    static let symbolWidth: CGFloat = 18
    static let maxSymbolWidth: CGFloat = 25
    /// From the symbol's column to the title.
    static let symbolGap: CGFloat = 8
    /// The row's content at the least (the list's 10 pt above and below make the 44 pt of a row).
    static let minHeight: CGFloat = 44 - 2 * 10

    /// From the appointment's title (the symbol's leading edge) to the entry's title.
    static func textOffset(scaledSymbol: CGFloat) -> CGFloat {
        min(scaledSymbol, maxSymbolWidth) + symbolGap
    }
}

/// An entry under the appointment it is linked to, in one line (`NoteRow.Form.underAppointment`): no tile, the kind's
/// symbol in its color in the flucht of the appointment's title, the title cut with "…", at the end the time it was made
/// (a day before today: the day) or a to-do's due day in green (late: red), or the state of its processing in place of
/// these; a to-do's box in the middle of the appointment's ⋯ button. What does not fit gives way before the title. With
/// the largest text sizes the title takes up to three lines and the detail goes under it.
private struct LinkedEntryRow: View {
    let note: Note
    let stage: String?
    let hasNext: Bool
    let isChoosing: Bool
    let onTick: () -> Void

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = ThingsRowIcon.size
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = LinkedEntryLayout.symbolWidth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let model = EntryRowModel.current(note, stage: stage, style: .phone)
        let lead = ThingsRowIcon.titleLeading(scaledSize: tileSize)
        let column = min(symbolWidth, LinkedEntryLayout.maxSymbolWidth)
        let tint = Color(note.kindColor)
        HStack(spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: LinkedEntryLayout.symbolGap) {
                Image(systemName: note.kindSymbol)
                    .font(.subheadline.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(tint.readable)
                    .frame(width: column)
                    .overlay(alignment: .topTrailing) {
                        if note.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(Color.brandNavy.readable)
                                .offset(x: 4, y: -4)
                        }
                    }
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        title(lines: 3)
                        detail(model).fixedSize(horizontal: false, vertical: true)
                    }
                } else if model.badge != nil {
                    // The state is never left out: the title gives way to it.
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        title()
                        Spacer(minLength: 0)
                        detail(model).fixedSize()
                    }
                } else {
                    // The time or the due day only where the whole title fits beside it; else the title alone.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            title()
                            Spacer(minLength: 0)
                            detail(model).fixedSize()
                        }
                        HStack(spacing: 0) {
                            title()
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .padding(.leading, lead)
            .frame(maxWidth: .infinity, alignment: .leading)
            // One element with the kind said once (`EntryRowModel.linkedAccessibilityLabel`).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(EntryRowModel.linkedAccessibilityLabel(note, badge: model.badge))
            if note.isTodo {
                TodoCheckbox(isDone: note.isDone, size: 26, progress: note.todoProgress, toggle: onTick)
                    .disabled(note.isDeleted || BowlSharing.shared.isReadOnly(note))
                    .allowsHitTesting(!isChoosing)
                    .accessibilityHidden(isChoosing)
                    .todoBoxColumn()
            }
        }
        .frame(minHeight: LinkedEntryLayout.minHeight)
        // Between two entries of the appointment, from the text on, where the list's separator would be (the list's
        // room of 10 pt under the row).
        .overlay(alignment: .bottomLeading) {
            if hasNext {
                Rectangle()
                    .fill(Look.hairline)
                    .frame(height: 1 / displayScale)
                    .padding(.leading, lead + LinkedEntryLayout.textOffset(scaledSymbol: symbolWidth))
                    .offset(y: 10)
                    .accessibilityHidden(true)
            }
        }
    }

    private func title(lines: Int = 1) -> some View {
        titleText
            .font(.body.weight(note.isDone ? .medium : .semibold))
            .foregroundStyle(note.isDone ? Color.secondary : Color.brandNavy.readable)
            .strikethrough(note.isDone, color: .secondary)
            .lineLimit(lines)
            .accessibilityLabel(note.todoPriority.map { "\($0.accessibilityLabel), \(note.displayTitle)" } ?? note.displayTitle)
    }

    private var titleText: Text {
        guard let priority = note.todoPriority else { return Text(note.displayTitle) }
        let marks = Text(priority.marks).fontWeight(.bold).foregroundStyle(note.isDone ? Color.secondary : Color.brandNavy)
        return Text("\(marks) \(note.displayTitle)")
    }

    /// The state of the processing when there is one, else the time made or the due day.
    @ViewBuilder
    private func detail(_ model: EntryRowModel) -> some View {
        if let badge = model.badge {
            StatusBadge(badge)
        } else if let part = EntryRowModel.linkedDetail(note) {
            Text(part.text)
                .font(.subheadline.weight(part.isBold ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(Color(part.tone))
                .accessibilityLabel(part.role == .dueDay ? EntryRowModel.dueAccessibility(note) : part.text)
        }
    }
}

extension View {
    /// A to-do's box at the end of a row in the middle of a column as wide as an appointment's ⋯ button
    /// (`AppointmentRow.menuSize`), so boxes and ⋯ buttons stand in one flucht wherever they stand one above the other
    /// (Today, a bowl; 2026-11-30, after a look at proposal A). The column reaches into the row's spacing before it, so
    /// the text keeps most of its width; the box itself and its tap area stay as they were.
    func todoBoxColumn() -> some View {
        frame(width: AppointmentRow.menuSize)
            .padding(.leading, -(AppointmentRow.menuSize - 26) / 2)
    }
}

private extension EntryRowModel.Badge {
    /// The iPhone's colors of the state (the Mac's differ: "Summarized" is sky there; `NoteCellView`).
    var color: Color {
        switch kind {
        case .processing, .summarized: .accentColor
        case .failed: .red
        case .waiting: .secondary
        case .suggestedTodos: .brandTaskText
        }
    }
}

private extension StatusBadge {
    /// The row's state (`EntryRowModel.Badge`) as its symbol.
    init(_ badge: EntryRowModel.Badge) {
        self.init(text: badge.text, symbol: badge.symbol, count: badge.count, color: badge.color, spinning: badge.isSpinning)
    }
}

/// One part of a row's footer other than the due day.
private struct FooterPart: View {
    let part: EntryRowModel.Part
    let compact: Bool
    let wraps: Bool

    var body: some View {
        switch part.role {
        case .trashCountdown:
            Text(part.text)
                .foregroundStyle(Color.brandDangerText)
        case .date:
            // On a row too narrow even for the compact footer (Today's timeline, with its time column) the date
            // gives way first, so the row is not wider than the list.
            Text(part.text)
                .keepsWidth(!wraps && !compact)
                .layoutPriority(compact ? -1 : 0)
        case .progress:
            if let progress = part.progress { TodoProgressLabel(progress: progress) }
        case .bowls:
            // Where a list mixes bowls the row names its own; on a narrow row the names give way first.
            Group {
                if part.symbol == nil || part.symbol?.hasPrefix("folder") == true {
                    // Direction 3: the bowl as a violet dot and its name.
                    BowlTag(name: part.text)
                } else {
                    Label(part.text, systemImage: part.symbol ?? "folder")
                        .labelStyle(.tight)
                        .foregroundStyle(Color(part.tone))
                }
            }
            .truncationMode(.tail)
            .layoutPriority(compact ? -1 : 0)
        case .duration:
            Text(part.text)
                .keepsWidth(!wraps)
        case .speakers:
            Label(part.text, systemImage: part.symbol ?? "person.2.fill")
                .labelStyle(.tight)
                .keepsWidth(!wraps)
        default:
            if let symbol = part.symbol {
                Label(part.text, systemImage: symbol)
                    .labelStyle(.tight)
            } else {
                Text(part.text)
            }
        }
    }

}

extension View {
    /// Keeps the ideal width (`fixedSize`) when `keep`, else only the height, so the text may wrap.
    @ViewBuilder
    func keepsWidth(_ keep: Bool) -> some View {
        if keep { fixedSize() } else { fixedSize(horizontal: false, vertical: true) }
    }
}

/// The small picture of an attachment at the end of a list row.
private struct RowThumbnail: View {
    let attachment: Attachment
    @State private var picture: CGImage?

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFill()
            } else {
                Color.primary.opacity(0.06)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
        .task(id: attachment.fileName) { picture = await AttachmentThumbnail.load(attachment, maxPixels: 160) }
    }
}
