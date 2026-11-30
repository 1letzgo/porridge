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
            let suggestedTodos = note.summary == nil ? 0 : note.pendingTodoSuggestions(made: []).count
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
                        WrapLayout(spacing: 8, lineSpacing: 2) { footer(compact: false, wraps: true, suggestedTodos: suggestedTodos) }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { footer(compact: false, suggestedTodos: suggestedTodos) }
                            HStack(spacing: 8) { footer(compact: true, suggestedTodos: suggestedTodos) }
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
                if let activity = BowlSharing.shared.activityLine(for: note) {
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

    private var tint: Color {
        note.isTodo ? .brandTask : note.isLink ? .brandLink : (note.isRecording || note.isStored ? .brandNavy : .brandSky)
    }

    /// The parts of the footer. `wraps`: laid out by a `WrapLayout` (largest text sizes), so no part keeps a width
    /// wider than the row and there is no spacer.
    @ViewBuilder
    private func footer(compact: Bool, wraps: Bool = false, suggestedTodos: Int) -> some View {
        if let deletedAt = note.deletedAt {
            Text(daysLeft(deletedAt))
                .foregroundStyle(Color.brandDangerText)
        } else {
            // "30. Oct 10:52": day and time without the "at" in between, to fit a narrow sidebar. Where a to-do names
            // its bowls (the to-dos folder) its due day says more, and the date makes room for them.
            if (buckets.isEmpty || !note.isTodo) && agendaRow == nil {
                // On a row too narrow even for the compact footer (Today's timeline, with its time column) the date
                // gives way first, so the row is not wider than the list.
                Text(note.updatedAt.formatted(.dateTime.day().month(.abbreviated)) + " " + note.updatedAt.formatted(.dateTime.hour().minute()))
                    .keepsWidth(!wraps && !compact)
                    .layoutPriority(compact ? -1 : 0)
            }
            // In the Inbox, how long it has been waiting there.
            if showsInboxAge, !compact, note.isInInbox, let waiting = Inbox.waitingLabel(since: note.createdAt) {
                Label(waiting, systemImage: "hourglass")
                    .labelStyle(.tight)
            }
        }
        if note.isTodo {
            TodoDueLabel(note: note, showsDay: agendaRow?.showsDueDay ?? true)
            TodoProgressLabel(progress: note.todoProgress)
        }
        // The agenda with every bowl: a to-do in none says so, where others name their bowl.
        if let agendaRow, agendaRow.namesInbox, buckets.isEmpty, note.isTodo, note.deletedAt == nil {
            Text("Inbox")
                .keepsWidth(!wraps)
        }
        // Where a list mixes bowls the row names its own; on a narrow row the names give way first.
        if !buckets.isEmpty {
            Label(buckets.joined(separator: ", "), systemImage: "folder")
                .labelStyle(.tight)
                .foregroundStyle(Color.brandProject.readable)
                .truncationMode(.tail)
                .layoutPriority(compact ? -1 : 0)
        }
        if let domain = note.domain, !compact {
            Label(domain, systemImage: "link")
                .labelStyle(.tight)
        }
        if note.isRecording, note.duration > 0 {
            Text(note.duration.durationText)
                .keepsWidth(!wraps)
            if note.speakers.count > 1, !compact {
                Label("\(note.speakers.count)", systemImage: "person.2.fill")
                    .labelStyle(.tight)
                    .keepsWidth(!wraps)
            }
        }
        if !wraps { Spacer(minLength: 8) }
        // The state keeps its width; the domain gives way first.
        Group {
            if let stage {
                StatusBadge(text: stage, color: .accentColor, spinning: true)
            } else if note.status == .failed {
                StatusBadge(text: "Failed", color: .red)
            } else if [.recorded, .transcribing].contains(note.status) && note.isRecording {
                StatusBadge(text: AudioStore.isLocal(note.audioFileName) ? "Waiting for transcription" : "Processing on another device")
            } else if case let waiting = suggestedTodos, waiting > 0 {
                // A summary with to-dos waiting to be taken on says so instead of "Summarized".
                StatusBadge(text: waiting == 1 ? "1 suggested to-do" : "\(waiting) suggested to-dos", color: .brandTaskText)
            } else if note.summary != nil {
                StatusBadge(text: "Summarized", color: .accentColor)
            }
        }
        .keepsWidth(!wraps)
        // The suggested bowl as one violet word: a tap files the entry there (with Undo).
        if let suggestion {
            SuggestionWord(name: suggestion.name, onFile: onFile)
                .layoutPriority(1)
        }
    }

    private func daysLeft(_ deletedAt: Date) -> String {
        let passed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
        let left = max(0, NoteStore.trashDays - passed)
        return left <= 1 ? String(localized: "Deleted tomorrow") : String(localized: "\(left) days left")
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
