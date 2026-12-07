import SwiftData
import SwiftUI

/// The box of a to-do: in a list row it takes the place of the kind's icon (as high as the row's two lines), in
/// its page it stands before the title. Green squares are tasks (`DESIGN.md`); circles are the subtasks in the text.
struct TodoCheckbox: View {
    let isDone: Bool
    /// The row's icon size; the page uses a smaller one.
    var size: CGFloat = 44
    var isPinned = false
    /// The subtasks of the to-do: while it is open and has some, a thin ring around the box shows the share ticked
    /// (`Todos.Progress.fraction`), and VoiceOver says "2 of 5 subtasks done".
    var progress: Todos.Progress?
    let toggle: () -> Void

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    /// The progress the ring shows: only an open to-do with subtasks.
    private var ring: Todos.Progress? {
        guard !isDone, let progress, progress.total > 0 else { return nil }
        return progress
    }

    var body: some View {
        let side = min(size * scale, size * 1.27)
        Button(action: toggle) {
            ZStack {
                RoundedRectangle(cornerRadius: side / 4, style: .continuous)
                    .fill(isDone ? Color.brandTask : Color.brandTask.opacity(0.10))
                RoundedRectangle(cornerRadius: side / 4, style: .continuous)
                    .strokeBorder(Color.brandTask.opacity(isDone ? 1 : 0.75), lineWidth: 1.5)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: side * 0.42, weight: .bold))
                        // Symbols on a full fill of green are navy.
                        .foregroundStyle(Color.brandOnFill)
                }
            }
            .frame(width: side, height: side)
            // The share of the subtasks ticked: a thin ring a little outside the box, from the top clockwise, in the
            // to-do's green over a faint track of it. Calm: no color of its own, no animation but the box's.
            .overlay {
                if let ring {
                    let gap = max(2.5, side * 0.12)
                    let shape = TodoRingShape(cornerRadius: side / 4 + gap)
                    ZStack {
                        shape.stroke(Color.brandTask.opacity(0.22), lineWidth: 1.5)
                        shape.trim(from: 0, to: ring.fraction)
                            .stroke(Color.brandTask, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                    .padding(-gap)
                    .accessibilityHidden(true)
                }
            }
            // 44 pt to tap, however small the box is drawn.
            .contentShape(Rectangle().inset(by: -max(0, Space.minTarget - side) / 2))
            .overlay(alignment: .topTrailing) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.brandOnNavy)
                        .frame(width: 18, height: 18)
                        .background(Color.brandNavy, in: Circle())
                        .overlay(Circle().strokeBorder(Color.appBackground, lineWidth: 1.5))
                        .offset(x: 6, y: -6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("To-do")
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isToggle)
        .sensoryFeedback(.success, trigger: isDone) { _, done in done }
    }

    /// "Not Done, 2 of 5 subtasks done" while the ring shows; "Done" / "Not Done" otherwise.
    private var accessibilityValue: String {
        let state = isDone ? String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet") : String(localized: "Not Done")
        guard let ring else { return state }
        return state + ", " + String(localized: "\(ring.done) of \(ring.total) subtasks done")
    }
}

/// The outline of the box's ring: a rounded square that starts at the middle of its top edge and runs clockwise, so
/// that a trimmed stroke fills from twelve o'clock as a progress ring does.
struct TodoRingShape: Shape {
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: r)
        path.closeSubpath()
        return path
    }
}

/// "2/5" with a checklist symbol: how many subtasks of a to-do are ticked.
struct TodoProgressLabel: View {
    let progress: Todos.Progress

    var body: some View {
        if progress.total > 0 {
            HStack(spacing: Space.xs) {
                // Circles, like the subtasks in the text; `checklist` is the symbol of the kind.
                Image(systemName: "checkmark.circle")
                Text(progress.label).monospacedDigit()
            }
                .foregroundStyle(progress.isComplete ? Color.brandTaskText : .secondary)
                .fixedSize()
                .accessibilityLabel("\(progress.done) of \(progress.total) subtasks done")
        }
    }
}

/// The way from a to-do back to the note whose summary it was taken from.
struct TodoSourcePill: View {
    let source: Note

    @Environment(\.openNote) private var openNote

    var body: some View {
        Button { openNote(source.id) } label: {
            HStack(spacing: Space.s) {
                Image(systemName: source.kindSymbol)
                Text(source.displayTitle).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xs)
            .background(Color.brandNavy.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("From \(source.displayTitle)")
    }
}

// MARK: - Due day

/// The due day in a list row: a calendar symbol and "Today", "Fri", "12 Dec" (`EntryRowModel.dueParts`).
struct TodoDueLabel: View {
    let note: Note
    /// The calendar symbol and the day; off in the agenda's blocks of a day, whose column says it (repeat and bell
    /// stay; VoiceOver hears the day from the block's head).
    var showsDay = true

    var body: some View {
        // Not for an entry deleted for good (`Note.isGoneForGood`), drawn once more before its row goes.
        if !note.isGoneForGood {
            DueGroup(parts: EntryRowModel.dueParts(note, showsDay: showsDay, style: .phone), label: EntryRowModel.dueAccessibility(note))
        }
    }
}

/// The parts of a due day (`EntryRowModel.dueParts`) as one group: the day with a calendar symbol, a small repeat
/// symbol, a small bell with the reminder's time; spoken as one (`label`). Nothing without parts.
struct DueGroup: View {
    let parts: [EntryRowModel.Part]
    let label: String

    var body: some View {
        if let first = parts.first {
            HStack(spacing: Space.xs) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    switch part.role {
                    case .dueDay:
                        Image(systemName: part.symbol ?? "calendar")
                        Text(part.text)
                    case .repeats:
                        Image(systemName: part.symbol ?? "repeat").imageScale(.small)
                    default:
                        // A reminder: a small bell, with its time while it is due today.
                        Image(systemName: part.symbol ?? "bell").imageScale(.small)
                        if !part.text.isEmpty { Text(part.text) }
                    }
                }
            }
            .foregroundStyle(Color(first.tone))
            .fontWeight(first.isBold ? .semibold : nil)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
        }
    }
}

/// The choices for a due day, as buttons of a menu: Today, Tomorrow, This Weekend, Next Week, Pick Date, Remind Me,
/// Repeat, and Clear.
struct DueDateMenuItems: View {
    let note: Note
    /// Opens the date picker.
    let pickDate: () -> Void
    /// Opens the reminder's time picker; without it there is no Remind Me.
    var pickReminder: (() -> Void)? = nil

    @Environment(\.modelContext) private var context

    var body: some View {
        ForEach(Todos.DueChoice.allCases, id: \.self) { choice in
            Button {
                withAnimation(.snappy) { Todos.setDue(Todos.dueKey(for: choice), note, in: context) }
            } label: {
                Label(choice.title, systemImage: choice.systemImage)
            }
        }
        Button(action: pickDate) { Label("Pick Date", systemImage: "calendar") }
        if let pickReminder { ReminderMenu(note: note, custom: pickReminder) }
        RepeatMenu(note: note, custom: pickDate)
        if note.todoDue != nil {
            Divider()
            Button(role: .destructive) {
                withAnimation(.snappy) { Todos.setDue(nil, note, in: context) }
            } label: {
                Label("Clear Due Date", systemImage: "calendar.badge.minus")
            }
        }
    }
}

/// "Remind Me" ▸ the usual times still ahead on the reminder's day (9:00 AM, 12:00 PM, 3:00 PM, 6:00 PM, 8:00 PM), Custom
/// Time…, and No Reminder. The reminder is on the due day (today when there is none or it is past) and rings as a
/// notification (`TodoReminderScheduler`).
struct ReminderMenu: View {
    let note: Note
    /// Opens the time picker (`ReminderSheet`).
    let custom: () -> Void

    var body: some View {
        Menu {
            ReminderMenuItems(note: note, custom: custom)
        } label: {
            Label(TodoReminders.label(note).map { String(localized: "Remind Me: \($0)") } ?? String(localized: "Remind Me"), systemImage: "bell")
        }
        .accessibilityIdentifier("RemindMe")
    }
}

/// The choices of `ReminderMenu` as buttons (also the Reminder row of Details).
struct ReminderMenuItems: View {
    let note: Note
    let custom: () -> Void

    @Environment(\.modelContext) private var context

    var body: some View {
        let current = note.todoReminder
        ForEach(TodoReminders.presets(for: note), id: \.self) { reminder in
            Button {
                withAnimation(.snappy) { Todos.setReminder(reminder, note, in: context) }
            } label: {
                if reminder == current { Label(reminder.timeText(), systemImage: "checkmark") } else { Text(reminder.timeText()) }
            }
        }
        Divider()
        Button(action: custom) { Label("Custom Time", systemImage: "clock") }
        if current != nil {
            Button(role: .destructive) {
                withAnimation(.snappy) { Todos.setReminder(nil, note, in: context) }
            } label: {
                Label("No Reminder", systemImage: "bell.slash")
            }
        }
    }
}

/// The reminder's day and time, in a sheet: the system's picker, No Reminder, and a quiet line when notifications are
/// off with the way to turn them on.
struct ReminderSheet: View {
    let note: Note

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.l) {
                DatePicker("Remind Me", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .tint(.brandTask)
                    .accessibilityIdentifier("ReminderDate")
                Text("The to-do becomes due on this day.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                NotificationsOffNote()
                if note.todoReminder != nil {
                    Button(role: .destructive) {
                        withAnimation(.snappy) { Todos.setReminder(nil, note, in: context) }
                        dismiss()
                    } label: {
                        Label("No Reminder", systemImage: "bell.slash")
                    }
                }
            }
            .padding(Space.pageMargin)
            .frame(maxHeight: .infinity, alignment: .top)
            .sheetTitle(Text("Remind Me"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        withAnimation(.snappy) { Todos.setReminder(TodoReminder(date: date), note, in: context) }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { date = TodoReminders.suggestedDate(for: note) }
    }
}

/// "Notifications are off" while Porridge may not notify (or To-do Reminders is off in Settings), with the way there.
/// Nothing while they are allowed or were never asked for.
struct NotificationsOffNote: View {
    @AppStorage(TodoReminders.enabledKey) private var enabled = true
    private let scheduler = TodoReminderScheduler.shared

    var body: some View {
        if scheduler.permission == .denied {
            HStack(spacing: Space.s) {
                Label("Notifications are off", systemImage: "bell.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: Space.xs)
                Button("Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.footnote.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        } else if !enabled {
            Label("To-do Reminders are off in Settings", systemImage: "bell.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// How the to-do repeats: Never, Daily, Weekly, Monthly, Yearly, or every so many days (in the date sheet).
/// A repeating to-do moves to its next due day when it is done, its reminder with it.
struct RepeatMenu: View {
    let note: Note
    /// Opens the date sheet, which also sets "Every N Days".
    let custom: () -> Void

    var body: some View {
        Menu {
            RepeatMenuItems(note: note, custom: custom)
        } label: {
            Label(note.todoRepeat.map { String(localized: "Repeat: \($0.title)") } ?? String(localized: "Repeat"), systemImage: "repeat")
        }
    }
}

/// The choices of `RepeatMenu` as buttons, for a menu of one's own (the Repeat row in Details).
struct RepeatMenuItems: View {
    let note: Note
    let custom: () -> Void

    @Environment(\.modelContext) private var context

    var body: some View {
        let current = note.todoRepeat
        Group {
            Button {
                withAnimation(.snappy) { Todos.setRepeat(nil, note, in: context) }
            } label: {
                if current == nil { Label("Never", systemImage: "checkmark") } else { Text("Never") }
            }
            ForEach(TodoRepeat.presets, id: \.self) { rule in
                Button {
                    withAnimation(.snappy) { Todos.setRepeat(rule, note, in: context) }
                } label: {
                    if rule.sameRule(as: current) { Label(rule.title, systemImage: "checkmark") } else { Text(rule.title) }
                }
            }
            Divider()
            Button(action: custom) {
                if let current, !TodoRepeat.presets.contains(where: { $0.sameRule(as: current) }) {
                    Label(current.title, systemImage: "checkmark")
                } else {
                    Text("Every N Days")
                }
            }
        }
    }
}

/// The system's calendar to pick a due day, in a sheet: for one to-do with its repeat rule, for several chosen ones
/// (the selection bar) only the day, with the undo toast (`Undoable.due`); with `onDay` (Today's cards) only the day,
/// handed to it.
struct DueDatePickerSheet: View {
    let notes: [Note]
    /// Takes the day picked instead of setting it here.
    var onDay: ((String) -> Void)?

    init(note: Note) { notes = [note] }
    init(notes: [Note]) { self.notes = notes }
    init(notes: [Note], onDay: @escaping (String) -> Void) {
        self.notes = notes
        self.onDay = onDay
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    /// "never", "day", "week", "month", "year" or "days" (every N days).
    @State private var repeatChoice = "never"
    @State private var everyDays = 2
    /// Remind Me at `time` on the chosen day (one to-do only).
    @State private var reminds = false
    @State private var time = Date()

    /// The one to-do whose repeat rule the sheet also sets.
    private var single: Note? { notes.count == 1 && onDay == nil ? notes.first : nil }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.m) {
                DatePicker("Due Date", selection: $day, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(.brandTask)
                if single != nil {
                    HStack {
                        Label("Repeat", systemImage: "repeat")
                        Spacer()
                        Picker("Repeat", selection: $repeatChoice) {
                            Text("Never").tag("never")
                            ForEach(TodoRepeat.presets, id: \.self) { Text($0.title).tag($0.unit.rawValue) }
                            Text("Every N Days").tag("days")
                        }
                        .labelsHidden()
                    }
                    if repeatChoice == "days" {
                        Stepper("Every \(everyDays) days", value: $everyDays, in: 2...365)
                    }
                    Toggle(isOn: $reminds) { Label("Remind Me", systemImage: "bell") }
                        .tint(.brandTask)
                        .accessibilityIdentifier("DueSheetRemind")
                    if reminds {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                        NotificationsOffNote()
                    }
                }
            }
            .padding(Space.pageMargin)
            .frame(maxHeight: .infinity, alignment: .top)
            .sheetTitle(Text("Due Date"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let onDay {
                            onDay(Todos.dueKey(day))
                        } else if let note = single {
                            let key = Todos.dueKey(day)
                            Todos.setDue(key, note, in: context)
                            Todos.setRepeat(chosenRule, note, in: context)
                            if reminds {
                                let at = Calendar.current.dateComponents([.hour, .minute], from: time)
                                Todos.setReminder(TodoReminder(day: note.todoDue ?? key, hour: at.hour ?? 9, minute: at.minute ?? 0), note, in: context)
                            } else if note.todoReminder != nil {
                                Todos.setReminder(nil, note, in: context)
                            }
                        } else {
                            withAnimation(.snappy) { Undoable.due(Todos.dueKey(day), notes, in: context) }
                        }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            day = notes.first?.todoDue.flatMap { Todos.dueDate($0) } ?? Date()
            if let note = single {
                reminds = note.todoReminder != nil
                time = TodoReminders.suggestedDate(for: note)
            }
            if let rule = single?.todoRepeat {
                if rule.unit == .day, rule.interval > 1 {
                    repeatChoice = "days"
                    everyDays = rule.interval
                } else if rule.interval == 1 {
                    repeatChoice = rule.unit.rawValue
                } else {
                    // Every 2 weeks and the like (set elsewhere) are shown as days.
                    repeatChoice = "days"
                    everyDays = rule.interval * (rule.unit == .week ? 7 : 1)
                }
            }
        }
    }

    private var chosenRule: TodoRepeat? {
        switch repeatChoice {
        case "days": .everyDays(everyDays)
        case "never": nil
        default:
            // An unchanged rule keeps its interval (every 2 months stays every 2 months).
            if let current = single?.todoRepeat, current.unit.rawValue == repeatChoice { current } else { TodoRepeat.Unit(rawValue: repeatChoice).map { TodoRepeat(unit: $0) } }
        }
    }
}

/// The quick due days for several to-dos at once (the selection bar's "Due"): Today, Tomorrow, This Weekend, Next
/// Week, Pick Date, Clear Due Date, with the undo toast.
struct BulkDueMenuItems: View {
    let notes: [Note]
    /// Opens the date picker for them.
    let pickDate: () -> Void

    @Environment(\.modelContext) private var context

    var body: some View {
        ForEach(Todos.DueChoice.allCases, id: \.self) { choice in
            Button {
                withAnimation(.snappy) { Undoable.due(Todos.dueKey(for: choice), notes, in: context) }
            } label: {
                Label(choice.title, systemImage: choice.systemImage)
            }
        }
        Button(action: pickDate) { Label("Pick Date", systemImage: "calendar") }
        Divider()
        Button(role: .destructive) {
            withAnimation(.snappy) { Undoable.due(nil, notes, in: context) }
        } label: {
            Label("Clear Due Date", systemImage: "calendar.badge.minus")
        }
        .disabled(!notes.contains { $0.todoDue != nil })
    }
}

// MARK: - Priority

/// "Priority" ▸ High, Medium, Low (the current one ticked) and None: the long press of a row, Details.
struct PriorityMenu: View {
    let note: Note

    var body: some View {
        Menu {
            PriorityMenuItems(notes: [note])
        } label: {
            Label(note.todoPriority.map { String(localized: "Priority: \($0.title)") } ?? String(localized: "Priority"), systemImage: "exclamationmark")
        }
        .accessibilityIdentifier("PriorityMenu")
    }
}

/// The choices of a priority as buttons: for one to-do (its current one ticked) or for several chosen ones with one
/// undo toast (`Undoable.priority`).
struct PriorityMenuItems: View {
    let notes: [Note]

    @Environment(\.modelContext) private var context

    var body: some View {
        let current = Set(notes.map(\.todoPriority))
        let only = current.count == 1 ? current.first : nil
        ForEach(TodoPriority.ordered, id: \.self) { priority in
            Button {
                withAnimation(.snappy) { Undoable.priority(priority, notes, in: context) }
            } label: {
                if only == priority { Label(priority.title, systemImage: "checkmark") } else { Label(priority.title, systemImage: priority.systemImage) }
            }
            .accessibilityIdentifier("Priority" + priority.rawValue.capitalized)
        }
        Divider()
        Button {
            withAnimation(.snappy) { Undoable.priority(nil, notes, in: context) }
        } label: {
            if only == .some(nil) { Label(EntryDetails.noneFeminine, systemImage: "checkmark") } else { Text(EntryDetails.noneFeminine) }
        }
        .disabled(!notes.contains { $0.todoPriority != nil })
        .accessibilityIdentifier("PriorityNone")
    }
}

/// "!!!", "!!" or "!" in navy, as a row shows it before the title (Details' Priority row).
struct PriorityMarks: View {
    let priority: TodoPriority

    var body: some View {
        Text(priority.marks)
            .fontWeight(.bold)
            .foregroundStyle(Color.brandNavy)
            .accessibilityLabel(priority.accessibilityLabel)
    }
}

// MARK: - Suggested to-dos

/// The tasks of a summary offered as to-dos, on the page of the meeting (or note): each can be picked and its
/// title changed; one button takes the picked ones on, Dismiss lets them all go. Nothing is made without a tap.
struct SuggestedTodosCard: View {
    let note: Note
    let suggestions: [TaskSuggestion]

    @Environment(\.modelContext) private var context
    @State private var picked: Set<String> = []
    @State private var titles: [String: String] = [:]
    /// The suggestions the picks were made for: new ones (a new summary) get their own preselection.
    @State private var known: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "checklist")
                Text("Suggested To-dos")
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.brandTaskText)

            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(suggestions) { s in row(s) }
            }

            // Direction 3: two buttons of the card side by side, the green one takes the picked, the navy one lets
            // them all go.
            HStack(spacing: Space.s) {
                Menu {
                    Button { take(asOne: true) } label: {
                        Label("Add as One To-do with Subtasks", systemImage: "checklist")
                    }
                } label: {
                    Text("Add \(picked.count) To-dos")
                } primaryAction: {
                    take(asOne: false)
                }
                .menuStyle(.button)
                .buttonStyle(CardTintButtonStyle(tint: .brandTask))
                .disabled(picked.isEmpty)
                .accessibilityIdentifier("AddSuggestedTodos")

                Button("Dismiss") {
                    withAnimation(.snappy) { TodoSuggestions.dismiss(suggestions, from: note, in: context) }
                }
                .buttonStyle(CardTintButtonStyle(tint: .brandNavy))
            }
        }
        .padding(Space.m)
        .background(Color.brandTask.opacity(0.07), in: RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous).strokeBorder(Color.brandTask.opacity(0.28), lineWidth: 1))
        .onAppear(perform: preselect)
        .onChange(of: suggestions.map(\.key)) { preselect() }
    }

    private func row(_ s: TaskSuggestion) -> some View {
        let isOn = picked.contains(s.key)
        return HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Button {
                if isOn { picked.remove(s.key) } else { picked.insert(s.key) }
            } label: {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isOn ? Color.brandTaskText : .secondary)
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(titles[s.key] ?? s.title))
            .accessibilityValue(isOn ? "Selected" : "Not Selected")
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("Suggestion")
            VStack(alignment: .leading, spacing: Space.xxs) {
                TextField("To-do", text: Binding(get: { titles[s.key] ?? s.title }, set: { titles[s.key] = $0 }), axis: .vertical)
                    .foregroundStyle(isOn ? .primary : .secondary)
                if s.owner != nil || s.dueDay != nil {
                    HStack(spacing: Space.s) {
                        if let owner = s.owner {
                            Label(SpeakerName.display(owner), systemImage: "person").labelStyle(.tight)
                        }
                        if let due = s.dueDay {
                            Label(Todos.dueLabel(due), systemImage: "calendar").labelStyle(.tight)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Picked at first: the user's own tasks and nobody's, or all when the app does not know the user's name.
    private func preselect() {
        let names = AppSettings.myNames
        for s in suggestions where !known.contains(s.key) {
            known.insert(s.key)
            if names.isEmpty || s.isMine { picked.insert(s.key) }
        }
        picked.formIntersection(Set(suggestions.map(\.key)))
    }

    private func take(asOne: Bool) {
        let chosen = suggestions.filter { picked.contains($0.key) }.map { s -> TaskSuggestion in
            var s = s
            let title = (titles[s.key] ?? s.title).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { s.title = title }
            return s
        }
        let rest = suggestions.filter { !picked.contains($0.key) }
        withAnimation(.snappy) {
            TodoSuggestions.take(chosen, dismissing: rest, from: note, asOne: asOne, in: context)
        }
    }
}

/// The to-dos made from a meeting, on its page: ticked right there, opened with a tap.
struct MadeTodosList: View {
    let todos: [Note]

    @Environment(\.modelContext) private var context
    @Environment(\.openNote) private var openNote

    /// Direction 3: a section head as in the lists ("To-dos 2" in green over a hairline), then each to-do with its
    /// small box first, its title semibold in navy over its due day, a chevron at the end.
    var body: some View {
        let shown = Todos.byDue(todos.stillStored)
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.headingSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: Space.headingSpacing) {
                    Text("To-dos")
                        .accessibilityAddTraits(.isHeader)
                    Text("\(shown.count)").foregroundStyle(.secondary)
                }
                .font(.sectionHeading)
                .foregroundStyle(Color.brandTaskText)
                Rectangle().fill(Look.hairline).frame(height: 0.5)
            }
            .padding(.bottom, Space.xs)
            ForEach(shown) { todo in
                HStack(spacing: Space.m) {
                    TodoCheckbox(isDone: todo.isDone, size: 22) {
                        withAnimation(.snappy) { Todos.setDone(!todo.isDone, todo, in: context) }
                    }
                    Button { openNote(todo.id) } label: {
                        HStack(spacing: Space.s) {
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(todo.displayTitle)
                                    .font(.body.weight(todo.isDone ? .medium : .semibold))
                                    .strikethrough(todo.isDone, color: .secondary)
                                    .foregroundStyle(todo.isDone ? Color.secondary : Color.brandNavy.readable)
                                    .lineLimit(2)
                                TodoDueLabel(note: todo).font(.caption)
                            }
                            Spacer(minLength: Space.xs)
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

extension Todos {
    /// How a ticked to-do leaves its place in a list and comes in at the new one (To-dos and Today: out of the list;
    /// a bowl: further down): a short, calm fade. With Reduce Motion it changes places without any movement.
    static func tickAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.25)
    }

    /// How long a row's swipe takes to close (ms) before its "Mark as Done" ticks the to-do.
    static let swipeCloseDelay = 350
}
