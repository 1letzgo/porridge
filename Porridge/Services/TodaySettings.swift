import Foundation

/// Today's cards as this device keeps them (owner decision E4 of the day arc: in `UserDefaults`, never synced, no
/// model field): when the day ends ("Day Ends At", 18:00–23:30, 22:00 by default), which only says when the evening
/// card "Still Open Today" begins (two hours before), not what "today" is; whether there is an evening card at all
/// ("Evening Review"); and the cards put away with "Hide", each for the day it was hidden on.
struct TodaySettings: Equatable {
    /// Minutes after midnight.
    var dayEndsAt = TodaySettings.defaultDayEndsAt
    var eveningReview = true
    /// The day ("yyyy-MM-dd") "From Yesterday" was hidden on; it is back the next day.
    var hiddenLeftover: String?
    /// The day "Still Open Today" was hidden on.
    var hiddenEvening: String?

    static let dayEndsAtKey = "todayDayEndsAt"
    static let eveningReviewKey = "todayEveningReview"
    static let hiddenLeftoverKey = "todayHidden.leftover"
    static let hiddenEveningKey = "todayHidden.evening"

    static let defaultDayEndsAt = 22 * 60
    static let earliestDayEnd = 18 * 60
    static let latestDayEnd = 23 * 60 + 30
    /// How long before the end of the day the evening card begins.
    static let eveningLead = 2 * 60
    /// The choices of "Day Ends At": every half hour from 18:00 to 23:30.
    static let dayEndChoices = Array(stride(from: earliestDayEnd, through: latestDayEnd, by: 30))

    /// Posted when a setting or a hidden card changed, so the Mac's list builds Today again (SwiftUI reads the keys).
    static let changedNotification = Notification.Name("TodaySettingsChanged")

    /// A stored time outside 18:00–23:30 counts as the nearest end of it.
    static func clamped(_ minutes: Int) -> Int {
        min(max(minutes, earliestDayEnd), latestDayEnd)
    }

    static func load(_ defaults: UserDefaults = .standard) -> TodaySettings {
        var settings = TodaySettings()
        if let minutes = defaults.object(forKey: dayEndsAtKey) as? Int { settings.dayEndsAt = clamped(minutes) }
        settings.eveningReview = defaults.object(forKey: eveningReviewKey) as? Bool ?? true
        settings.hiddenLeftover = defaults.string(forKey: hiddenLeftoverKey)
        settings.hiddenEvening = defaults.string(forKey: hiddenEveningKey)
        return settings
    }

    static var current: TodaySettings { load() }

    /// The card was hidden on that day.
    func isHidden(_ kind: TodayPlan.CardKind, on dayKey: String) -> Bool {
        switch kind {
        case .leftover: hiddenLeftover == dayKey
        case .evening: hiddenEvening == dayKey
        }
    }

    /// When the evening card begins on `day`: "Day Ends At" less two hours (20:00 for 22:00).
    func eveningStart(of day: Date, calendar: Calendar = .current) -> Date {
        let start = TodaySettings.clamped(dayEndsAt) - TodaySettings.eveningLead
        let midnight = calendar.startOfDay(for: day)
        return calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: midnight) ?? midnight
    }

    /// "Hide": the card is put away until the next day, on this device.
    static func hide(_ kind: TodayPlan.CardKind, on dayKey: String, defaults: UserDefaults = .standard) {
        defaults.set(dayKey, forKey: kind == .leftover ? hiddenLeftoverKey : hiddenEveningKey)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func setDayEndsAt(_ minutes: Int, defaults: UserDefaults = .standard) {
        defaults.set(clamped(minutes), forKey: dayEndsAtKey)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func setEveningReview(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: eveningReviewKey)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    /// "22:00" (or "10:00 PM"), as the device writes times.
    static func timeTitle(_ minutes: Int, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: Date())
        let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
        return date.formatted(date: .omitted, time: .shortened)
    }
}
