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

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Environment(\.ticksLeaveList) private var ticksLeaveList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editMode) private var editMode
    /// A row of the To-dos agenda (woday stage 4): the day column takes the icon's place (E5), the footer says the due
    /// day only where the column does not.
    @Environment(\.agendaRow) private var agendaRow

    /// The list is choosing several entries (`List(selection:)` in edit mode).
    private var isChoosing: Bool { editMode?.wrappedValue.isEditing == true }

    var body: some View {
        // An entry deleted for good while this view was alive (`Note.isGoneForGood`): drawn once more before its list
        // lets go of it, it draws nothing instead of reading what it no longer has.
        if note.isGoneForGood {
            EmptyView()
        } else {
            row
        }
    }

    @ViewBuilder
    private var row: some View {
        // Plain notes are sky blue, recorded meetings navy, saved links orange, to-dos green.
        HStack(alignment: .top, spacing: 12) {
            if agendaRow == nil {
                ThingsRowIcon(systemImage: note.kindSymbol, tint: tint, isPinned: note.isPinned)
                    .accessibilityLabel(note.kindName)
                    .padding(.top, 1)
            }
            // Read once for the row, not in each footer `ViewThatFits` tries (code review, 2026-11-30).
            let model = EntryRowModel.current(note, bucketNames: buckets, showsInboxAge: showsInboxAge,
                                              agenda: agendaRow.map { .init(showsDueDay: $0.showsDueDay, namesInbox: $0.namesInbox) },
                                              stage: stage, style: .phone)
            // No picture with the largest text sizes: the text needs the width.
            let thumbnail = note.attachmentsData == nil || typeSize.isAccessibilitySize ? nil : note.attachments.first(where: { $0.kind != .file })
            VStack(alignment: .leading, spacing: 3) {
              VStack(alignment: .leading, spacing: 3) {
                titleText
                    .font(.body)
                    .foregroundStyle(note.isDone ? .secondary : .primary)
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
                        .font(.subheadline)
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
                        WrapLayout(spacing: 8, lineSpacing: 2) { footer(model, compact: false, wraps: true) }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { footer(model, compact: false) }
                            HStack(spacing: 8) { footer(model, compact: true) }
                        }
                        .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                // Under a picture the line runs on to its trailing edge (the picture, the gap before it and the
                // spacing around the spacer), so the status ends where it does in rows without one.
                .padding(.trailing, thumbnail == nil ? 0 : -76)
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
    /// wider than the row and there is no spacer.
    @ViewBuilder
    private func footer(_ model: EntryRowModel, compact: Bool, wraps: Bool = false) -> some View {
        let parts = model.parts.filter { !(compact && $0.givesWayWhenNarrow) }
        let dueParts = parts.filter(\.isDuePart)
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            // The due day, its repeat and its bell are one group, spoken as one; it stands where its first part is.
            if part.isDuePart {
                if part.role == dueParts.first?.role { DueGroup(parts: dueParts, label: EntryRowModel.dueAccessibility(note)) }
            } else {
                FooterPart(part: part, compact: compact, wraps: wraps)
            }
        }
        if !wraps { Spacer(minLength: 8) }
        // The state keeps its width; the domain gives way first.
        Group {
            if let badge = model.badge {
                StatusBadge(text: badge.text, color: badge.color, spinning: badge.isSpinning)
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
            Label(part.text, systemImage: part.symbol ?? "folder")
                .labelStyle(.tight)
                .foregroundStyle(Color(part.tone))
                .truncationMode(.tail)
                .layoutPriority(compact ? -1 : 0)
        case .inboxName, .duration:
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
