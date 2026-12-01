import XCTest
@testable import Porridge

/// Which calendars show: merged calendar by calendar, followed between devices.
@MainActor
final class CalendarVisibilityTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testAllVisibleAtFirstAndMergedCalendarByCalendar() {
        let none = CalendarVisibility()
        XCTAssertTrue(none.isVisible("work"), "every calendar shows as today")
        let a = none.setting("work", hidden: true, now: t0).setting("home", hidden: true, now: t0)
        let b = none.setting("work", hidden: false, now: t0.addingTimeInterval(5)).setting("club", hidden: true, now: t0)
        let merged = CalendarVisibility.merged(a, b)
        XCTAssertTrue(merged.isVisible("work"), "shown again later on the other device")
        XCTAssertFalse(merged.isVisible("home"))
        XCTAssertFalse(merged.isVisible("club"))
        XCTAssertEqual(merged, CalendarVisibility.merged(b, a))
        XCTAssertEqual(merged.hiddenIDs, ["home", "club"])
        // The same moment: hidden wins on every device.
        let tie = CalendarVisibility.merged(none.setting("x", hidden: false, now: t0), none.setting("x", hidden: true, now: t0))
        XCTAssertFalse(tie.isVisible("x"))
    }

    func testStoreFollowsOtherDevices() throws {
        let cloud = MemoryKeyValueSync()
        let store = CalendarVisibilityStore(defaults: UserDefaults(suiteName: "CalendarVisibilityTests-\(UUID().uuidString)")!, cloud: cloud)
        store.setVisible(false, calendarID: "work", now: t0)
        XCTAssertFalse(store.isVisible("work"))
        let other = CalendarVisibility().setting("home", hidden: true, now: t0)
        cloud.changeExternally(CalendarVisibility.storageKey, try JSONEncoder().encode(other))
        XCTAssertFalse(store.isVisible("home"))
        XCTAssertFalse(store.isVisible("work"))
        let again = CalendarVisibilityStore(defaults: UserDefaults(suiteName: "CalendarVisibilityTests-\(UUID().uuidString)")!, cloud: cloud)
        XCTAssertFalse(again.isVisible("work"), "another device reads it from iCloud")
    }
}
