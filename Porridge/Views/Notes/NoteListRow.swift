import SwiftData
import SwiftUI

/// A note, meeting or link in a list, with its swipes and long press: pin, projects, share, delete. Notes are never
/// archived, only bowls are. In the Inbox the swipes file: right "File" (into the suggested bowl, a full swipe files)
/// and "Bowl", left "Delete"; each is also a VoiceOver action and in the long press.
struct NoteListRow: View {
    let note: Note
    var buckets: [String] = []
    var inInbox = false
    var suggestion: NoteFolder?
    /// One line under the appointment the entry is linked to (Today, a bowl), else the usual row.
    var form: NoteRow.Form = .standard
    var onRemove: () -> Void

    var body: some View {
        // The sheets and the due day's dialog are the page's (`entryRowSheets`); a row outside such a page hosts them.
        NoteListRowBody(note: note, buckets: buckets, inInbox: inInbox, suggestion: suggestion, form: form, onRemove: onRemove)
            .modifier(EntryRowSheetsFallback())
            // Also round the swipe and long press layers outside `ListRowLink`: with the keyboard's focus in Today's
            // card the system still drew its square focus ring round the open row's mark (iPad, 2026-12-02).
            .focusEffectDisabled()
    }
}

private struct NoteListRowBody: View {
    let note: Note
    /// The names of the note's bowls, shown in its row where a list mixes bowls (the to-dos folder).
    var buckets: [String] = []
    /// The row is in the Inbox's list: it says how long it has been waiting, and swipes to file.
    var inInbox = false
    /// The bowl suggested for an Inbox entry (`EntryMeta.suggestion`): "✦ Bowl" in the row, "File" in the swipe.
    var suggestion: NoteFolder?
    var form: NoteRow.Form = .standard
    /// Moves the note to the trash, or deletes it when it already is there.
    var onRemove: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.ticksLeaveList) private var ticksLeaveList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ProcessingService.self) private var processing
    /// Choosing several: rows are not dragged then.
    @Environment(\.editMode) private var editMode
    /// The page shows the row's sheets and dialog (`EntryRowSheets`), and hands the bowls for its Bowl menu.
    @Environment(\.requestEntryRowSheet) private var requestSheet
    @Environment(\.entryRowBowls) private var bowls

    var body: some View {
        // An entry deleted for good while this row was alive (Undo of "To-do made" with a list of it in another
        // tab): the list drops the row with its next update, but the row may be drawn once before, and reading its
        // bowls stopped the app (`Note.isGoneForGood`).
        if note.isGoneForGood {
            EmptyView()
        } else {
            row
        }
    }

    @ViewBuilder
    private var row: some View {
        // In a bowl shared with me to view only: the pin (my own) and sharing the text, nothing that changes it.
        let readOnly = !note.isDeleted && BowlSharing.shared.isReadOnly(note)
        let files = inInbox && canFile
        // The appointments its summary suggests, in the Inbox (not while choosing several): shown without opening it.
        let events = files && editMode?.wrappedValue.isEditing != true ? note.pendingEventSuggestions : []
        ListRowLink(value: note.id) {
            NoteRow(
                note: note, stage: processing.stages[note.id], buckets: buckets, showsInboxAge: inInbox,
                suggestion: files ? suggestion : nil, onFile: fileIntoSuggestion,
                events: events, onEvents: showEvents, form: form
            )
        }
        .swipeActions(edge: .leading) {
            if files {
                // Into the suggested bowl (a full swipe files), or the bowl list.
                if let suggestion {
                    let file = EntryAction.fileIntoSuggestion(bowl: suggestion.name)
                    Button(action: fileIntoSuggestion) { Label(suggestion.name, systemImage: file.symbol) }
                        .tint(.brandProject)
                        .accessibilityLabel(file.title())
                }
                Button { requestSheet?(.chooseBowl(note)) } label: { Label("Bowl", systemImage: "folder") }
                    .tint(.brandNavy)
            } else if note.isDeleted {
                Button { NoteStore.restore(note, in: context) } label: { Label(EntryAction.recover.title(), systemImage: EntryAction.recover.symbol) }
                    .tint(.brandSky)
            } else {
                if note.isTodo, !readOnly {
                    // Ticked once the swipe has closed (`tickAfterSwipe`).
                    Button(action: tickAfterSwipe) {
                        Label(EntryAction.markDone(isDone: note.isDone).title(), systemImage: EntryAction.markDone(isDone: note.isDone).symbol)
                    }
                    .tint(.brandTask)
                    Button {
                        requestSheet?(.chooseDue(note, swipedAt: Date()))
                    } label: {
                        Label("Due", systemImage: "calendar")
                    }
                    .tint(.brandSky)
                }
                Button { togglePin() } label: { pinLabel }
                    .tint(.brandNavy)
            }
        }
        .swipeActions(edge: .trailing) {
            if !readOnly {
                Button(role: .destructive, action: onRemove) {
                    Label(note.isDeleted ? "Delete Now" : "Delete", systemImage: "trash")
                }
            }
        }
        .accessibilityActions {
            if files {
                if let suggestion {
                    Button(EntryAction.fileIntoSuggestion(bowl: suggestion.name).title(), action: fileIntoSuggestion)
                }
                Button("Bowl") { requestSheet?(.chooseBowl(note)) }
                if !events.isEmpty {
                    Button("Suggested Appointments", action: showEvents)
                }
                Button(EntryAction.delete.title(), action: onRemove)
            }
            // What dragging onto a day does (woday stage 5), without dragging: the due days.
            if movesToADay(readOnly: readOnly) {
                Button("Move to Day") { requestSheet?(.chooseDue(note, swipedAt: .distantPast)) }
            }
        }
        .contextMenu {
            if note.isDeleted {
                Button { NoteStore.restore(note, in: context) } label: { Label(EntryAction.recover.title(), systemImage: EntryAction.recover.symbol) }
                Button(role: .destructive, action: onRemove) { Label("Delete Now", systemImage: "trash") }
            } else if readOnly {
                Button { togglePin() } label: { pinLabel }
                ShareLink(item: note.exportText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                if note.isTodo {
                    doneButton
                    Menu {
                        DueDateMenuItems(note: note, pickDate: { requestSheet?(.pickDue(note)) }, pickReminder: { requestSheet?(.pickReminder(note)) })
                    } label: {
                        Label(note.todoDue.map { "Due \(TodoReminders.label(note) ?? Todos.dueLabel($0))" } ?? "Due Date", systemImage: "calendar")
                    }
                    PriorityMenu(note: note)
                }
                Button { togglePin() } label: { pinLabel }
                if files, let suggestion {
                    let file = EntryAction.fileIntoSuggestion(bowl: suggestion.name)
                    Button(action: fileIntoSuggestion) { Label(file.title(), systemImage: file.symbol) }
                    Button { withAnimation(.snappy) { EntryAction.dropSuggestion(note, in: context) } } label: {
                        Label(EntryAction.dropSuggestion.title(), systemImage: EntryAction.dropSuggestion.symbol)
                    }
                }
                if !events.isEmpty {
                    Button(action: showEvents) {
                        Label(events.count == 1 ? "Suggested Appointment" : "Suggested Appointments", systemImage: "calendar.badge.plus")
                    }
                }
                ProjectMenu(assigned: note.projectIDs, projects: bowls ?? []) { Undoable.toggle($0, on: note, in: context) }
                // Its appointment, as Details' row: link one (or another), or remove it; for every kind.
                if AppointmentEntryChoice.canChangeAppointment(of: note, isReadOnly: readOnly) {
                    let linked = AppointmentLinks.shared.appointment(for: note.id) != nil
                    Button { requestSheet?(.chooseAppointment(note)) } label: {
                        Label(AppointmentEntryChoice.chooseTitle(isLinked: linked), systemImage: "calendar")
                    }
                    if linked {
                        Button(role: .destructive) {
                            withAnimation(.snappy) { AppointmentLinks.shared.link(note, to: nil, in: context) }
                        } label: {
                            Label("Remove Appointment", systemImage: "calendar.badge.minus")
                        }
                    }
                }
                if EntryAction.canConvert(note) {
                    let convert = EntryAction.convert(isTodo: note.isTodo)
                    Button { withAnimation(.snappy) { EntryAction.convert(note, in: context) } } label: {
                        Label(convert.title(), systemImage: convert.symbol)
                    }
                }
                ShareLink(item: note.exportText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive, action: onRemove) { Label(EntryAction.delete.title(), systemImage: EntryAction.delete.symbol) }
            }
        }
        // An open to-do drags onto a day (Today's strip, the agenda's blocks, the iPad sidebar's Today; woday stage
        // 5); a long press without moving still opens the menu above.
        .dayDragSource(note, enabled: movesToADay(readOnly: readOnly) && editMode?.wrappedValue.isEditing != true)
    }

    /// "✦ Bowl", the swipe "File": into the suggested bowl, with the one undo toast.
    private func fileIntoSuggestion() {
        guard let suggestion else { return }
        withAnimation(.snappy) { EntryAction.file([note], into: suggestion, in: context) }
    }

    /// The appointments its summary suggests, in a sheet over the Inbox (`SuggestedEventsSheet`).
    private func showEvents() {
        requestSheet?(.suggestedEvents(note))
    }

    /// An open to-do that may change: it can be dragged onto a day.
    private func movesToADay(readOnly: Bool) -> Bool {
        EntryAction.movesToADay(note, readOnly: readOnly)
    }

    /// Filing from the row is for entries of the Inbox that can be changed.
    private var canFile: Bool { EntryAction.canFile(note) }

    private var pinLabel: some View {
        let pin = EntryAction.pin(isPinned: note.isPinned)
        return Label(pin.title(), systemImage: pin.symbol)
    }

    private var doneButton: some View {
        Button {
            withAnimation(Todos.tickAnimation(reduceMotion: reduceMotion)) { Todos.tick(note, leavesList: ticksLeaveList, in: context) }
        } label: {
            Label(EntryAction.markDone(isDone: note.isDone).title(), systemImage: EntryAction.markDone(isDone: note.isDone).symbol)
        }
    }

    /// The swipe's "Mark as Done": the to-do is ticked only once the swipe has closed. Ticked at once, the row left its
    /// place (out of To-dos and Today, further down a bowl) while the list was still closing the swipe, and it
    /// kept the swipe's offset: it lay half over its new neighbour, its box out at the edge, with gaps under it.
    private func tickAfterSwipe() {
        let (note, context, leaves, animation) = (note, context, ticksLeaveList, Todos.tickAnimation(reduceMotion: reduceMotion))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Todos.swipeCloseDelay))
            guard note.modelContext != nil, !note.isDeleted else { return }
            withAnimation(animation) { Todos.tick(note, leavesList: leaves, in: context) }
        }
    }

    private func togglePin() {
        EntryAction.setPinned(!note.isPinned, [note], in: context)
    }
}
