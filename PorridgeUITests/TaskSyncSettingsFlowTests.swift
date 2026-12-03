import XCTest

/// Settings › Calendars & To-dos against Reminders in memory (`-taskSyncFake YES`, never the real Reminders): a list is
/// chosen for a bowl, its preview confirmed, its reminder comes in as a to-do of the bowl; a to-do ticked in Porridge
/// is done in the list; deleting the list's reminders at once pauses, and Review › Keep All brings them back.
/// Screenshots go to `SHOTS_DIR` when it exists (`settings-caltodo-1/2/3.png`).
final class TaskSyncSettingsFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp/porridge-shots")
    }

    private func shoot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func openAccountPage(_ app: XCUIApplication) {
        app.openSettings()
        let area = app.buttons["SettingsArea-calendarsTodos"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 10), "no Calendars & To-dos area")
        area.tap()
        let account = app.buttons["SettingsRemindersAccount"]
        XCTAssertTrue(account.waitForExistence(timeout: 5), "no Reminders row")
        account.tap()
        XCTAssertTrue(app.staticTexts["To-do Lists"].waitForExistence(timeout: 10), "the account page has no lists")
    }

    /// The bowl `name` opened from Bowls (its to-dos are there; the To-dos tab went on 2026-12-02).
    private func openBowl(_ app: XCUIApplication, _ name: String) {
        app.openTab("Bowls")
        let back = app.buttons["Back"].firstMatch
        if back.exists, !app.buttons["BowlSort"].exists { back.tap() }
        let bowl = app.cells.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(app.reveal(bowl), "the bowl \(name) is not in Bowls")
        bowl.tap()
    }

    func testChooseAListTickAndKeepAPause() throws {
        let prefix = "Sync \(UUID().uuidString.prefix(6))"
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-taskSyncFake", "YES", "-seedTodos", prefix, "-seedTodoCount", "0",
                                "-taskSyncSeedWork", "\(prefix) reminder"]
        app.launch()

        // The area.
        app.openSettings()
        let area = app.buttons["SettingsArea-calendarsTodos"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 10), "no Calendars & To-dos area")
        area.tap()
        XCTAssertTrue(app.buttons["SettingsRemindersAccount"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["To-do Reminders"].firstMatch.exists, "the to-dos' settings are on the page")
        XCTAssertFalse(app.switches["Show Work"].exists, "the calendars' switches are on their account's page")
        shoot("settings-caltodo-1")

        // The calendars: a row of the same page leads to Apple's calendars with their switches.
        let calendars = app.buttons["SettingsCalendarsAccount"]
        XCTAssertTrue(calendars.exists, "no row for the calendars")
        XCTAssertEqual(calendars.label.contains("All Shown"), true, "the row's value: \(calendars.label)")
        calendars.tap()
        XCTAssertTrue(app.switches["Show Work"].firstMatch.waitForExistence(timeout: 5), "the calendars have no switches")
        app.goBack()
        XCTAssertTrue(app.buttons["SettingsRemindersAccount"].waitForExistence(timeout: 5), "back is not the page")
        app.buttons["SettingsRemindersAccount"].tap()

        // "Work" into the bowl: the preview first, nothing before Sync.
        let menu = app.buttons["ListTarget-Work"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "no menu for the list Work")
        menu.tap()
        let bowl = app.buttons[prefix].firstMatch
        XCTAssertTrue(bowl.waitForExistence(timeout: 5), "the bowl is not in the menu")
        XCTAssertFalse(app.buttons["Unavailable Bowl"].exists)
        bowl.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no preview before the first sync")
        XCTAssertTrue(alert.label.contains("Work"), "preview title: \(alert.label)")
        let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(message.contains("2 reminders come in"), "preview: \(message)")
        XCTAssertTrue(message.contains("1 open to-do goes to the list"), "preview: \(message)")
        alert.buttons["Sync"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(app.switches["Show Work"].exists, "the account page shows no calendars")
        shoot("settings-caltodo-2")

        // The reminder is a to-do in the bowl.
        app.goBack()
        app.goBack()
        openBowl(app, prefix)
        let imported = app.staticTexts["\(prefix) reminder A"].firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 15), "the reminder did not come in")
        imported.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", prefix)).firstMatch.waitForExistence(timeout: 5)
            || app.staticTexts[prefix].firstMatch.waitForExistence(timeout: 2), "the to-do is not in the bowl")
        app.buttons["Back"].firstMatch.tap()

        // Ticked in Porridge, done in the list.
        let overdue = app.staticTexts["\(prefix) long overdue"].firstMatch
        XCTAssertTrue(overdue.waitForExistence(timeout: 10))
        overdue.tap()
        let box = app.switches["To-do"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        app.buttons["Back"].firstMatch.tap()
        sleep(5)
        openAccountPage(app)
        app.swipeUp()
        let done = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "\(prefix) long overdue [done]")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the reminder was not ticked")

        // Every reminder of Work deleted at once: a pause, then Keep All.
        let delete = app.buttons["FakeDeleteWork"]
        XCTAssertTrue(app.reveal(delete))
        delete.tap()
        app.goBack()
        // No Sync Now: the change notice of the deletion runs the sync by itself (after Reminders' delay).
        let review = app.buttons["TaskSyncReview"]
        XCTAssertTrue(review.waitForExistence(timeout: 25), "no pause after deleting the list's reminders")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Paused: 3 to-dos'")).firstMatch.exists)
        shoot("settings-caltodo-3")
        review.tap()
        let keep = app.buttons["TaskSyncKeep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["\(prefix) reminder A"].exists, "Review names what would be deleted")
        keep.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 10), "the pause stays after Keep All")
        app.goBack()
        openBowl(app, prefix)
        XCTAssertTrue(app.staticTexts["\(prefix) reminder A"].firstMatch.waitForExistence(timeout: 5), "Keep deleted the to-do")
    }
}
