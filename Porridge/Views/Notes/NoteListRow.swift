import SwiftData
import SwiftUI

/// A note, meeting or link in a list, with its swipes and long press: pin, projects, share, delete. Notes are never
/// archived, only bowls are. In the Inbox the swipes file: right "File" (into the suggested bowl, a full swipe files)
/// and "Bowl…", left "Delete"; each is also a VoiceOver action and in the long press.
struct NoteListRow: View {
    let note: Note
    /// The names of the note's bowls, shown in its row where a list mixes bowls (the to-dos folder).
    var buckets: [String] = []
    /// The row is in the Inbox's list: it says how long it has been waiting, and swipes to file.
    var inInbox = false
    /// The bowl suggested for an Inbox entry (`EntryMeta.suggestion`): "✦ Bowl" in the row, "File" in the swipe.
    var suggestion: NoteFolder?
    /// Moves the note to the trash, or deletes it when it already is there.
    var onRemove: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.ticksLeaveList) private var ticksLeaveList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ProcessingService.self) private var processing
    /// Choosing several: rows are not dragged then.
    @Environment(\.editMode) private var editMode
    @State private var pickingDue = false
    @State private var pickingReminder = false
    @State private var choosingBowl = false
    /// The swipe's "Due…": the quick due days in a dialog, and when the swipe was tapped.
    @State private var choosingDue = false
    @State private var dueSwipedAt = Date.distantPast

    var body: some View {
        // An entry deleted for good while this row was alive (Undo of "To-do made" with the To-dos page in another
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
        ListRowLink(value: note.id) {
            NoteRow(
                note: note, stage: processing.stages[note.id], buckets: buckets, showsInboxAge: inInbox,
                suggestion: files ? suggestion : nil, onFile: fileIntoSuggestion
            )
        }
        .swipeActions(edge: .leading) {
            if files {
                // Into the suggested bowl (a full swipe files), or the bowl list.
                if let suggestion {
                    Button(action: fileIntoSuggestion) { Label(suggestion.name, systemImage: "sparkles") }
                        .tint(.brandProject)
                        .accessibilityLabel("File into \(suggestion.name)")
                }
                Button { choosingBowl = true } label: { Label("Bowl…", systemImage: "folder") }
                    .tint(.brandNavy)
            } else if note.isDeleted {
                Button { NoteStore.restore(note, in: context) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }
                    .tint(.brandSky)
            } else {
                if note.isTodo, !readOnly {
                    // Ticked once the swipe has closed (`tickAfterSwipe`).
                    Button(action: tickAfterSwipe) {
                        Label(note.isDone ? "Mark as Not Done" : "Mark as Done", systemImage: note.isDone ? "square" : "checkmark.square")
                    }
                    .tint(.brandTask)
                    Button {
                        dueSwipedAt = Date()
                        choosingDue = true
                    } label: {
                        Label("Due…", systemImage: "calendar")
                    }
                    .tint(.brandSky)
                }
                Button { togglePin() } label: { Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") }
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
                    Button("File into \(suggestion.name)", action: fileIntoSuggestion)
                }
                Button("Bowl…") { choosingBowl = true }
                Button("Delete", action: onRemove)
            }
            // What dragging onto a day does (woday stage 5), without dragging: the due days.
            if movesToADay(readOnly: readOnly) {
                Button("Move to Day…") {
                    dueSwipedAt = .distantPast
                    choosingDue = true
                }
            }
        }
        .contextMenu {
            if note.isDeleted {
                Button { NoteStore.restore(note, in: context) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive, action: onRemove) { Label("Delete Now", systemImage: "trash") }
            } else if readOnly {
                Button { togglePin() } label: { Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") }
                ShareLink(item: note.exportText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                if note.isTodo {
                    doneButton
                    Menu {
                        DueDateMenuItems(note: note, pickDate: { pickingDue = true }, pickReminder: { pickingReminder = true })
                    } label: {
                        Label(note.todoDue.map { "Due \(TodoReminders.label(note) ?? Todos.dueLabel($0))" } ?? "Due Date", systemImage: "calendar")
                    }
                    PriorityMenu(note: note)
                }
                Button { togglePin() } label: { Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") }
                if files, let suggestion {
                    Button(action: fileIntoSuggestion) { Label("File into \(suggestion.name)", systemImage: "sparkles") }
                    Button { withAnimation(.snappy) { Inbox.dismissSuggestions(note, in: context) } } label: {
                        Label("Drop Suggestion", systemImage: "xmark")
                    }
                }
                ProjectMenu(assigned: note.projectIDs) { Undoable.toggle($0, on: note, in: context) }
                if note.canBeTodo {
                    Button { withAnimation(.snappy) { Todos.setTodo(!note.isTodo, note, in: context) } } label: {
                        Label(note.isTodo ? "Convert to Note" : "Convert to To-do", systemImage: note.isTodo ? "text.alignleft" : "checklist")
                    }
                }
                ShareLink(item: note.exportText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive, action: onRemove) { Label("Delete", systemImage: "trash") }
            }
        }
        // An open to-do drags onto a day (Today's strip, the agenda's blocks, the iPad sidebar's Today; woday stage
        // 5); a long press without moving still opens the menu above.
        .dayDragSource(note, enabled: movesToADay(readOnly: readOnly) && editMode?.wrappedValue.isEditing != true)
        .confirmationDialog("Due Date", isPresented: $choosingDue, titleVisibility: .visible) {
            ForEach(Todos.DueChoice.allCases, id: \.self) { choice in
                Button(choice.title) { setDueAfterSwipe(Todos.dueKey(for: choice)) }
            }
            Button("Pick Date…") { pickingDue = true }
            if note.todoDue != nil {
                Button("Clear Due Date", role: .destructive) { setDueAfterSwipe(nil) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(note.displayTitle)
        }
        .sheet(isPresented: $pickingDue) { DueDatePickerSheet(note: note) }
        .sheet(isPresented: $pickingReminder) { ReminderSheet(note: note) }
        .sheet(isPresented: $choosingBowl) { BowlPickerSheet(notes: [note]) }
    }

    /// "✦ Bowl", the swipe "File": into the suggested bowl, with the one undo toast.
    private func fileIntoSuggestion() {
        guard let suggestion else { return }
        withAnimation(.snappy) { Undoable.move([note], toBowl: Projects.key(suggestion), named: suggestion.name, in: context) }
    }

    /// An open to-do that may change: it can be dragged onto a day.
    private func movesToADay(readOnly: Bool) -> Bool {
        note.isTodo && !note.isDone && !note.isDeleted && !readOnly
    }

    /// Filing from the row is for entries of the Inbox that can be changed.
    private var canFile: Bool {
        note.isInInbox && !note.isDeleted && !BowlSharing.shared.isReadOnly(note)
    }

    private var doneButton: some View {
        Button {
            withAnimation(Todos.tickAnimation(reduceMotion: reduceMotion)) { Todos.tick(note, leavesList: ticksLeaveList, in: context) }
        } label: {
            Label(note.isDone ? "Mark as Not Done" : "Mark as Done", systemImage: note.isDone ? "square" : "checkmark.square")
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

    /// A day from the swipe's "Due…": set once the swipe has closed (at least `Todos.swipeCloseDelay` after its tap),
    /// since the row may move to another section (Today to Upcoming) and must not take the swipe's offset with it.
    private func setDueAfterSwipe(_ key: String?) {
        let (note, context, swiped) = (note, context, dueSwipedAt)
        let animation = Todos.tickAnimation(reduceMotion: reduceMotion)
        Task { @MainActor in
            let left = Double(Todos.swipeCloseDelay) / 1000 - Date().timeIntervalSince(swiped)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard note.modelContext != nil, !note.isDeleted else { return }
            withAnimation(animation) { Todos.setDue(key, note, in: context) }
        }
    }

    private func togglePin() {
        NoteStore.setPinned(!note.isPinned, [note], in: context)
    }
}
