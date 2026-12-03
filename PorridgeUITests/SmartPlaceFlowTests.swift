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
        let newFilter = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["NewSmartFilter", "SmartEmptyNewSmartFilter"])).firstMatch
        XCTAssertTrue(app.reveal(newFilter), "Smart offers no New Smart Filter")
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
        // The list's last row is named without dots (owner, 2026-12-03).
        let newRow = app.buttons["NewSmartFilter"]
        XCTAssertTrue(app.reveal(newRow), "Smart has no row New Smart Filter")
        XCTAssertTrue(newRow.label.hasPrefix("New Smart Filter"), "the row is not named New Smart Filter: \(newRow.label)")
        XCTAssertFalse(newRow.label.contains("…") || newRow.label.contains("..."), "the row still ends in dots: \(newRow.label)")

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
