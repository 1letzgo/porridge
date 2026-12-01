import Foundation
import Observation

/// Which calendars the app shows (Today, its week strip, the bowls' appointments, the widget, Record Meeting and the
/// meeting alerts): all of them unless one is hidden. Kept per calendar (`EKCalendar.calendarIdentifier`, or a
/// provider's prefixed id later) in iCloud key-value storage (key `calendarVisibility`, a copy in this device's
/// settings), merged calendar by calendar, the later change wins. Appointments of a hidden calendar are not read
/// (`CalendarAccess`); links of entries to them (`AppointmentLinks`) stay as they are and show again with it.
struct CalendarVisibility: Codable, Hashable, Sendable {
    struct Row: Codable, Hashable, Sendable {
        var isHidden: Bool
        var changedAt: Date
    }

    var rows: [String: Row] = [:]

    static func merged(_ a: CalendarVisibility?, _ b: CalendarVisibility?) -> CalendarVisibility {
        guard let a else { return b ?? CalendarVisibility() }
        guard let b else { return a }
        var result = a
        for (id, row) in b.rows {
            guard let mine = result.rows[id] else { result.rows[id] = row; continue }
            // The later change wins; the same moment: hidden, so every device picks the same.
            if row.changedAt > mine.changedAt || (row.changedAt == mine.changedAt && row.isHidden && !mine.isHidden) {
                result.rows[id] = row
            }
        }
        return result
    }

    func setting(_ id: String, hidden: Bool, now: Date = Date()) -> CalendarVisibility {
        var result = self
        result.rows[id] = Row(isHidden: hidden, changedAt: now)
        return result
    }

    func isVisible(_ id: String) -> Bool { rows[id]?.isHidden != true }

    var hiddenIDs: Set<String> { Set(rows.compactMap { $0.value.isHidden ? $0.key : nil }) }

    // MARK: What the calendar reading sees

    static let storageKey = "calendarVisibility"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var hidden: Set<String>?

    /// The hidden calendars, for readings on any thread (`CalendarAccess`): from this device's copy until the store
    /// set them.
    static var hiddenNow: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if let hidden { return hidden }
        let stored = UserDefaults.standard.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode(CalendarVisibility.self, from: $0) }?.hiddenIDs ?? []
        hidden = stored
        return stored
    }

    static func setHiddenNow(_ ids: Set<String>) {
        lock.lock()
        hidden = ids
        lock.unlock()
    }
}

/// The visibility of the calendars, followed between devices. A change reads the calendars again everywhere (the
/// calendar's own change notification).
@MainActor
@Observable
final class CalendarVisibilityStore {
    static let shared = CalendarVisibilityStore(defaults: .standard, cloud: CloudKeyValue.store, publishes: true)

    private(set) var visibility = CalendarVisibility()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: (any KeyValueSync)?
    @ObservationIgnored private let publishes: Bool
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// `publishes`: sets what the calendar reading sees and tells the app (the shared store; tests pass false).
    init(defaults: UserDefaults, cloud: (any KeyValueSync)?, publishes: Bool = false) {
        self.defaults = defaults
        self.cloud = cloud
        self.publishes = publishes
        visibility = Self.decode(defaults.data(forKey: CalendarVisibility.storageKey)) ?? CalendarVisibility()
        if let cloud {
            observer = cloud.observeExternalChanges { [weak self] in
                MainActor.assumeIsolated { self?.followCloud() }
            }
            cloud.synchronize()
            followCloud()
        }
        if publishes { CalendarVisibility.setHiddenNow(visibility.hiddenIDs) }
    }

    func isVisible(_ calendarID: String) -> Bool { visibility.isVisible(calendarID) }

    /// Shows or hides a calendar.
    func setVisible(_ visible: Bool, calendarID: String, now: Date = Date()) {
        guard visibility.isVisible(calendarID) != visible else { return }
        set(visibility.setting(calendarID, hidden: !visible, now: now))
    }

    /// Takes away the rows of calendars whose id starts so (a CalDAV account removed).
    func removeRows(prefix: String) {
        var new = visibility
        new.rows = new.rows.filter { !$0.key.hasPrefix(prefix) }
        guard new != visibility else { return }
        set(new)
    }

    func followCloud() {
        let merged = CalendarVisibility.merged(visibility, Self.decode(cloud?.data(forKey: CalendarVisibility.storageKey)))
        guard merged != visibility else { return }
        set(merged)
    }

    private func set(_ new: CalendarVisibility) {
        let hiddenBefore = visibility.hiddenIDs
        visibility = new
        if let data = try? JSONEncoder().encode(new) {
            defaults.set(data, forKey: CalendarVisibility.storageKey)
            cloud?.set(data, forKey: CalendarVisibility.storageKey)
        }
        guard publishes, new.hiddenIDs != hiddenBefore else { return }
        CalendarVisibility.setHiddenNow(new.hiddenIDs)
        CalendarAccess.visibilityChanged()
    }

    private static func decode(_ data: Data?) -> CalendarVisibility? {
        data.flatMap { try? JSONDecoder().decode(CalendarVisibility.self, from: $0) }
    }
}
