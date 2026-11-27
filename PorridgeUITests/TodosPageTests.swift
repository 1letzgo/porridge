import XCTest

/// The To-dos tab: choosing several with the bar's Select works as in the Inbox. Pictures go to
/// /tmp/porridge-todos-shots (or `SHOTS_DIR`) when that folder exists.
final class TodosPageTests: XCTestCase {
    private lazy var folder = shotsFolder(default: "/tmp/porridge-todos-shots")

    override func setUp() {
        continueAfterFailure = false
    }

    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func launch(_ prefix: String, count: Int = 10) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-quietNotifications", "YES",
                                "-seedTodos", prefix, "-seedTodoCount", "\(count)"]
        app.launch()
        app.openTodos()
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.waitForExistence(timeout: 15), "the To-dos page did not open")
        return app
    }

    /// The rows of the list that show one of the seeded to-dos.
    private func rows(_ app: XCUIApplication, _ prefix: String) -> [XCUIElement] {
        app.cells.allElementsBoundByIndex.filter { $0.exists && $0.label.contains(prefix) }
    }

    /// No two rows on screen overlap (a row left behind by the swipe lay half over its neighbour).
    private func assertNoOverlap(_ app: XCUIApplication, _ prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let frames = rows(app, prefix).map(\.frame).filter { !$0.isEmpty }
        for (index, a) in frames.enumerated() {
            for b in frames[(index + 1)...] {
                let overlap = a.intersection(b)
                XCTAssertFalse(!overlap.isNull && overlap.height > 1 && overlap.width > 1,
                               "rows overlap: \(a) and \(b)", file: file, line: line)
            }
        }
    }

    func testSelectingSeveralTodosAndMarkingThemDone() throws {
        let prefix = unique("Pick")
        let app = launch(prefix, count: 6)
        let select = app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5), "To-dos has no Select")
        select.tap()
        XCTAssertTrue(app.staticTexts["SelectionCount"].waitForExistence(timeout: 5), "no selection header")
        XCTAssertTrue(app.buttons["SelectionMove"].exists, "no selection bar")
        XCTAssertFalse(app.placeTabBar.exists && app.placeTabBar.isHittable, "the tab bar still shows while selecting")
        // The groups stay while choosing.
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.exists, "the groups are gone while choosing")
        let picked = ["\(prefix) long overdue", "\(prefix) today", "\(prefix) task 1"]
        for title in picked {
            let row = app.staticTexts[title].firstMatch
            XCTAssertTrue(app.reveal(row), "\(title) missing")
            row.tap()
        }
        XCTAssertEqual(app.staticTexts["SelectionCount"].label, "3 Selected")
        // Choosing does not tick: the rows' boxes are not there while choosing.
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'")).count, 0,
                       "a tap while choosing ticked a to-do")
        sleep(1)
        shoot("select-three")
        app.buttons["SelectionDone"].tap()
        XCTAssertTrue(app.staticTexts["3 to-dos done"].waitForExistence(timeout: 5), "Mark as Done offers no Undo toast")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.placeTabBar.waitForExistence(timeout: 5) && app.placeTabBar.isHittable, "the tab bar did not come back")
        let header = app.staticTexts["Done Today"].firstMatch
        XCTAssertTrue(app.reveal(header), "no Done Today after marking them done")
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'")).count, 3,
                       "not the three chosen to-dos are done")
        assertNoOverlap(app, prefix)
    }
}

