import XCTest

/// Questions before an action are centered alerts, never dialogs anchored to their button (owner, 2026-12-03: "Wir
/// wollen alle popups immer als Warning"; DESIGN.md › Controls). Seeded appointments live in memory only.
final class ConfirmationAlertFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
    }

    /// Writes a picture into `SHOTS_DIR` when it is set, and keeps it with the result.
    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let folder = shotsFolder(default: "/nonexistent")
        if FileManager.default.fileExists(atPath: folder.path) {
            try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }

    /// "Edit Appointment" › "Delete Appointment": "Delete This Appointment?" as an alert with Cancel; Cancel keeps the
    /// form, Delete Appointment deletes it and closes the form.
    func testDeleteAppointmentInTheEditFormAsksInAnAlert() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedAppointmentKinds", "YES"]
        app.launch()
        app.openTab("Today")
        let kickoff = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Kickoff with Studio North'")).firstMatch
        XCTAssertTrue(kickoff.waitForExistence(timeout: 15), "no Kickoff with Studio North on Today")
        for _ in 0..<6 where !kickoff.isHittable { app.swipeUp(velocity: .slow) }
        kickoff.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let edit = app.buttons["AppointmentEdit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the appointment's page has no Edit Appointment")
        XCTAssertTrue(app.revealAndTap(edit), "Edit Appointment could not be tapped")

        let delete = app.buttons["AppointmentEditDelete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the form has no Delete Appointment")
        for _ in 0..<6 where !delete.isHittable { app.swipeUp(velocity: .slow) }
        delete.tap()

        let alert = app.alerts["Delete This Appointment?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Delete This Appointment? is no alert")
        XCTAssertTrue(alert.staticTexts["It is deleted from your calendar. The entries linked to it stay."].exists, "the alert lost its message")
        XCTAssertTrue(alert.buttons["Delete Appointment"].exists, "the alert has no Delete Appointment")
        XCTAssertTrue(alert.buttons["Cancel"].exists, "the alert has no Cancel")
        XCTAssertEqual(app.popovers.count, 0, "a popover is up beside the alert")
        shot(app, "alert-delete-appointment")

        XCUIDevice.shared.appearance = .dark
        sleep(1)
        shot(app, "alert-delete-appointment-dark")
        XCUIDevice.shared.appearance = .light

        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Cancel did not close the alert")
        XCTAssertTrue(app.buttons["AppointmentEditSave"].exists, "Cancel closed the form")

        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete Appointment"].tap()
        XCTAssertTrue(app.buttons["AppointmentEditSave"].waitForNonExistence(timeout: 5), "the form stayed after deleting")
    }

    /// A question with several answers: "2 possible to-dos" under a note asks in an alert with its three answers and
    /// Cancel; "Not To-dos" takes the bar away.
    func testPossibleTodosAskInAnAlertWithSeveralAnswers() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES"]
        app.launch()
        app.newNote(title: unique("Tasks"))
        let body = app.bodyEditor
        XCTAssertTrue(body.waitForExistence(timeout: 5), "no text view")
        body.tap()
        body.typeText("TODO: call Anna about the offer\nTODO: book the ferry for March\n")
        // The editor bar's Done ends typing and hands the text to the note.
        let done = app.buttons["EditorDone"].firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() }
        XCTAssertTrue(app.waitForKeyboardGone(), "the keyboard stayed")

        // The bar sits under the editor's tall page, looked at once typing rests (`TaskDetection.debounce`).
        sleep(2)
        let bar = app.buttons["TaskDetectionBar"].firstMatch
        XCTAssertTrue(app.reveal(bar), "no possible to-dos under the note")
        let title = bar.label
        bar.tap()
        let alert = app.alerts[title]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "\(title) is no alert")
        for button in ["Make To-do with 2 Subtasks", "Add as Subtasks", "Not To-dos", "Cancel"] {
            XCTAssertTrue(alert.buttons[button].exists, "the alert has no \(button)")
        }
        shot(app, "alert-possible-todos")
        alert.buttons["Not To-dos"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "Not To-dos left the bar")
    }

    /// A question over a list: Recently Deleted's "Delete All" asks in an alert.
    func testDeleteAllInRecentlyDeletedAsksInAnAlert() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES"]
        app.launch()
        let name = unique("Gone")
        app.newNote(title: name)
        app.goBack()
        app.openTab("Inbox")
        let row = app.staticTexts[name]
        XCTAssertTrue(app.reveal(row), "the new note is not in the Inbox")
        row.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()

        app.openTab("Bowls")
        app.openRecentlyDeleted()
        let all = app.buttons["TrashDeleteAll"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), "no Delete All in Recently Deleted")
        all.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Delete All is no alert")
        XCTAssertTrue(alert.buttons["Cancel"].exists, "the alert has no Cancel")
        shot(app, "alert-list-delete-all")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    /// A choice list too (owner, 2026-12-03: "Ja, beide umstellen"): the swipe's "Due…" on a to-do of a bowl asks
    /// "Due Date" in an alert with the to-do's title, the four days, Pick Date…, Clear Due Date and Cancel; Cancel
    /// keeps the day, Tomorrow moves the row under "Tomorrow".
    func testDueDateOfTheSwipeIsAnAlert() throws {
        let prefix = unique("DueAlert")
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-quietNotifications", "YES", "-seedTodos", prefix, "-seedTodoCount", "0"]
        app.launch()
        app.openTab("Bowls")
        let bowl = app.cells.containing(.staticText, identifier: prefix).firstMatch
        XCTAssertTrue(app.reveal(bowl), "the bowl \(prefix) is not in Bowls")
        bowl.tap()
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'To-dos'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the bowl has no To-dos chip")
        chip.tap()
        let title = "\(prefix) long overdue"
        let cell = app.cells.containing(.staticText, identifier: title).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "\(title) is not in its bowl's To-dos")

        let alert = app.alerts["Due Date"]
        func openDue() {
            let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            let end = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            let due = app.buttons["Due…"].firstMatch
            XCTAssertTrue(due.waitForExistence(timeout: 5), "the swipe has no Due…")
            due.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 5), "Due Date is no alert")
        }
        openDue()
        XCTAssertTrue(alert.staticTexts[title].exists, "the alert does not name the to-do")
        for button in ["Today", "Tomorrow", "This Weekend", "Next Week", "Pick Date…", "Clear Due Date", "Cancel"] {
            XCTAssertTrue(alert.buttons[button].exists, "the alert has no \(button)")
        }
        XCTAssertEqual(app.popovers.count, 0, "a popover is up beside the alert")
        XCTAssertEqual(app.sheets.count, 0, "an action sheet is up beside the alert")
        shot(app, "alert2-due-date")

        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Cancel did not close the alert")
        XCTAssertTrue(app.staticTexts["AgendaBlock-Overdue"].firstMatch.exists, "Cancel changed the due day")

        openDue()
        alert.buttons["Tomorrow"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Tomorrow did not close the alert")
        let moved = expectation(for: NSPredicate { _, _ in
            let cell = app.cells.containing(.staticText, identifier: title).firstMatch
            let head = app.staticTexts["AgendaBlock-Tomorrow"].firstMatch
            return cell.exists && head.exists && cell.frame.minY > head.frame.minY
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 5)

        // Pick Date… still opens the calendar sheet after the alert.
        openDue()
        alert.buttons["Pick Date…"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "Pick Date… did not close the alert")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5), "Pick Date… opened no calendar")
    }
}
