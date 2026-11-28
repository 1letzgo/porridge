import Foundation
import SwiftData
#if os(iOS)
import UIKit
#endif

/// "Add To-do" of the Shortcuts app and Siri (owner, 2026-11-28, "todo auch mit mehr Funktionen", part T7;
/// `AddTodoIntent`): what the shortcut was given, made into the to-do it adds. Pure: clock, calendar and locale come in.
///
/// - Title: required; line breaks become spaces.
/// - Due Date: its day is the due day; a time other than midnight is a reminder at that time (`@remind`). Without a
///   Due Date a day typed in the title counts, as on a to-do's page ("Call Mom tomorrow 3pm", `TodoDateParser`).
/// - Priority: High, Medium or Low (`@priority`).
/// - Notes: the to-do's text; its list lines ("- ", "* ", "• ", "1. ", "☐ ", "- [ ] " …) become subtasks.
/// - Subtasks: a list of text, each item one subtask after the notes.
/// - Bowl: optional, one of the active bowls that may be changed here (`BowlEntity`); without one the Inbox.
enum TodoShortcut {
    struct Request {
        var title: String
        var due: Date?
        var priority: TodoPriority?
        var notes: String?
        var subtasks: [String] = []
        /// The bowl to put it in; nil: the Inbox.
        var bowlID: UUID?
    }

    /// The to-do to add.
    struct Plan: Equatable {
        var title: String
        /// "yyyy-MM-dd" (`Todos.dueKey`).
        var dueDay: String?
        /// The value of `@remind` ("yyyy-MM-dd'T'HH:mm"), on `dueDay`.
        var remind: String?
        var priority: TodoPriority?
        /// The text: notes and subtasks as checklist lines.
        var text: String
        /// The bowl it goes into; nil: the Inbox.
        var bowlID: UUID?
    }

    /// nil when the title is empty.
    static func plan(_ request: Request, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> Plan? {
        let typed = request.title.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return nil }
        var plan = Plan(title: typed, priority: request.priority, text: text(notes: request.notes, subtasks: request.subtasks), bowlID: request.bowlID)
        if let due = request.due {
            plan.dueDay = Todos.dueKey(due, calendar: calendar)
            let time = calendar.dateComponents([.hour, .minute], from: due)
            // A date picked without a time comes at midnight: no reminder then.
            if (time.hour ?? 0) != 0 || (time.minute ?? 0) != 0 {
                plan.remind = TodoReminder(date: due, calendar: calendar).raw
            }
        } else if let found = TodoDateParser.parse(typed, now: now, calendar: calendar, locale: locale) {
            plan.title = found.title
            plan.dueDay = found.dueDay
            plan.remind = found.remind
        }
        return plan
    }

    /// A line of a list: a bullet ("-", "*", "+", "•", "–", "·"), a number ("1.", "2)") or a box ("☐", "☑", "✓", "✔"),
    /// with "[ ]" / "[x]" after the bullet as the editor writes it.
    private static let listLine = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:(?:[-*+•–·]|\d{1,3}[.)])[ \t]+(?:\[([ xX])\][ \t]*)?|([☐☑✓✔])\x{FE0E}?[ \t]*)(.*)$"#
    )

    /// The notes with their list lines as checklist lines (two spaces per level of indent, ticked where they said so),
    /// then one unticked line per item of `subtasks`. Code blocks are left alone; lines without text stay text.
    static func text(notes: String?, subtasks: [String]) -> String {
        var lines: [String] = []
        var inFence = false
        let notes = (notes ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            for line in notes.components(separatedBy: "\n") {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); lines.append(line); continue }
                lines.append(inFence ? line : checklist(line) ?? line)
            }
        }
        let items = subtasks.flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !items.isEmpty {
            // A blank line between prose and the list, none after a list.
            if let last = lines.last, Todos.subtasks(in: last).isEmpty { lines.append("") }
            lines += items.map { "- [ ] " + (checklistText($0) ?? $0) }
        }
        return lines.joined(separator: "\n")
    }

    /// The line as a checklist line, when it is a list line with text.
    private static func checklist(_ line: String) -> String? {
        let ns = line as NSString
        guard let m = listLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let body = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        let space = ns.substring(with: m.range(at: 1))
        let indent = space.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        let tick = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
        let box = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : nil
        let done = (tick.map { $0 != " " } ?? false) || (box.map { $0 != "☐" } ?? false)
        return String(repeating: "  ", count: indent) + (done ? "- [x] " : "- [ ] ") + body
    }

    /// An item of the subtasks list that brought its own bullet: its text without it.
    private static func checklistText(_ item: String) -> String? {
        guard let line = checklist(item), let range = line.range(of: #"^\s*- \[[ x]\] "#, options: .regularExpression) else { return nil }
        return String(line[range.upperBound...])
    }

    /// What Siri says once it is added: "Added “Call Mom”, due Tomorrow at 3:00 PM."; with a bowl "Added “Call Mom” to
    /// Family, due Tomorrow at 3:00 PM."
    static func confirmation(_ plan: Plan, bowl: String? = nil, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let day = plan.dueDay else {
            if let bowl { return String(localized: "Added “\(plan.title)” to \(bowl).") }
            return String(localized: "Added “\(plan.title)” to your inbox.")
        }
        let label = Todos.dueLabel(day, now: now, calendar: calendar, locale: locale)
        if let reminder = TodoReminder(plan.remind) {
            let time = reminder.timeText(calendar: calendar, locale: locale)
            if let bowl { return String(localized: "Added “\(plan.title)” to \(bowl), due \(label) at \(time).") }
            return String(localized: "Added “\(plan.title)”, due \(label) at \(time).")
        }
        if let bowl { return String(localized: "Added “\(plan.title)” to \(bowl), due \(label).") }
        return String(localized: "Added “\(plan.title)”, due \(label).")
    }

    /// The bowls a shortcut may put a to-do into: active (not archived) and not shared to view only, by name as the
    /// Finder sorts names.
    @MainActor
    static func bowls(_ folders: [NoteFolder], isReadOnly: ((UUID) -> Bool)? = nil) -> [NoteFolder] {
        let readOnly = isReadOnly ?? { BowlSharing.shared.isReadOnly($0) }
        return folders.filter { !$0.isArchived && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && !readOnly($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: The store the shortcuts write to

    /// The app's store (`PorridgeApp` at launch, also when a shortcut launches it in the background).
    @MainActor private(set) static var context: ModelContext?

    @MainActor
    static func attach(_ context: ModelContext) {
        self.context = context
    }

    /// After a shortcut changed a to-do: the widgets show it and the reminders are planned at once (the app may be
    /// running in the background only for the shortcut, without its views). A new reminder asks for permission the
    /// first time only while the app is in front; otherwise the next reminder set in the app asks.
    @MainActor
    static func didChange(_ context: ModelContext, reminder: Bool) async {
        WidgetSync.publish((try? context.fetch(FetchDescriptor<Note>())) ?? [])
        #if os(iOS)
        let inFront = UIApplication.shared.applicationState == .active
        #else
        let inFront = true
        #endif
        if reminder, inFront {
            await TodoReminderScheduler.shared.reminderWasSet().value
        } else {
            await TodoReminderScheduler.shared.refresh()
        }
    }
}

@MainActor
extension Todos {
    /// A new open to-do in the Inbox or the bowl chosen, as "Add To-do" plans it (`TodoShortcut`): title, text, due day,
    /// reminder and priority, the way the app's own menus store them.
    @discardableResult
    static func add(_ plan: TodoShortcut.Plan, in context: ModelContext, now: Date = Date()) -> Note {
        let note = Note()
        note.source = .note
        note.title = plan.title
        note.titleIsCustom = true
        note.text = plan.text
        note.todoState = .open
        note.todoDueDay = plan.dueDay
        // The reminder is on the due day (`TodoReminders`); without a day none.
        if let reminder = TodoReminder(plan.remind), reminder.day == plan.dueDay { note.setMark(.remind, reminder.raw) }
        note.todoPriority = plan.priority
        if let bowl = plan.bowlID {
            // Filed into the bowl, as an entry put into one in the app.
            note.projectIDs = [bowl.uuidString]
            note.filedAt = now
        }
        note.createdAt = now
        note.updatedAt = now
        context.insert(note)
        try? context.save()
        return note
    }
}
