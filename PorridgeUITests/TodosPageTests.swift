import XCTest

/// The To-dos tab shows only open to-dos (owner, 2026-11-27): several to-dos ticked one after the other with a full
/// swipe leave the page without a row left lying over another, with the undo toast, and stay done in their bowl or the
/// Inbox; choosing several with the bar's Select works as in the Inbox. Pictures go to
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

    /// The row of the list that shows the to-do `title`.
    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.cells.containing(.staticText, identifier: title).firstMatch
    }

    /// Waits until the to-do `title` has no row on the page any more.
    private func waitUntilGone(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row(app, title))
        wait(for: [gone], timeout: 5)
    }

    func testSwipingSeveralTodosDoneInARowLeavesThePageWithUndo() throws {
        let prefix = unique("Swipe")
        let app = launch(prefix)
        let ticked = (1...4).map { "\(prefix) task \($0)" }
        for (index, title) in ticked.enumerated() {
            let cell = row(app, title)
            XCTAssertTrue(app.reveal(cell), "\(title) missing")
            // A full swipe to the right ticks it (the first action of the leading swipe).
            let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
            let end = cell.coordinate(withNormalizedOffset: CGVector(dx: 1.0, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            shoot("swipe-\(index + 1)")
            // It leaves the page with the undo toast; the rows below move up without lying over another.
            XCTAssertTrue(app.staticTexts["Done: “\(title)”"].waitForExistence(timeout: 5), "swiping \(title) done offers no undo toast")
            waitUntilGone(app, title)
            assertNoOverlap(app, prefix)
        }
        shoot("swipe-after")

        // None of them is on the page any more, no section of done ones either, and no other to-do was ticked.
        XCTAssertFalse(app.staticTexts["Done Today"].exists, "the To-dos page still has Done Today")
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'")).count, 0,
                       "a done to-do is still shown on the To-dos page")
        // Undo (the toast of the last tick) brings the last one back, open.
        XCTAssertTrue(app.buttons["Undo"].exists, "the last tick's undo toast is gone")
        app.buttons["Undo"].tap()
        let back = row(app, ticked[3])
        XCTAssertTrue(back.waitForExistence(timeout: 5) && app.reveal(back), "Undo did not bring the to-do back")
        XCTAssertTrue(back.switches.matching(NSPredicate(format: "value == 'Not Done'")).firstMatch.exists, "the to-do brought back is not open")
        assertNoOverlap(app, prefix)

        // The box ticks too, with the same toast, and the row leaves.
        back.switches["To-do"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Done: “\(ticked[3])”"].waitForExistence(timeout: 5), "the box offers no undo toast")
        waitUntilGone(app, ticked[3])

        for name in ["long overdue", "today", "upcoming", "no date", "task 5"] {
            XCTAssertTrue(app.reveal(app.staticTexts["\(prefix) \(name)"].firstMatch), "\(name) left the page without being ticked")
        }

        // Done, they stay where they are: "task 1" in its bowl, "task 2" in the Inbox, both ticked.
        app.openTab("Bowls")
        let bowl = app.staticTexts[prefix].firstMatch
        XCTAssertTrue(app.reveal(bowl), "the seeded bowl is missing")
        bowl.tap()
        let inBowl = row(app, ticked[0])
        XCTAssertTrue(inBowl.waitForExistence(timeout: 5) && app.reveal(inBowl), "the done to-do is gone from its bowl")
        XCTAssertTrue(inBowl.switches.matching(NSPredicate(format: "value == 'Done'")).firstMatch.exists, "the to-do in its bowl is not done")
        shoot("done-in-bowl")
        app.openTab("Inbox")
        let inInbox = row(app, ticked[1])
        XCTAssertTrue(inInbox.waitForExistence(timeout: 5) && app.reveal(inInbox), "the done to-do is gone from the Inbox")
        XCTAssertTrue(inInbox.switches.matching(NSPredicate(format: "value == 'Done'")).firstMatch.exists, "the to-do in the Inbox is not done")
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
        // The three leave the page.
        for title in picked { waitUntilGone(app, title) }
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.placeTabBar.waitForExistence(timeout: 5) && app.placeTabBar.isHittable, "the tab bar did not come back")
        XCTAssertFalse(app.staticTexts["Done Today"].exists, "the To-dos page still has Done Today")
        XCTAssertFalse(app.staticTexts["Overdue"].exists, "Overdue stays without its only to-do")
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'")).count, 0,
                       "done to-dos are still on the page")
        assertNoOverlap(app, prefix)

        // Undo brings all three back.
        if app.buttons["Undo"].exists {
            app.buttons["Undo"].tap()
            XCTAssertTrue(app.staticTexts["\(prefix) long overdue"].waitForExistence(timeout: 5), "Undo did not bring the to-dos back")
        }
    }

    /// With only done to-dos the page is empty ("Nothing to Do") and Select is off.
    func testOnlyDoneTodosShowTheEmptyPage() throws {
        let prefix = unique("Empty")
        let app = launch(prefix, count: 0)
        let select = app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5), "To-dos has no Select")
        select.tap()
        XCTAssertTrue(app.staticTexts["SelectionCount"].waitForExistence(timeout: 5), "no selection header")
        let all = app.buttons["Select All"].firstMatch
        if all.exists { all.tap() } else {
            for name in ["long overdue", "today", "upcoming", "no date"] {
                let row = app.staticTexts["\(prefix) \(name)"].firstMatch
                XCTAssertTrue(app.reveal(row), "\(name) missing")
                row.tap()
            }
        }
        app.buttons["SelectionDone"].tap()
        XCTAssertTrue(app.staticTexts["4 to-dos done"].waitForExistence(timeout: 5), "Mark as Done offers no Undo toast")
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["Nothing to Do"].waitForExistence(timeout: 5), "no empty page with only done to-dos")
        XCTAssertFalse(app.buttons["Select"].isEnabled, "Select is on without open to-dos")
        shoot("only-done-empty")
    }

    /// The row `title` stands under the header `header` and above `below` (a row title or a header).
    private func assertBetween(_ app: XCUIApplication, _ title: String, header: String, below: XCUIElement,
                               file: StaticString = #filePath, line: UInt = #line) {
        let cell = row(app, title)
        XCTAssertTrue(app.reveal(cell), "\(title) missing", file: file, line: line)
        let head = app.staticTexts[header].firstMatch
        XCTAssertTrue(head.exists, "no \(header) section", file: file, line: line)
        XCTAssertGreaterThan(cell.frame.minY, head.frame.minY, "\(title) is not under \(header)", file: file, line: line)
        if below.exists {
            XCTAssertLessThan(cell.frame.minY, below.frame.minY, "\(title) is not in \(header)", file: file, line: line)
        }
    }

    /// The swipe's "Due…" (owner, 2026-11-28): Tomorrow moves a to-do due today to Upcoming, before the one due later,
    /// without a row left lying over another.
    func testSwipeDueTomorrowMovesTheTodoToUpcoming() throws {
        let prefix = unique("DueSwipe")
        let app = launch(prefix, count: 2)
        let title = "\(prefix) today"
        let cell = row(app, title)
        XCTAssertTrue(app.reveal(cell), "\(title) missing")
        // Half a swipe to the right shows the actions: Mark as Done, Due…, Pin.
        let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let end = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let due = app.buttons["Due…"].firstMatch
        XCTAssertTrue(due.waitForExistence(timeout: 5), "the swipe has no Due…")
        shoot("due-swipe")
        due.tap()
        let tomorrow = app.buttons["Tomorrow"].firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "Due… offers no Tomorrow")
        for choice in ["Today", "This Weekend", "Next Week", "Pick Date…"] {
            XCTAssertTrue(app.buttons[choice].firstMatch.exists, "Due… offers no \(choice)")
        }
        shoot("due-dialog")
        tomorrow.tap()
        let moved = expectation(for: NSPredicate { _, _ in
            let cell = self.row(app, title), upcoming = app.staticTexts["Upcoming"].firstMatch
            return cell.exists && upcoming.exists && cell.frame.minY > upcoming.frame.minY
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 5)
        assertBetween(app, title, header: "Upcoming", below: row(app, "\(prefix) upcoming"))
        XCTAssertTrue(row(app, title).staticTexts["Tomorrow"].firstMatch.exists || row(app, title).label.contains("Tomorrow"),
                      "the row does not say Tomorrow")
        assertNoOverlap(app, prefix)
        shoot("due-moved")
    }

    /// Select › Due for two to-dos without a due day: both move to Upcoming at once, with one undo toast.
    func testSelectingTwoTodosAndSettingTheirDueDay() throws {
        let prefix = unique("DuePick")
        let app = launch(prefix, count: 2)
        let select = app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5), "To-dos has no Select")
        select.tap()
        XCTAssertTrue(app.buttons["SelectionDue"].waitForExistence(timeout: 5), "the selection bar has no Due")
        let picked = ["\(prefix) no date", "\(prefix) task 1"]
        for title in picked {
            let text = app.staticTexts[title].firstMatch
            XCTAssertTrue(app.reveal(text), "\(title) missing")
            text.tap()
        }
        XCTAssertEqual(app.staticTexts["SelectionCount"].label, "2 Selected")
        app.buttons["SelectionDue"].tap()
        let tomorrow = app.buttons["Tomorrow"].firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "Due offers no Tomorrow")
        XCTAssertTrue(app.buttons["This Weekend"].firstMatch.exists, "Due offers no This Weekend")
        shoot("due-select-menu")
        tomorrow.tap()
        XCTAssertTrue(app.staticTexts["Due date set for 2 to-dos"].waitForExistence(timeout: 5), "Due offers no undo toast")
        app.buttons["Done"].firstMatch.tap()
        for title in picked {
            assertBetween(app, title, header: "Upcoming", below: row(app, "\(prefix) upcoming"))
        }
        assertNoOverlap(app, prefix)
        shoot("due-select-after")
        // Undo puts them back without a due day.
        if app.buttons["Undo"].exists {
            app.buttons["Undo"].tap()
            let back = expectation(for: NSPredicate { _, _ in
                let cell = self.row(app, picked[0]), none = app.staticTexts["No Due Date"].firstMatch
                return cell.exists && none.exists && cell.frame.minY > none.frame.minY
            }, evaluatedWith: nil)
            wait(for: [back], timeout: 5)
        }
    }
}
