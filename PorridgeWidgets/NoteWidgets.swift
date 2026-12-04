import AppIntents
import SwiftUI
import WidgetKit

// The widgets that show the notes: the to-dos due today, the inbox, and their counts on the Lock Screen. They read
// the copy the app keeps in the app group (`WidgetSnapshot`); a box ticked here is queued for the app
// (`CompleteTodoIntent`).

// MARK: - Timeline

struct NotesEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    /// Shared into the app or added by a shortcut, not yet taken in by the app.
    var waitingShares = 0
    /// No copy written yet: the app has not run since the widgets came.
    var isEmptyStore = false

    var inboxCount: Int { snapshot.inboxCount + waitingShares }
}

struct NotesProvider: TimelineProvider {
    func placeholder(in context: Context) -> NotesEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (NotesEntry) -> Void) {
        let entry = load(at: .now)
        completion(context.isPreview && entry.isEmptyStore ? .sample : entry)
    }

    /// One entry now, one at each midnight (what is due today and what is overdue moves on with the day), and one at
    /// each start and end of an appointment (Today shows what is on now and what is still to come).
    func getTimeline(in context: Context, completion: @escaping (Timeline<NotesEntry>) -> Void) {
        let now = Date.now
        let stored = WidgetStore.snapshot()
        let dates = (stored ?? WidgetSnapshot()).timelineDates(now: now)
        let waiting = ShareInbox.pending().count
        let pending = WidgetStore.pendingCompletions()
        completion(Timeline(entries: dates.map { load(at: $0, stored: stored, pending: pending, waiting: waiting) }, policy: .atEnd))
    }

    private func load(at date: Date) -> NotesEntry {
        load(at: date, stored: WidgetStore.snapshot(), pending: WidgetStore.pendingCompletions(), waiting: ShareInbox.pending().count)
    }

    private func load(at date: Date, stored: WidgetSnapshot?, pending: [WidgetStore.Completion], waiting: Int) -> NotesEntry {
        guard let stored else {
            return NotesEntry(date: date, snapshot: WidgetSnapshot(), waitingShares: waiting, isEmptyStore: true)
        }
        return NotesEntry(date: date, snapshot: stored.applying(pending), waitingShares: waiting)
    }
}

extension NotesEntry {
    /// For the widget gallery before the app has written anything.
    static var sample: NotesEntry {
        let today = WidgetSnapshot.dayKey(.now)
        let yesterday = WidgetSnapshot.dayKey(.now.addingTimeInterval(-86_400))
        return NotesEntry(date: .now, snapshot: WidgetSnapshot(
            inboxCount: 4,
            inbox: [
                .init(id: UUID().uuidString, title: String(localized: "Ideas for the offsite", comment: "Example in the widget gallery"), symbol: "text.alignleft"),
                .init(id: UUID().uuidString, title: String(localized: "Weekly sync", comment: "Example in the widget gallery"), symbol: "waveform"),
                .init(id: UUID().uuidString, title: "github.com", symbol: "link"),
                .init(id: UUID().uuidString, title: String(localized: "Receipt", comment: "Example in the widget gallery"), symbol: "doc.richtext"),
            ],
            openTodoCount: 5,
            todos: [
                .init(id: UUID().uuidString, title: String(localized: "Send the invoice", comment: "Example in the widget gallery"), due: yesterday),
                .init(id: UUID().uuidString, title: String(localized: "Call the plumber", comment: "Example in the widget gallery"), due: today),
                .init(id: UUID().uuidString, title: String(localized: "Water the plants", comment: "Example in the widget gallery"), due: today, isRepeating: true),
            ],
            appointments: [
                .init(id: "sample-1", title: String(localized: "Weekly sync", comment: "Example in the widget gallery"), start: .now.addingTimeInterval(-15 * 60), end: .now.addingTimeInterval(30 * 60)),
                .init(id: "sample-2", title: String(localized: "Lunch with Anna", comment: "Example in the widget gallery"), start: .now.addingTimeInterval(2 * 3600), end: .now.addingTimeInterval(3 * 3600)),
            ]
        ))
    }
}

// MARK: - Look

/// The app's colors (the same color sets, light, dark and high contrast).
private enum Palette {
    static let sky = Color("BrandSky")
    static let skyText = Color("BrandSkyText")
    static let task = Color("BrandTask")
    static let taskText = Color("BrandTaskText")
    static let danger = Color("BrandDangerText")
    static let onFill = Color("BrandOnFill")
    /// The priority's marks and the appointments' calendar square: the app's dark accent (not red, which is late).
    static let navy = Color("BrandNavy")
}

/// The rounded square of the app's list rows (`ThingsRowIcon`): a wash of the color, its border, the symbol.
private struct RowIcon: View {
    let systemImage: String
    let tint: Color
    let text: Color
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(text)
            .widgetAccentable()
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size / 4, style: .continuous).strokeBorder(tint.opacity(0.55), lineWidth: 1.2))
    }
}

/// The box of a to-do, as in the app (`TodoCheckbox`): a green square.
private struct TodoBox: View {
    var isReadOnly = false
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(Palette.task.opacity(isReadOnly ? 0.05 : 0.10))
            .overlay(
                RoundedRectangle(cornerRadius: size / 4, style: .continuous)
                    .strokeBorder(Palette.task.opacity(isReadOnly ? 0.35 : 0.75), lineWidth: 1.5)
            )
            .widgetAccentable()
            .frame(width: size, height: size)
    }
}

/// "New Note": a round button with a wash of sky, the plus in the readable sky.
private struct CaptureButton: View {
    var body: some View {
        Button(intent: NewNoteIntent()) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.skyText)
                .widgetAccentable()
                .frame(width: 30, height: 30)
                .background(Palette.sky.opacity(0.16), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Note")
    }
}

/// "Record Meeting" in the Today widget: opens Porridge and starts recording a meeting, as the Start Meeting control
/// and the Meeting & Note widget do (`StartMeetingIntent`, then the app's own path for `QuickAction.startMeeting`).
/// The app's record symbol on a wash of sky; the small widget shows the round button alone.
private struct RecordMeetingButton: View {
    let isCompact: Bool

    var body: some View {
        Button(intent: StartMeetingIntent()) {
            if isCompact {
                symbol
                    .frame(width: 30, height: 30)
                    .background(Palette.sky.opacity(0.16), in: Circle())
            } else {
                HStack(spacing: Space.xs) {
                    symbol
                    Text("Record Meeting")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(Palette.skyText)
                .padding(.horizontal, Space.m)
                .frame(height: 30)
                .background(Palette.sky.opacity(0.16), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record Meeting")
    }

    private var symbol: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Palette.skyText)
            .widgetAccentable()
    }
}

private struct WidgetHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    let text: Color
    let detail: Text?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.s) {
            RowIcon(systemImage: systemImage, tint: tint, text: text)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let detail {
                    detail
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: Space.xs)
            trailing
        }
    }
}

// MARK: - To-dos

struct TodosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.Kind.todos, provider: NotesProvider()) { entry in
            TodosWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("The date, today's appointments and your to-dos due today or overdue. Tick them off or record a meeting right here.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct TodosWidgetView: View {
    let entry: NotesEntry
    @Environment(\.widgetFamily) private var family

    /// Rows in all (appointments and to-dos).
    private var limit: Int {
        switch family {
        case .systemLarge: 9
        default: 3
        }
    }

    /// Appointments get at most this many rows while there are to-dos (more when the to-dos leave room).
    private var appointmentCap: Int {
        switch family {
        case .systemLarge: 4
        case .systemMedium: 2
        default: 1
        }
    }

    var body: some View {
        let todos = entry.snapshot.dueToday(now: entry.date)
        let overdue = entry.snapshot.overdueCount(now: entry.date)
        let appointments = entry.snapshot.appointmentsShown(now: entry.date)
        if appointments.isEmpty {
            todosOnly(todos: todos, overdue: overdue)
        } else {
            withAppointments(appointments, todos: todos, overdue: overdue)
        }
    }

    /// The day on top (owner, 2026-12-04: "heute soll datum anzeigen und button für record meeting haben"): the
    /// weekday in the readable sky with what is due beside it, day and month big under it; at the right Record Meeting.
    private func header(todos: [WidgetSnapshot.Todo], overdue: Int) -> some View {
        let isSmall = family == .systemSmall
        let headline = WidgetSnapshot.todayHeadline(entry.date, compact: isSmall)
        return HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 0) {
                firstLine(weekday: headline.weekday, todos: todos, overdue: overdue)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(headline.day)
                    .font((isSmall ? Font.headline : .title3).weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.xs)
            // The button keeps its name whole; the date's lines shrink first.
            RecordMeetingButton(isCompact: isSmall)
                .layoutPriority(1)
        }
    }

    /// "Friday · 3 to do · 1 overdue" (the small widget: "Friday · 3", red with something overdue). Only what the list
    /// shows is counted: with nothing due the weekday stands alone (until 2026-12-04 it said "3 open", every open to-do
    /// with a later day or none, above "Nothing due today.").
    private func firstLine(weekday: String, todos: [WidgetSnapshot.Todo], overdue: Int) -> Text {
        let day = Text(weekday).foregroundStyle(Palette.skyText)
        guard let count = entry.snapshot.todayHeadCount(now: entry.date) else { return day }
        if family == .systemSmall {
            let number = Text("\(count.due)").foregroundStyle(count.overdue > 0 ? Palette.danger : .secondary)
            return Text("\(day) · \(number)")
        }
        return Text("\(day) · \(detail(due: count.due, overdue: count.overdue).foregroundStyle(.secondary))")
    }

    /// Appointments on top (the one on now first, then those to come), the to-dos under them; what does not fit is
    /// counted. A tap on an appointment opens Today.
    private func withAppointments(_ appointments: [WidgetSnapshot.Appointment], todos: [WidgetSnapshot.Todo], overdue: Int) -> some View {
        // As many rows as the widget is high: on an iPhone SE the medium widget had no room for three rows, the head
        // and "N more" (both were cut), so one or two rows fewer are tried until it fits (`ViewThatFits`).
        // Two rows without the "N more" line come before a single row: the room is used (test run on afc0fe8).
        ViewThatFits(in: .vertical) {
            appointmentsContent(appointments, todos: todos, overdue: overdue, budget: limit)
            appointmentsContent(appointments, todos: todos, overdue: overdue, budget: limit - 1)
            appointmentsContent(appointments, todos: todos, overdue: overdue, budget: max(1, limit - 1), showsMore: false)
            appointmentsContent(appointments, todos: todos, overdue: overdue, budget: max(1, limit - 2))
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
        // The widget opens as a whole on Today, where the appointments and the to-dos due are (there is no page of every
        // to-do since 2026-12-02).
        .widgetURL(QuickAction.openToday.url)
    }

    private func appointmentsContent(_ appointments: [WidgetSnapshot.Appointment], todos: [WidgetSnapshot.Todo], overdue: Int, budget: Int,
                                     showsMore: Bool = true) -> some View {
        let rows = WidgetSnapshot.todayRows(appointments: appointments.count, todos: todos.count, budget: budget, appointmentCap: min(appointmentCap, budget))
        let hidden = appointments.count - rows.appointments + todos.count - rows.todos
        return VStack(alignment: .leading, spacing: Space.s) {
            header(todos: todos, overdue: overdue)
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(appointments.prefix(rows.appointments)) { appointment in
                    if family == .systemSmall {
                        AppointmentWidgetRow(appointment: appointment, now: entry.date, isCompact: true)
                    } else {
                        Link(destination: QuickAction.openToday.url) {
                            AppointmentWidgetRow(appointment: appointment, now: entry.date, isCompact: false)
                        }
                    }
                }
                ForEach(todos.prefix(rows.todos)) { todo in
                    TodoRow(todo: todo, now: entry.date, isCompact: family == .systemSmall)
                }
            }
            if hidden > 0, showsMore {
                Spacer(minLength: 0)
                Text("\(hidden) more")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if todos.isEmpty, family == .systemLarge {
                // In the middle of the room the appointments leave, as without appointments.
                emptyState
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func todosOnly(todos: [WidgetSnapshot.Todo], overdue: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            header(todos: todos, overdue: overdue)
            if todos.isEmpty {
                emptyState
            } else {
                // As many rows as fit (see `withAppointments`).
                ViewThatFits(in: .vertical) {
                    todoRows(todos, shown: limit)
                    todoRows(todos, shown: limit - 1)
                    todoRows(todos, shown: max(1, limit - 2))
                }
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
        // On Today, where the to-dos due are.
        .widgetURL(QuickAction.openToday.url)
    }

    /// Nothing due (owner, 2026-12-04: "Heute nichts fällig sollte anders platziert sein"; before, it stood at the top
    /// left under the head): quiet, the check over the text, in the middle of the room under the head, every size.
    private var emptyState: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: "checkmark.circle")
                .font(.title3)
                .widgetAccentable()
            Text(entry.isEmptyStore ? "Open Porridge once to see your to-dos." : "Nothing due today.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func todoRows(_ todos: [WidgetSnapshot.Todo], shown: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(todos.prefix(shown)) { todo in
                    TodoRow(todo: todo, now: entry.date, isCompact: family == .systemSmall)
                }
            }
            Spacer(minLength: 0)
            if todos.count > shown {
                Text("\(todos.count - shown) more")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func detail(due: Int, overdue: Int) -> Text {
        let today = Text("\(due) to do")
        guard overdue > 0 else { return today }
        return Text("\(today) · \(Text("\(overdue) overdue").foregroundStyle(Palette.danger).fontWeight(.semibold))")
    }
}

/// An appointment in the Today widget: the calendar square in navy as in the app, the title, and when: "Now · until
/// 15:30" while it is on, its start time while it is still to come, "All Day". Over ones are not listed.
private struct AppointmentWidgetRow: View {
    let appointment: WidgetSnapshot.Appointment
    let now: Date
    /// The small widget: smaller type, "Now" or the start time only.
    let isCompact: Bool

    var body: some View {
        let running = WidgetSnapshot.isRunning(appointment, now: now)
        HStack(spacing: Space.s) {
            // The square washed and edged in its calendar's color (the color of its bar in Today's timeline), the
            // symbol in navy so it reads on any color; navy all over when the color is unknown.
            RowIcon(systemImage: "calendar", tint: calendarTint, text: Palette.navy, size: 20)
            Text(appointment.title)
                .font((isCompact ? Font.footnote : .subheadline).weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: Space.xs)
            // On now: navy and bold, as the app marks the running appointment.
            Text(isCompact ? short(running: running) : when(running: running))
                .font(.caption.weight(running ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(running ? Palette.navy : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(appointment.title), \(when(running: running))")
    }

    private var calendarTint: Color {
        guard let hex = appointment.calendarColor, let rgb = CalendarColorHex.rgb(hex) else { return Palette.navy }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private func when(running: Bool) -> String {
        if appointment.isAllDay { return String(localized: "All Day") }
        if running { return AppointmentTime.runningUntil(appointment.end) }
        return AppointmentTime.time(appointment.start)
    }

    private func short(running: Bool) -> String {
        if appointment.isAllDay { return String(localized: "All Day") }
        if running { return String(localized: "Now") }
        return AppointmentTime.time(appointment.start)
    }
}

private struct TodoRow: View {
    let todo: WidgetSnapshot.Todo
    let now: Date
    /// The small widget: one line, the title red when overdue; it opens as a whole (no links in it).
    let isCompact: Bool

    var body: some View {
        let overdue = WidgetSnapshot.isOverdue(todo, now: now)
        HStack(spacing: Space.s) {
            if todo.isReadOnly {
                TodoBox(isReadOnly: true)
                    .accessibilityLabel("View only")
            } else {
                Button(intent: CompleteTodoIntent(todoID: todo.id, due: todo.due)) {
                    TodoBox()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark \(todo.title) as Done")
            }
            if isCompact {
                titleText
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(overdue ? Palette.danger : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            } else if let id = UUID(uuidString: todo.id) {
                Link(destination: QuickAction.openNote(id).url) { label(overdue: overdue) }
            } else {
                label(overdue: overdue)
            }
        }
    }

    /// The title, with "!!!", "!!" or "!" before it in navy when it has a priority; VoiceOver says the priority's
    /// name instead of the marks.
    private var titleText: Text {
        guard let marks = todo.priorityMarks else { return Text(todo.title) }
        let text = Text("\(Text(marks).foregroundStyle(Palette.navy).fontWeight(.bold)) \(todo.title)")
        guard let spoken = todo.priorityLabel else { return text }
        return text.accessibilityLabel(Text(verbatim: "\(spoken), \(todo.title)"))
    }

    private func label(overdue: Bool) -> some View {
        HStack(spacing: Space.s) {
            titleText
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: Space.xs)
            // A reminder today: its time with a small bell.
            if let time = todo.reminderTime(now: now) {
                HStack(spacing: Space.xxs) {
                    Image(systemName: "bell")
                    Text(time)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Reminder at \(time)")
            }
            if todo.isRepeating {
                Image(systemName: "repeat")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if overdue, let due = todo.due {
                Text(WidgetSnapshot.dueLabel(due, now: now))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.danger)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Inbox

struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.Kind.inbox, provider: NotesProvider()) { entry in
            InboxWidgetView(entry: entry)
        }
        .configurationDisplayName("Inbox")
        .description("What waits in your inbox, and a new note in one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct InboxWidgetView: View {
    let entry: NotesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemSmall {
                small
            } else {
                list
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
        .widgetURL(QuickAction.openInbox.url)
    }

    private var waitingText: Text {
        entry.inboxCount == 0 ? Text("Nothing waiting") : Text("\(entry.inboxCount) waiting")
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                RowIcon(systemImage: "tray.fill", tint: Palette.sky, text: Palette.skyText, size: 30)
                Spacer()
                CaptureButton()
            }
            Spacer(minLength: 0)
            Text("\(entry.inboxCount)")
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(entry.inboxCount == 0 ? "Nothing waiting" : "Inbox")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var list: some View {
        let shown = entry.snapshot.inbox.prefix(family == .systemLarge ? 8 : 3)
        return VStack(alignment: .leading, spacing: Space.s) {
            WidgetHeader(title: String(localized: "Inbox"), systemImage: "tray.fill", tint: Palette.sky, text: Palette.skyText, detail: waitingText) {
                CaptureButton()
            }
            if shown.isEmpty {
                Spacer(minLength: 0)
                Text(entry.isEmptyStore ? "Open Porridge once to see your inbox." : "All filed. New notes wait here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(shown) { item in
                        if let id = UUID(uuidString: item.id) {
                            Link(destination: QuickAction.openNote(id).url) { InboxRow(item: item) }
                        } else {
                            InboxRow(item: item)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct InboxRow: View {
    let item: WidgetSnapshot.Entry

    var body: some View {
        HStack(spacing: Space.s) {
            RowIcon(systemImage: item.symbol, tint: tint, text: text, size: 20)
            Text(item.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// To-dos green as in the app, everything else sky.
    private var tint: Color { item.symbol == "checklist" ? Palette.task : Palette.sky }
    private var text: Color { item.symbol == "checklist" ? Palette.taskText : Palette.skyText }
}

// MARK: - Lock Screen

struct InboxCountWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.Kind.inboxCount, provider: NotesProvider()) { entry in
            InboxCountView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(QuickAction.openInbox.url)
        }
        .configurationDisplayName("Inbox")
        .description("How much waits in your inbox.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct InboxCountView: View {
    let entry: NotesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("\(entry.inboxCount) in Inbox", systemImage: "tray.fill")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: Space.xxs) {
                Label("Inbox", systemImage: "tray.fill")
                    .font(.headline)
                    .widgetAccentable()
                Text(entry.inboxCount == 0 ? "Nothing waiting" : "\(entry.inboxCount) waiting")
                    .font(.subheadline)
                if let first = entry.snapshot.inbox.first {
                    Text(first.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            CircularCount(systemImage: "tray.fill", count: entry.inboxCount)
                .accessibilityLabel("Inbox, \(entry.inboxCount) waiting")
        }
    }
}

struct TodoCountWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.Kind.todoCount, provider: NotesProvider()) { entry in
            TodoCountView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                // On Today, where the open to-dos due are.
                .widgetURL(QuickAction.openToday.url)
        }
        .configurationDisplayName("Open To-dos")
        .description("How many to-dos are open, and how many overdue.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct TodoCountView: View {
    let entry: NotesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let open = entry.snapshot.openTodoCount
        let overdue = entry.snapshot.overdueCount(now: entry.date)
        switch family {
        case .accessoryInline:
            Label("\(open) open to-dos", systemImage: "checklist")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: Space.xxs) {
                Label("To-dos", systemImage: "checklist")
                    .font(.headline)
                    .widgetAccentable()
                (overdue > 0 ? Text("\(Text("\(open) open")) · \(Text("\(overdue) overdue"))") : open == 0 ? Text("Nothing open") : Text("\(open) open"))
                    .font(.subheadline)
                    .minimumScaleFactor(0.7)
                if let first = entry.snapshot.dueToday(now: entry.date).first {
                    Text(first.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            CircularCount(systemImage: "checklist", count: open)
                .accessibilityLabel("\(open) open to-dos")
        }
    }
}

struct NewNoteAccessoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.Kind.newNote, provider: QuickActionsProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "square.and.pencil")
                    .font(.title2.weight(.semibold))
                    .widgetAccentable()
            }
            .accessibilityLabel("New Note")
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(QuickAction.newNote.url)
        }
        .configurationDisplayName("New Note")
        .description("Opens Porridge with a new note.")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct CircularCount: View {
    let systemImage: String
    let count: Int

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .widgetAccentable()
                Text("\(count)")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .minimumScaleFactor(0.6)
            }
        }
    }
}
