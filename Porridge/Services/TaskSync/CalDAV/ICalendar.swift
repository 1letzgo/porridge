import Foundation

// iCalendar (RFC 5545) as the CalDAV provider reads and writes it: content lines with their parameters, nested
// components, unfolding and folding, escaping of text. A component keeps every property and component it does not
// know, in order, so that writing a task back never loses what another app put into it (alarms, categories,
// attachments, X- properties).

/// One content line: `NAME;PARAM=value:value`. `value` is kept as written (escaped); `text` reads it as TEXT.
struct ICalProperty: Hashable, Sendable {
    var name: String
    var params: [Param] = []
    var value: String

    struct Param: Hashable, Sendable {
        var name: String
        var value: String
    }

    init(_ name: String, _ value: String, params: [Param] = []) {
        self.name = name.uppercased()
        self.value = value
        self.params = params
    }

    func param(_ name: String) -> String? {
        params.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The value read as TEXT (unescaped).
    var text: String { ICalendar.unescape(value) }
}

/// A component (`VCALENDAR`, `VTODO`, `VALARM`, `VTIMEZONE`…) with its properties and inner components in order.
struct ICalComponent: Hashable, Sendable {
    var name: String
    var properties: [ICalProperty] = []
    var components: [ICalComponent] = []

    init(_ name: String, properties: [ICalProperty] = [], components: [ICalComponent] = []) {
        self.name = name.uppercased()
        self.properties = properties
        self.components = components
    }

    func property(_ name: String) -> ICalProperty? {
        properties.first { $0.name == name.uppercased() }
    }

    func all(_ name: String) -> [ICalProperty] {
        properties.filter { $0.name == name.uppercased() }
    }

    /// Replaces the first property of that name (keeping its place) and drops others of that name; nil removes all.
    mutating func set(_ name: String, _ property: ICalProperty?) {
        let upper = name.uppercased()
        guard let property else {
            properties.removeAll { $0.name == upper }
            return
        }
        if let index = properties.firstIndex(where: { $0.name == upper }) {
            properties[index] = property
            properties = properties.enumerated().filter { $0.offset == index || $0.element.name != upper }.map(\.element)
        } else {
            // Before the first inner component's place: after the last property.
            properties.append(property)
        }
    }

    /// The first inner component of that name.
    func component(_ name: String) -> ICalComponent? {
        components.first { $0.name == name.uppercased() }
    }
}

enum ICalendar {
    // MARK: Reading

    /// The outermost component of the text (usually `VCALENDAR`); nil when it is not iCalendar.
    static func parse(_ text: String) -> ICalComponent? {
        var stack: [ICalComponent] = []
        var root: ICalComponent?
        for line in unfold(text) where !line.isEmpty {
            guard let property = parseLine(line) else { continue }
            switch property.name {
            case "BEGIN":
                stack.append(ICalComponent(property.value))
            case "END":
                guard let done = stack.popLast() else { return nil }
                if stack.isEmpty {
                    if root == nil { root = done }
                } else {
                    stack[stack.count - 1].components.append(done)
                }
            default:
                guard !stack.isEmpty else { continue }
                stack[stack.count - 1].properties.append(property)
            }
        }
        return root
    }

    /// Lines with their continuations joined (a line starting with a space or a tab continues the one before).
    static func unfold(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for raw in normalized.components(separatedBy: "\n") {
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += String(raw.dropFirst())
            } else {
                lines.append(raw)
            }
        }
        return lines
    }

    /// One content line: the name, the parameters (values may be quoted and hold `:`, `;` and `,`), the value.
    static func parseLine(_ line: String) -> ICalProperty? {
        var name = ""
        var params: [ICalProperty.Param] = []
        var index = line.startIndex
        // The name.
        while index < line.endIndex, line[index] != ";", line[index] != ":" {
            name.append(line[index])
            index = line.index(after: index)
        }
        guard !name.isEmpty, index < line.endIndex else { return nil }
        // The parameters.
        while index < line.endIndex, line[index] == ";" {
            index = line.index(after: index)
            var paramName = ""
            while index < line.endIndex, line[index] != "=", line[index] != ":", line[index] != ";" {
                paramName.append(line[index])
                index = line.index(after: index)
            }
            var value = ""
            if index < line.endIndex, line[index] == "=" {
                index = line.index(after: index)
                var quoted = false
                while index < line.endIndex {
                    let c = line[index]
                    if c == "\"" { quoted.toggle(); value.append(c); index = line.index(after: index); continue }
                    if !quoted, c == ";" || c == ":" { break }
                    value.append(c)
                    index = line.index(after: index)
                }
            }
            params.append(.init(name: paramName.uppercased(), value: value))
        }
        guard index < line.endIndex, line[index] == ":" else { return nil }
        let value = String(line[line.index(after: index)...])
        return ICalProperty(name, value, params: params)
    }

    // MARK: Writing

    /// The component as text: CRLF line ends, lines folded at 75 octets (never inside a UTF-8 character).
    static func serialize(_ component: ICalComponent) -> String {
        var lines: [String] = []
        write(component, into: &lines)
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func write(_ component: ICalComponent, into lines: inout [String]) {
        lines.append("BEGIN:" + component.name)
        for property in component.properties { lines.append(line(property)) }
        for inner in component.components { write(inner, into: &lines) }
        lines.append("END:" + component.name)
    }

    static func line(_ property: ICalProperty) -> String {
        var text = property.name
        for param in property.params { text += ";" + param.name + "=" + param.value }
        return text + ":" + property.value
    }

    /// Folds a line after at most 75 octets; continuation lines start with a space.
    static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var parts: [String] = []
        var current = ""
        var octets = 0
        var limit = 75
        for character in line {
            let size = String(character).utf8.count
            if octets + size > limit {
                parts.append(current)
                current = ""
                octets = 0
                limit = 74 // the leading space counts
            }
            current.append(character)
            octets += size
        }
        parts.append(current)
        return parts.joined(separator: "\r\n ")
    }

    // MARK: Text

    /// TEXT as written: backslash, semicolon and comma escaped, line breaks as `\n`.
    static func escape(_ text: String) -> String {
        var result = ""
        for character in text.replacingOccurrences(of: "\r\n", with: "\n") {
            switch character {
            case "\\": result += "\\\\"
            case ";": result += "\\;"
            case ",": result += "\\,"
            case "\n", "\r": result += "\\n"
            default: result.append(character)
            }
        }
        return result
    }

    static func unescape(_ value: String) -> String {
        var result = ""
        var escaping = false
        for character in value {
            if escaping {
                switch character {
                case "n", "N": result += "\n"
                default: result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result += "\\" }
        return result
    }

    // MARK: Dates

    /// "20270105T150000Z" of a moment, in UTC.
    static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// A DATE or DATE-TIME value as the day and, for a time, the wall clock time in `zone` (the device's): UTC and
    /// TZID times are converted, floating times taken as they are, a TZID the system does not know read as floating.
    static func readDate(_ property: ICalProperty, in zone: TimeZone = .current) -> TaskDue? {
        let value = property.value.trimmingCharacters(in: .whitespaces)
        let digits = value.filter(\.isNumber)
        guard digits.count >= 8, let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.dropFirst(6).prefix(2)) else { return nil }
        let dayKey = String(format: "%04d-%02d-%02d", year, month, day)
        let isDate = property.param("VALUE")?.uppercased() == "DATE" || !value.contains("T")
        if isDate { return .day(dayKey) }
        guard digits.count >= 12, let hour = Int(digits.dropFirst(8).prefix(2)), let minute = Int(digits.dropFirst(10).prefix(2)) else {
            return .day(dayKey)
        }
        let second = digits.count >= 14 ? Int(digits.dropFirst(12).prefix(2)) ?? 0 : 0
        let source: TimeZone?
        if value.hasSuffix("Z") {
            source = TimeZone(identifier: "UTC")
        } else if let tzid = property.param("TZID")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) {
            source = TimeZone(identifier: tzid)
        } else {
            source = nil
        }
        guard let source else { return .dayTime(day: dayKey, hour: hour, minute: minute) }
        var from = Calendar(identifier: .gregorian)
        from.timeZone = source
        guard let date = from.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)) else {
            return .dayTime(day: dayKey, hour: hour, minute: minute)
        }
        var to = Calendar(identifier: .gregorian)
        to.timeZone = zone
        let c = to.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return .dayTime(day: String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0), hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    /// A due date as written: `VALUE=DATE` for a day, a floating DATE-TIME for a day with a time.
    static func dueProperty(_ due: TaskDue) -> ICalProperty {
        let digits = due.day.replacingOccurrences(of: "-", with: "")
        switch due {
        case .day:
            return ICalProperty("DUE", digits, params: [.init(name: "VALUE", value: "DATE")])
        case .dayTime(_, let hour, let minute):
            return ICalProperty("DUE", digits + String(format: "T%02d%02d00", hour, minute))
        }
    }
}
