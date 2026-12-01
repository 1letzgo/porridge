import Foundation

/// A to-do (`VTODO`) of a CalDAV calendar as the sync reads and writes it. Only the properties Porridge keeps are
/// changed; everything else of the resource (other properties, alarms, time zones, other components) is written back
/// as it was read.
enum CalDAVTodo {
    /// The X- property that names the entry a task belongs to (tasks Porridge made also have the UID
    /// `porridge-<UUID>`).
    static let entryProperty = "X-PORRIDGE-ENTRY"
    static let uidPrefix = "porridge-"

    /// The task of a resource: its first `VTODO`; nil for anything else (an appointment, a journal).
    static func todo(in calendar: ICalComponent) -> ICalComponent? {
        calendar.component("VTODO")
    }

    /// The fields of a `VTODO`.
    static func fields(_ todo: ICalComponent, zone: TimeZone = .current) -> TaskFields {
        let status = todo.property("STATUS")?.value.uppercased()
        let percent = todo.property("PERCENT-COMPLETE").flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) }
        let isDone = status == "COMPLETED" || (status == nil && (todo.property("COMPLETED") != nil || percent == 100))
        let due = todo.property("DUE").flatMap { ICalendar.readDate($0, in: zone) }
        let rules = todo.all("RRULE")
        var repeatRule: RemoteRepeat?
        if rules.count == 1, let rule = rules.first {
            repeatRule = TaskRRule.read(rule.value, due: due?.day)
        } else if !rules.isEmpty {
            repeatRule = .unmapped(rules.map(\.value).joined(separator: "\n"))
        }
        let priority = todo.property("PRIORITY").flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) }.flatMap(TaskPriorityNumber.priority)
        return TaskFields(
            title: todo.property("SUMMARY")?.text ?? "",
            notes: TaskNotes.markdown(fromPlainNotes: todo.property("DESCRIPTION")?.text ?? ""),
            isDone: isDone, due: due, priority: priority, repeatRule: repeatRule
        )
    }

    /// The entry a `VTODO` belongs to: its X- property, or a UID Porridge gave it.
    static func porridgeID(_ todo: ICalComponent) -> UUID? {
        if let id = todo.property(entryProperty).flatMap({ UUID(uuidString: $0.value.trimmingCharacters(in: .whitespaces)) }) { return id }
        guard let uid = todo.property("UID")?.value, uid.hasPrefix(uidPrefix) else { return nil }
        return UUID(uuidString: String(uid.dropFirst(uidPrefix.count)))
    }

    static func uid(_ calendar: ICalComponent) -> String? {
        todo(in: calendar)?.property("UID")?.value
    }

    /// A new resource for a task Porridge makes: `VCALENDAR` with one `VTODO`, UID `porridge-<UUID>`.
    static func newCalendar(_ write: TaskWrite, now: Date = Date()) -> ICalComponent {
        var todo = ICalComponent("VTODO")
        todo.properties = [
            ICalProperty("UID", uidPrefix + write.porridgeID.uuidString),
            ICalProperty("DTSTAMP", ICalendar.utcStamp(now)),
            ICalProperty("CREATED", ICalendar.utcStamp(now)),
        ]
        apply(write, to: &todo, now: now)
        return ICalComponent("VCALENDAR", properties: [
            ICalProperty("VERSION", "2.0"),
            ICalProperty("PRODID", "-//Porridge//To-do Sync//EN"),
        ], components: [todo])
    }

    /// The resource with the task's fields written over what it had; everything Porridge does not keep stays.
    static func updating(_ calendar: ICalComponent, with write: TaskWrite, now: Date = Date()) -> ICalComponent {
        var result = calendar
        guard let index = result.components.firstIndex(where: { $0.name == "VTODO" }) else { return calendar }
        var todo = result.components[index]
        apply(write, to: &todo, now: now)
        result.components[index] = todo
        return result
    }

    private static func apply(_ write: TaskWrite, to todo: inout ICalComponent, now: Date) {
        let fields = write.fields
        let before = Self.fields(todo)
        todo.set("SUMMARY", ICalProperty("SUMMARY", ICalendar.escape(fields.title)))
        let notes = TaskNotes.plainNotes(fields.notes)
        todo.set("DESCRIPTION", notes.isEmpty ? nil : ICalProperty("DESCRIPTION", ICalendar.escape(notes)))
        if fields.isDone != before.isDone || todo.property("STATUS") == nil {
            todo.set("STATUS", ICalProperty("STATUS", fields.isDone ? "COMPLETED" : "NEEDS-ACTION"))
            if fields.isDone {
                if todo.property("COMPLETED") == nil { todo.set("COMPLETED", ICalProperty("COMPLETED", ICalendar.utcStamp(now))) }
                if todo.property("PERCENT-COMPLETE") != nil { todo.set("PERCENT-COMPLETE", ICalProperty("PERCENT-COMPLETE", "100")) }
            } else {
                todo.set("COMPLETED", nil)
                if todo.property("PERCENT-COMPLETE")?.value == "100" { todo.set("PERCENT-COMPLETE", nil) }
            }
        }
        if fields.due != before.due {
            todo.set("DUE", fields.due.map(ICalendar.dueProperty))
        }
        if fields.priority != before.priority {
            let number = TaskPriorityNumber.number(fields.priority)
            todo.set("PRIORITY", number == 0 ? nil : ICalProperty("PRIORITY", String(number)))
        }
        // Porridge never writes a rule; it only takes one away where the to-do keeps its own rhythm.
        if fields.repeatRule == nil, before.repeatRule != nil, todo.property("RRULE") != nil {
            todo.set("RRULE", nil)
        }
        todo.set(entryProperty, ICalProperty(entryProperty, write.porridgeID.uuidString))
        todo.set("LAST-MODIFIED", ICalProperty("LAST-MODIFIED", ICalendar.utcStamp(now)))
        todo.set("DTSTAMP", ICalProperty("DTSTAMP", ICalendar.utcStamp(now)))
    }
}
