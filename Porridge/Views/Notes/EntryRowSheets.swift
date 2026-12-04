import SwiftData
import SwiftUI

/// A sheet or alert an entry's row in a list asks for: the due day's picker, the reminder's time, the bowl list, the
/// appointment, and the swipe's quick due days. The page shows it (`entryRowSheets`), not the row: a row leaves its list or moves to
/// another section when its entry is filed or gets another day, and a sheet hosted by the row went with it.
enum EntryRowRequest {
    case pickDue(Note)
    case pickReminder(Note)
    case chooseBowl(Note)
    /// The appointment to link the entry to, or another one (`AppointmentPicker`, as Details' "+ Appointment").
    case chooseAppointment(Note)
    /// The quick due days (Today, Tomorrow, …), from the swipe's "Due" (when it was tapped: the day is set once the
    /// swipe has closed) or VoiceOver's "Move to Day" (`.distantPast`).
    case chooseDue(Note, swipedAt: Date)
    /// The appointments an Inbox entry's summary suggests (`SuggestedEventsSheet`), without opening the entry.
    case suggestedEvents(Note)
}

/// The sheets of `EntryRowRequest`, one at a time.
private enum EntryRowSheet: Identifiable {
    case pickDue(Note)
    case pickReminder(Note)
    case chooseBowl(Note)
    case chooseAppointment(Note)
    case suggestedEvents(Note)

    var id: String {
        switch self {
        case .pickDue(let note): "due-\(note.id)"
        case .pickReminder(let note): "reminder-\(note.id)"
        case .chooseBowl(let note): "bowl-\(note.id)"
        case .chooseAppointment(let note): "appointment-\(note.id)"
        case .suggestedEvents(let note): "events-\(note.id)"
        }
    }
}

extension EnvironmentValues {
    /// Asks the page for a row's sheet or alert; nil where no page hosts them (the row then hosts them itself).
    @Entry var requestEntryRowSheet: ((EntryRowRequest) -> Void)?
    /// The bowls for a row's Bowl menu, from the app's stock (`NoteStock`, sorted by name); nil where no page hands them.
    @Entry var entryRowBowls: [NoteFolder]?
}

extension View {
    /// Hosts the sheets and the due day's alert of the entries' rows below (`EntryRowRequest`) and hands them the
    /// bowls for their Bowl menu.
    func entryRowSheets(bowls: [NoteFolder]) -> some View {
        modifier(EntryRowSheets(bowls: bowls))
    }
}

private struct EntryRowSheets: ViewModifier {
    let bowls: [NoteFolder]

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: EntryRowSheet?
    @State private var choosingDue: (note: Note, swipedAt: Date)?

    func body(content: Content) -> some View {
        content
            .environment(\.requestEntryRowSheet, request)
            .environment(\.entryRowBowls, bowls)
            // A centered alert as every question of the app, not a dialog anchored to the swipe (owner, 2026-12-03:
            // "Ja, beide umstellen"; DESIGN.md › Controls).
            .alert(
                "Due Date",
                isPresented: Binding(get: { choosingDue != nil }, set: { if !$0 { choosingDue = nil } }),
                presenting: choosingDue
            ) { chosen in
                ForEach(Todos.DueChoice.allCases, id: \.self) { choice in
                    Button(choice.title) { setDueAfterSwipe(Todos.dueKey(for: choice), chosen.note, swipedAt: chosen.swipedAt) }
                }
                Button("Pick Date") { sheet = .pickDue(chosen.note) }
                if chosen.note.todoDue != nil {
                    Button("Clear Due Date", role: .destructive) { setDueAfterSwipe(nil, chosen.note, swipedAt: chosen.swipedAt) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { chosen in
                Text(chosen.note.displayTitle)
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .pickDue(let note): DueDatePickerSheet(note: note)
                case .pickReminder(let note): ReminderSheet(note: note)
                case .chooseBowl(let note): BowlPickerSheet(notes: [note])
                case .chooseAppointment(let note): AppointmentPicker(note: note)
                case .suggestedEvents(let note): SuggestedEventsSheet(note: note)
                }
            }
    }

    private func request(_ request: EntryRowRequest) {
        switch request {
        case .pickDue(let note): sheet = .pickDue(note)
        case .pickReminder(let note): sheet = .pickReminder(note)
        case .chooseBowl(let note): sheet = .chooseBowl(note)
        case .chooseAppointment(let note): sheet = .chooseAppointment(note)
        case .suggestedEvents(let note): sheet = .suggestedEvents(note)
        case .chooseDue(let note, let swipedAt): choosingDue = (note, swipedAt)
        }
    }

    /// A day from the swipe's "Due": set once the swipe has closed (at least `Todos.swipeCloseDelay` after its tap),
    /// since the row may move to another section (Today to Upcoming) and must not take the swipe's offset with it.
    private func setDueAfterSwipe(_ key: String?, _ note: Note, swipedAt swiped: Date) {
        let context = context
        let animation = Todos.tickAnimation(reduceMotion: reduceMotion)
        Task { @MainActor in
            let left = Double(Todos.swipeCloseDelay) / 1000 - Date().timeIntervalSince(swiped)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard note.modelContext != nil, !note.isDeleted else { return }
            withAnimation(animation) { Todos.setDue(key, note, in: context) }
        }
    }
}

/// A row not below a page that hosts the sheets hosts them itself, with the bowls of the app's stock (`NoteStock`).
struct EntryRowSheetsFallback: ViewModifier {
    @Environment(\.requestEntryRowSheet) private var host

    func body(content: Content) -> some View {
        if host == nil {
            content.modifier(QueryingHost())
        } else {
            content
        }
    }

    private struct QueryingHost: ViewModifier {
        func body(content: Content) -> some View {
            content.entryRowSheets(bowls: NoteStock.shared?.projects ?? [])
        }
    }
}
