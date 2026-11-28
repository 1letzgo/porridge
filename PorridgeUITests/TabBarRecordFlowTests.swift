import XCTest

/// Owner, 2026-11-28: the round button right of the tab bar does different things in different places; on a note being
/// edited it is the record button (`TabBarAction`, `PlaceRecord`), back on the list it is "+" (`PlaceAdd`) again. The
/// test does not press Record: the simulator would ask for the microphone.
final class TabBarRecordFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The page slides in and the symbol changes softly: the button can be there before it can be pressed.
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            usleep(200_000)
        }
        return false
    }

    func testPlusBecomesRecordOnANoteAndPlusAgainOnTheList() {
        let app = launchApp()
        let plus = app.buttons["PlaceAdd"], record = app.buttons["PlaceRecord"]
        XCTAssertTrue(plus.waitForExistence(timeout: 30) && plus.isHittable, "+ is not on screen")
        let plusFrame = plus.frame

        let title = unique("Record")
        app.newNote(title: title)
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        editor.typeText("A few words to keep the note")
        // With the keyboard up the editor bar has the mic; the keyboard covers the tab bar.
        XCTAssertTrue(app.buttons["Dictate"].waitForExistence(timeout: 5), "the editor bar has no mic")
        let done = app.buttons["EditorDone"]
        for _ in 0..<3 where done.exists {
            done.tap()
            if done.waitForNonExistence(timeout: 3) { break }
        }

        XCTAssertTrue(waitHittable(record), "the round button is not Record on the note")
        XCTAssertEqual(record.label, "Record")
        XCTAssertFalse(plus.exists, "+ still stands beside Record")
        XCTAssertEqual(record.frame.midX, plusFrame.midX, accuracy: 1, "Record is not where + was")
        XCTAssertEqual(record.frame.midY, plusFrame.midY, accuracy: 1, "Record is not where + was")
        XCTAssertEqual(record.frame.width, plusFrame.width, accuracy: 1, "Record is not as big as +")
        screenshot("note-record", app)

        app.goBack()
        XCTAssertTrue(waitHittable(plus), "+ did not come back on the list")
        XCTAssertEqual(plus.label, "Add")
        XCTAssertFalse(record.exists, "Record stayed on the list")

        // A note opened again from its list is being edited too.
        app.openTab("Inbox")
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(app.reveal(row), "the note is not in the Inbox")
        row.tap()
        // It opens without the keyboard (owner, 2026-11-28): Record is there at once.
        XCTAssertTrue(app.titleField.waitForExistence(timeout: 10), "the note did not open")
        XCTAssertTrue(waitHittable(record), "an opened note has no Record")
        app.goBack()
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "+ did not come back on the Inbox")
    }

    /// Owner, 2026-11-28: a note never takes the focus by itself. A new note from "+" and one opened again show no
    /// keyboard and Record at once; a tap far under the empty note's placeholder starts typing in its text.
    func testNewAndReopenedNotesOpenWithoutKeyboard() {
        let app = launchApp()
        let record = app.buttons["PlaceRecord"], keyboard = app.keyboards.firstMatch
        app.create("Note")
        XCTAssertTrue(app.waitForTitleField(), "the note did not open")
        XCTAssertTrue(waitHittable(record), "a new note has no Record at once")
        // The focus had come 150 ms after the page; a while later there is still none.
        XCTAssertFalse(keyboard.waitForExistence(timeout: 2), "a new note brought up the keyboard")
        XCTAssertTrue(record.isHittable, "Record is covered on a new note")
        screenshot("new-note-no-keyboard", app)

        // The free page under the placeholder is the text view: a tap there types into the text.
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "editor missing")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "a tap under the placeholder brought no keyboard")
        XCTAssertTrue(app.buttons["EditorDone"].waitForExistence(timeout: 5), "the tap did not go into the text")
        editor.typeText("Words under the placeholder")
        XCTAssertTrue((editor.value as? String ?? "").contains("Words under the placeholder"), "the text did not take the typing")
        let title = unique("NoKeyboard")
        app.titleField.tap()
        app.titleField.typeText(title)
        app.goBack()

        app.openTab("Inbox")
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(app.reveal(row), "the note is not in the Inbox")
        row.tap()
        XCTAssertTrue(app.waitForTitleField(), "the note did not open again")
        XCTAssertTrue(waitHittable(record), "a reopened note has no Record at once")
        XCTAssertFalse(keyboard.waitForExistence(timeout: 2), "a reopened note brought up the keyboard")
        XCTAssertTrue(record.isHittable, "Record is covered on a reopened note")
        screenshot("reopened-note-no-keyboard", app)
    }
}
