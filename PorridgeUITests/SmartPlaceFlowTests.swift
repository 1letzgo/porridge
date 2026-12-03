import XCTest

/// Smart, the third tab where To-dos was (owner, 2026-12-02: "Statt To-dos eigenen Tab zu geben, entferne diese.
/// Stattdessen sollen die Smart Filters aus Buckets in eine eigene View 'Smart' wandern und den Platz einnehmen."): the
/// smart filters with their counts, New Smart Filter, a filter opened shows what fits; Bowls lists none of them.
/// Pictures go to `SHOTS_DIR` when that folder exists.
final class SmartPlaceFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func shoot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let folder = shotsFolder(default: "/tmp/porridge-smart-shots")
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    func testSmartListsTheFiltersOpensOneAndBowlsHasNone() {
        let prefix = unique("Smartie")
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTodos", prefix, "-seedTodoCount", "0"]
        app.launch()
        app.openSmart()
        XCTAssertTrue(app.headTitled("Smart"), "the head is not named Smart")
        // The filters are kept on the device (not in the store): there may be some from earlier runs.
        // New Smart Filter is a button of the page's bar (owner, 2026-12-03), also on the empty page, which has no button
        // of its own ("Leere Seite soll aussehen wie alle leeren Seiten").
        let newFilter = app.buttons["NewSmartFilter"].firstMatch
        if app.staticTexts["No Smart Filters"].waitForExistence(timeout: 3) {
            XCTAssertFalse(app.buttons["SmartEmptyNewSmartFilter"].exists, "the empty page still has a button of its own")
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'New Smart Filter'")).count > 1, "New Smart Filter twice on the empty page")
        }
        XCTAssertTrue(newFilter.waitForExistence(timeout: 10) && newFilter.isHittable, "Smart's bar has no New Smart Filter")
        XCTAssertEqual(newFilter.label, "New Smart Filter", "the bar's button is not named New Smart Filter")
        newFilter.tap()

        // A filter for the seeded to-dos' words.
        let name = app.textFields["SmartFilterName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the smart filter's sheet did not open")
        name.tap()
        name.typeText(prefix)
        let words = app.textFields["Words"].firstMatch
        words.tap()
        words.typeText(prefix)
        app.buttons["SaveSmartFilter"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "the sheet did not close")

        // A new filter opens on Smart's stack with what fits.
        XCTAssertTrue(app.staticTexts["\(prefix) long overdue"].firstMatch.waitForExistence(timeout: 10), "the new filter shows not what fits")
        // The sidebar first: an iPad of regular width has no TabSmart, whose isSelected would fail the test there.
        XCTAssertTrue(app.usesSidebar(timeout: 1) || app.tab("Smart").isSelected, "the filter did not open on Smart")
        shoot("smart-filter-opened", app)
        app.goBack()

        // Its row on Smart, with the count of the four to-dos; a tap opens it again.
        let row = app.descendants(matching: .any)["SmartFilter-\(prefix)"].firstMatch
        XCTAssertTrue(app.reveal(row), "the new filter is not on Smart")
        XCTAssertTrue(app.staticTexts["4"].exists, "the filter does not count four")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Smart Filters'")).firstMatch.exists,
                      "the list has no head Smart Filters")
        shoot("smart-with-filter", app)
        row.tap()
        XCTAssertTrue(app.staticTexts["\(prefix) long overdue"].firstMatch.waitForExistence(timeout: 10), "the filter does not open from its row")
        app.goBack()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "back did not return to Smart")
        // New Smart Filter is no row of the list any more but the bar's button above it (owner, 2026-12-03: "New smart
        // filter als Button oben in Navbar statt Listen Eintrag"), and not the round "+" (Add).
        let headButton = app.buttons.matching(identifier: "NewSmartFilter")
        XCTAssertEqual(headButton.count, 1, "New Smart Filter is there more than once")
        XCTAssertTrue(headButton.firstMatch.isHittable, "Smart's bar has no New Smart Filter")
        XCTAssertEqual(headButton.firstMatch.label, "New Smart Filter", "the button is not named New Smart Filter")
        XCTAssertLessThan(headButton.firstMatch.frame.maxY, row.frame.minY, "New Smart Filter is not above the list")
        XCTAssertFalse(app.cells.buttons["NewSmartFilter"].exists, "the list still has a row New Smart Filter")
        XCTAssertNotEqual(headButton.firstMatch.frame, app.buttons["PlaceAdd"].firstMatch.frame, "New Smart Filter is the Add button")

        // Bowls has no smart filters any more.
        app.openTab("Bowls")
        let back = app.buttons["Back"].firstMatch
        if back.exists, !app.buttons["BowlSort"].exists { back.tap() }
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 5), "Bowls did not open")
        XCTAssertTrue(app.reveal(app.buttons["BowlsArchive"]), "Bowls has no Archive row")
        XCTAssertFalse(app.descendants(matching: .any)["SmartFilter-\(prefix)"].exists, "Bowls still lists the smart filter")
        XCTAssertFalse(app.buttons["NewSmartFilter"].exists, "Bowls still has New Smart Filter")

        // Deleted again from Smart (the filters stay on the device between runs).
        app.openSmart()
        XCTAssertTrue(app.reveal(row))
        row.press(forDuration: 1.0)
        let delete = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the filter's menu has no Delete")
        delete.tap()
        let confirm = app.buttons["Delete Smart Filter"].firstMatch
        if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the filter was not deleted")
    }
}
