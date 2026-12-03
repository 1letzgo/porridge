import XCTest

/// Settings › Calendars & To-dos with a CalDAV server in memory (`-taskSyncFake YES -taskSyncFakeCalDAV YES`; never a
/// real server): Add CalDAV Account… with Check Connection, the account's page, a list into the Inbox with its
/// preview, its task comes in as a to-do, ticked in Porridge it is done on the server. Screenshots go to `SHOTS_DIR`
/// (`caldav-add-account.png`, `caldav-account-page.png`).
final class CalDAVSettingsFlowTests: XCTestCase {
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

    private func type(_ text: String, into identifier: String, of app: XCUIApplication) {
        let field = app.textFields[identifier].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no field \(identifier)")
        // The previous field's keyboard may still be settling: the field is tapped until it has the keyboard, then
        // the text is typed and checked letter for letter (a doubled or early key is deleted and typed again; a
        // check by "contains" let a mistyped field through, found by the test run on c8e8742).
        for _ in 0..<3 where !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) {
            field.tap()
            usleep(600_000)
        }
        app.typeChecked(text, into: field, replacing: true)
    }

    func testAddAccountChooseAListAndTickBack() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-taskSyncFake", "YES", "-taskSyncFakeCalDAV", "YES",
                                "-taskSyncFakeCalDAVPassword", "test"]
        app.launch()
        app.openSettings()
        let area = app.buttons["SettingsArea-calendarsTodos"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 10))
        area.tap()

        // Add the account: a user name the server does not know first, then the right one (the password comes in as a
        // launch argument: a secure field does not take typing reliably in UI tests).
        let add = app.buttons["AddCalDAVAccount"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no Add CalDAV Account…")
        add.tap()
        type("caldav.test", into: "CalDAVServer", of: app)
        type("nobody", into: "CalDAVUser", of: app)
        app.buttons["CalDAVCheck"].tap()
        let result = app.staticTexts["CalDAVResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.contains("not accepted"), "wrong password: \(result.label)")
        XCTAssertFalse(app.buttons["CalDAVAdd"].isEnabled, "Add waits for a working connection")
        // The answer is not under the keyboard (Check Connection puts it away; a 375 pt phone, test run on c8e8742).
        XCTAssertFalse(app.keyboardCovers(result), "the keyboard covers the answer of Check Connection")
        XCTAssertTrue(result.isHittable, "the answer of Check Connection is not on the screen")
        shoot("caldav-check-refused")
        // Again with the right password. Cancel offers no "Save Password?" for the refused password (test run on
        // c8e8742: iOS put it over Settings, and it took the next tap).
        app.buttons["Cancel"].firstMatch.tap()
        sleep(2)
        shoot("caldav-after-cancel")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        type("caldav.test", into: "CalDAVServer", of: app)
        type("test", into: "CalDAVUser", of: app)
        type("Test Cloud", into: "CalDAVName", of: app)
        app.buttons["CalDAVCheck"].tap()
        let connected = app.staticTexts.matching(NSPredicate(format: "label == 'Connected.'")).firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 10), "the connection did not work")
        shoot("caldav-add-account")
        app.buttons["CalDAVAdd"].tap()

        // The account's page: its lists, into the Inbox after the preview.
        let row = app.buttons["SettingsAccount-Test Cloud"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the account is not listed")
        row.tap()
        let menu = app.buttons["ListTarget-Tasks"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "no list Tasks")
        XCTAssertTrue(app.buttons["ListTarget-Work"].exists)
        XCTAssertFalse(app.buttons["ListTarget-Events"].exists, "a calendar of appointments is no to-do list")
        menu.tap()
        app.buttons["Inbox"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no preview")
        let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(message.contains("1 task comes in as a to-do"), "preview: \(message)")
        alert.buttons["Sync"].tap()
        sleep(3)
        shoot("caldav-account-page")

        // The server's task is a to-do; ticked here, done there.
        app.goBack()
        app.goBack()
        app.openTab("Inbox")
        let todo = app.staticTexts["From CalDAV"].firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 15), "the task did not come in")
        todo.tap()
        let box = app.switches["To-do"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        app.buttons["Back"].firstMatch.tap()
        sleep(5)
        app.openSettings()
        app.buttons["SettingsArea-calendarsTodos"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From CalDAV [done] (tasks)'")).firstMatch
        XCTAssertTrue(app.reveal(done) || done.waitForExistence(timeout: 10), "the task is not done on the server")
    }

    /// An account without its password on this device (`-taskSyncFakeCalDAVNoPassword YES`, as one added on another
    /// device): Enter Password with a wrong one shows the problem above the keyboard's place, the right one syncs, and
    /// no "Save Password?" takes the next tap (test run on c8e8742).
    func testEnterPasswordOfAnAccountFromAnotherDevice() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-taskSyncFake", "YES", "-taskSyncFakeCalDAV", "YES",
                                "-taskSyncFakeCalDAVNoPassword", "YES"]
        app.launch()
        app.openSettings()
        app.buttons["SettingsArea-calendarsTodos"].firstMatch.tap()
        let row = app.buttons["SettingsAccount-Test Cloud"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the account is not listed")
        // Its calendars' row leads on to the account's page, where the password is entered.
        let calendarsRow = app.buttons["SettingsCalendars-Test Cloud"]
        XCTAssertTrue(calendarsRow.exists, "the account has no calendars row")
        calendarsRow.tap()
        let enterPassword = app.buttons["CalendarsEnterPassword"]
        XCTAssertTrue(enterPassword.waitForExistence(timeout: 10), "its calendars' page has no way to the password")
        app.goBack()
        row.tap()
        let field = app.secureTextFields["CalDAVEnterPassword"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no Enter Password")
        let save = app.buttons["Save Password"]

        // A secure field shows no text to check: typed, then judged by the answer (a key the simulator doubled is
        // typed again from an emptied field).
        func enter(_ password: String) {
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
            field.typeText(password)
            save.tap()
        }
        enter("nope")
        let problem = app.staticTexts["CalDAVPasswordProblem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "a wrong password shows no problem")
        XCTAssertFalse(app.keyboardCovers(problem), "the keyboard covers the problem")
        XCTAssertTrue(problem.isHittable, "the problem is not on the screen")
        shoot("caldav-enter-password-refused")

        for _ in 0..<3 where field.exists {
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
            field.typeText("test")
            save.tap()
            _ = field.waitForNonExistence(timeout: 10)
        }
        XCTAssertFalse(field.exists, "the right password was not taken")
        XCTAssertTrue(app.buttons["ListTarget-Tasks"].waitForExistence(timeout: 10), "the account's lists did not come")

        // Back to Today: the taps reach the app (no "Save Password?" over it).
        app.goBack()
        app.goBack()
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForNonExistence(timeout: 10), "Settings stayed: a tap did not reach the app")
        shoot("caldav-enter-password-done")
    }

    /// A CalDAV account's calendar on Today; its "Show" turned off, the appointment leaves Today.
    func testCalDAVCalendarOnTodayAndHidden() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-taskSyncFake", "YES", "-taskSyncFakeCalDAV", "YES",
                                "-taskSyncFakeCalDAVPassword", "test"]
        app.launch()
        app.openSettings()
        app.buttons["SettingsArea-calendarsTodos"].firstMatch.tap()
        let add = app.buttons["AddCalDAVAccount"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        type("caldav.test", into: "CalDAVServer", of: app)
        type("test", into: "CalDAVUser", of: app)
        app.buttons["CalDAVCheck"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Connected.'")).firstMatch.waitForExistence(timeout: 10))
        app.buttons["CalDAVAdd"].tap()
        sleep(3)
        app.openTab("Today")
        let standup = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'AppointmentRow' AND label CONTAINS 'CalDAV Standup'")).firstMatch
        XCTAssertTrue(standup.waitForExistence(timeout: 15), "the CalDAV appointment is not on Today")
        shoot("today-caldav")
        app.openSettings()
        // Its calendars are on its row under Calendars (the account itself is managed under To-do Lists).
        let area = app.buttons["SettingsArea-calendarsTodos"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 10), "no Calendars & To-dos area")
        area.tap()
        let calendars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'SettingsCalendars-'")).firstMatch
        XCTAssertTrue(calendars.waitForExistence(timeout: 10), "no calendars row for the CalDAV account")
        calendars.tap()
        let show = app.switches["Show Events"].firstMatch
        XCTAssertTrue(app.reveal(show), "no Show switch for the CalDAV calendar")
        shoot("caldav-calendars")
        show.tap()
        app.goBack()
        app.goBack()
        app.openTab("Today")
        XCTAssertTrue(standup.waitForNonExistence(timeout: 10), "a hidden calendar's appointment stays on Today")
    }
}
