import XCTest

/// An appointment's briefing, prepared on its page with "Prepare Briefing" (as Summarize on a note), written by the
/// stand-in (`-chatStub YES`, `BriefingStub`): no model and no network.
final class AppointmentBriefingFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testPrepareBriefingOnTheAppointmentsPageShowsTheBriefing() throws {
        let app = XCUIApplication()
        // Today's clock at 13:00, before "Kickoff with Studio North" (14:00–15:00, `-seedAppointmentKinds`): an
        // appointment that has ended is folded on Today.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'13:00"
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedAppointmentKinds", "YES", "-chatStub", "YES",
                                "-todayNow", formatter.string(from: Date())]
        app.launch()
        app.openTab("Today")
        let kickoff = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Kickoff with Studio North'")).firstMatch
        XCTAssertTrue(kickoff.waitForExistence(timeout: 15), "no Kickoff with Studio North on Today")
        for _ in 0..<6 where !kickoff.isHittable { app.swipeUp(velocity: .slow) }
        // On the title, away from the row's buttons at its end.
        kickoff.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["AppointmentNewTodo"].firstMatch.waitForExistence(timeout: 5), "the appointment did not open")

        // The section's parts keep their own identifiers (the section's does not cover them).
        let prepare = app.buttons["AppointmentBriefingButton"].firstMatch
        XCTAssertTrue(app.reveal(prepare), "the appointment's page has no Prepare Briefing")
        XCTAssertEqual(prepare.label, "Prepare Briefing")
        prepare.tap()

        let text = app.descendants(matching: .any)["AppointmentBriefingText"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15), "no briefing after Prepare Briefing")
        XCTAssertTrue(text.label.contains("Kickoff with Studio North"), "the briefing is not the stand-in's: \(text.label)")
        XCTAssertTrue(app.buttons["BriefingOptions"].firstMatch.exists, "the briefing has no options")
        XCTAssertFalse(prepare.exists, "Prepare Briefing stayed beside the briefing")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "appointment-briefing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
