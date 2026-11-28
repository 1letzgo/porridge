import XCTest

/// Edit Summary works in place (owner, 2026-11-28): the summary's text turns into the editor in the Summary tab, no
/// sheet; Done keeps the change, Cancel drops it.
final class SummaryEditFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEditSummaryInPlaceDoneKeepsCancelDrops() throws {
        let title = unique("Edit")
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-myName", "Me", "-seedMeetingWithTasks", title]
        app.launch()

        // The summarized meeting, in its bowl.
        app.openTab("Bowls")
        let bowl = app.staticTexts[title].firstMatch
        XCTAssertTrue(app.reveal(bowl), "bowl of the meeting missing")
        bowl.tap()
        let row = app.staticTexts["3 suggested to-dos"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "meeting row missing")
        row.tap()
        let summaryText = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'The team planned the launch.'")).firstMatch
        XCTAssertTrue(summaryText.waitForExistence(timeout: 10), "the meeting does not show its summary")

        // Edit Summary: the editor in the tab, no sheet, the keyboard up.
        startEditing(app)
        typeIntoSummary(app, " Zebra")
        screenshot("summary-editing", app)
        let done = app.buttons["EditorDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "no Done over the keyboard")
        done.tap()
        XCTAssertTrue(app.buttons["SummaryDone"].waitForNonExistence(timeout: 5), "still editing after Done")
        let edited = shown(app, "Zebra").firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5), "the edited text is not in the Summary tab")
        XCTAssertTrue(app.buttons["Summary Options"].exists, "the summary's menu is not back")
        screenshot("summary-edited", app)

        // Cancel drops what was typed.
        startEditing(app)
        typeIntoSummary(app, " Walrus")
        app.buttons["SummaryCancel"].tap()
        XCTAssertTrue(app.buttons["SummaryDone"].waitForNonExistence(timeout: 5), "still editing after Cancel")
        XCTAssertTrue(shown(app, "Zebra").firstMatch.waitForExistence(timeout: 5),
                      "Cancel took the saved edit away")
        XCTAssertFalse(shown(app, "Walrus").firstMatch.exists,
                       "Cancel kept what was typed")
    }

    /// The cursor starts at the end of the summary, in its last task line: a word typed there shows in the summary or,
    /// as part of that task, in the Suggested To-dos card (a text field).
    private func shown(_ app: XCUIApplication, _ word: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", word, word))
    }

    private func startEditing(_ app: XCUIApplication) {
        let options = app.buttons["Summary Options"]
        XCTAssertTrue(options.waitForExistence(timeout: 5), "no Summary Options")
        options.tap()
        let edit = app.buttons["Edit Summary"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "no Edit Summary in the menu")
        edit.tap()
        XCTAssertTrue(app.buttons["SummaryDone"].waitForExistence(timeout: 5), "no Done in the bar while editing")
        XCTAssertTrue(app.buttons["SummaryCancel"].exists, "no Cancel in the bar while editing")
        // In place: the page's bar is still there, no sheet titled "Summary" came up.
        XCTAssertFalse(app.navigationBars["Summary"].exists, "Edit Summary opened a sheet")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "the page was covered")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard did not come with Edit Summary")
    }

    private func typeIntoSummary(_ app: XCUIApplication, _ text: String) {
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "no editor in the Summary tab")
        editor.typeText(text)
        // The editor hands its text over shortly after typing.
        usleep(600_000)
    }
}
