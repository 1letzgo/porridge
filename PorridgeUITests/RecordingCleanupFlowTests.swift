import XCTest

/// The question about the recordings from before ("Delete Old Recordings?", `RecordingCleanup`) waits while a sheet is
/// open and comes up in the same session once it is closed (test session, 2026-12-03: after a sheet it never came).
/// Test data only (`-emptyStore`, `-seedOldRecording`, `-askRecordingCleanup`). The picture goes to `SHOTS_DIR` when
/// that folder exists.
final class RecordingCleanupFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedOldRecording", "YES", "-askRecordingCleanup", "YES", "-recordingCleanupDelay", "25",
                                "-keepAudio", "NO", "-recordingCleanupAsked", "NO", "-recordingCleanupDone", "NO"]
        app.launch()
        return app
    }

    /// Settings open when the question is due: it comes there or, at the latest, once Settings is left.
    func testQuestionComesWithSettingsOpen() {
        let app = launch()
        app.openSettings()
        XCTAssertTrue(app.buttons["SettingsArea-general"].firstMatch.waitForExistence(timeout: 10) || app.navigationBars["Settings"].exists,
                      "Settings did not open")
        let question = app.alerts["Delete Old Recordings?"]
        if !question.waitForExistence(timeout: 40) {
            app.goBack()
            XCTAssertTrue(question.waitForExistence(timeout: 15), "the question did not come after Settings")
        }
        question.buttons["Not Now"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5), "Not Now did not close the question")
    }

    func testQuestionWaitsForTheSheetAndComesAfterIt() {
        let app = launch()
        // A sheet before the question is due (25 s after launch here).
        app.openSmart()
        let newFilter = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["NewSmartFilter", "SmartEmptyNewSmartFilter"])).firstMatch
        XCTAssertTrue(app.reveal(newFilter), "Smart offers no New Smart Filter")
        newFilter.tap()
        XCTAssertTrue(app.textFields["SmartFilterName"].waitForExistence(timeout: 10), "the smart filter's sheet did not open")

        let question = app.alerts["Delete Old Recordings?"]
        XCTAssertFalse(question.waitForExistence(timeout: 30), "the question came over the sheet")
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.textFields["SmartFilterName"].waitForNonExistence(timeout: 5), "the sheet did not close")

        XCTAssertTrue(question.waitForExistence(timeout: 15), "the question did not come once the sheet was closed")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "audio4-question-after-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        let folder = shotsFolder(default: "/tmp/porridge-audio-shots")
        if FileManager.default.fileExists(atPath: folder.path) {
            try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("audio4-question-after-sheet.png"))
        }
        question.buttons["Not Now"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5), "Not Now did not close the question")
    }
}
