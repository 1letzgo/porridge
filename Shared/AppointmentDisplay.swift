import Foundation

/// How an appointment's times are written, the same in the app (Today's timeline on the iPhone, the iPad and the Mac)
/// and in the Today widget, which cannot see the app's `TodayPlan`.
enum AppointmentTime {
    /// "10:00" (or "10:00 AM"), as the device writes times.
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "Now · until 13:30": an appointment on now, in place of its hours.
    static func runningUntil(_ end: Date) -> String {
        String(localized: "Now · until \(time(end))")
    }
}

/// A calendar's color as the app keeps it ("#1BADF8", `CalendarAppointment.calendarColor`), for the app's timeline
/// (`TimelineTrack`) and the Today widget.
enum CalendarColorHex {
    /// "#1BADF8" as red, green and blue from 0 to 1; nil for anything else.
    static func rgb(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
}
