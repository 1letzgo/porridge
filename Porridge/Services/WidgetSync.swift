import Foundation
import SwiftData
#if os(iOS)
import WidgetKit
#endif

/// Keeps the widgets' copy of the notes (`WidgetSnapshot`) and takes in the to-dos ticked in a widget
/// (`WidgetStore.pendingCompletions`).
@MainActor
enum WidgetSync {
    /// What the widgets show, made from every note, and the appointments of today and tomorrow (`appointments`).
    static func snapshot(
        _ notes: [Note], appointments: [CalendarAppointment] = [], isReadOnly custom: ((Note) -> Bool)? = nil, now: Date = Date()
    ) -> WidgetSnapshot {
        let isReadOnly = custom ?? { BowlSharing.shared.isReadOnly($0) }
        let live = notes.filter { !$0.isDeleted }
        let waiting = Inbox.notes(live)
        let open = Todos.byDue(notes.filter { $0.isTodo && !$0.isDone && !$0.isDeleted })
        return WidgetSnapshot(
            generatedAt: now,
            inboxCount: waiting.count,
            inbox: waiting.prefix(WidgetSnapshot.inboxLimit).map(entry),
            openTodoCount: open.count,
            todos: open.prefix(WidgetSnapshot.todoLimit).map {
                WidgetSnapshot.Todo(
                    id: $0.id.uuidString, title: $0.displayTitle, due: $0.todoDue,
                    isRepeating: $0.todoRepeat != nil, isReadOnly: isReadOnly($0),
                    priority: $0.todoPriority?.rawValue, remind: $0.todoReminder?.raw
                )
            },
            appointments: widgetAppointments(appointments)
        )
    }

    /// The appointments as the widget keeps them: declined ones left out, each occurrence once (one running past
    /// midnight is read for both days), by start, capped.
    static func widgetAppointments(_ appointments: [CalendarAppointment]) -> [WidgetSnapshot.Appointment] {
        var seen = Set<String>()
        let unique = appointments.filter { !$0.isDeclined && seen.insert($0.key).inserted }
        return unique.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            .prefix(WidgetSnapshot.appointmentLimit)
            .map { WidgetSnapshot.Appointment(id: $0.key, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay,
                                              calendarColor: $0.calendarColor) }
    }

    /// Today's and tomorrow's appointments as the app knows them (`TodayCalendar`); none without calendar access.
    static func calendarAppointments() -> [CalendarAppointment] {
        let calendar = TodayCalendar.shared
        guard calendar.status == .granted else { return [] }
        let tomorrow = TodayDay.step(calendar.today, by: 1)
        return calendar.appointments + calendar.appointments(on: tomorrow)
    }

    private static func entry(_ note: Note) -> WidgetSnapshot.Entry {
        WidgetSnapshot.Entry(id: note.id.uuidString, title: note.displayTitle, symbol: note.kindSymbol)
    }

    /// Writes the snapshot and reloads the widgets when it changed.
    static func publish(_ notes: [Note]) {
        guard WidgetStore.write(snapshot(notes, appointments: calendarAppointments())) else { return }
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Applies one tick from a widget. Not applied: the entry is gone, no open to-do, in a bowl I may only view, or a
    /// repeating to-do that has moved on since the widget showed it (its due day differs).
    @discardableResult
    static func apply(
        _ completion: WidgetStore.Completion, in context: ModelContext,
        isReadOnly custom: ((Note) -> Bool)? = nil
    ) -> Bool {
        let isReadOnly = custom ?? { BowlSharing.shared.isReadOnly($0) }
        guard let id = UUID(uuidString: completion.id) else { return false }
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let note = try? context.fetch(descriptor).first,
              !note.isDeleted, note.isTodo, !note.isDone, !isReadOnly(note) else { return false }
        if note.todoRepeat != nil, note.todoDue != completion.due { return false }
        // Changed after the tick (reopened, edited on another device): the tick was for what it was before.
        if note.todoRepeat == nil, note.updatedAt > completion.date { return false }
        Todos.setDone(true, note, in: context)
        return note.isDone || note.todoRepeat != nil
    }

    /// Applies every queued tick and empties the queue (ticks that cannot be applied are dropped, not kept).
    /// Returns how many were applied.
    @discardableResult
    static func applyPending(
        in context: ModelContext, isReadOnly custom: ((Note) -> Bool)? = nil
    ) -> Int {
        let pending = WidgetStore.pendingCompletions()
        guard !pending.isEmpty else { return 0 }
        let applied = pending.filter { apply($0, in: context, isReadOnly: custom) }.count
        WidgetStore.removeCompletions(pending)
        #if os(iOS)
        // A tick that could not be applied comes back into the widget's list.
        if applied < pending.count { WidgetCenter.shared.reloadAllTimelines() }
        #endif
        return applied
    }

    /// Text spoken or typed into a shortcut: it waits in the share inbox like anything shared, and becomes a note
    /// of its own (not a "shared" one) in the inbox when the app takes it in (`ShareImport`).
    static func addToInbox(_ text: String) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var entry = ShareInbox.Entry(text: text)
        entry.source = ShareInbox.Entry.ownWords
        try ShareInbox.add(entry)
    }
}
