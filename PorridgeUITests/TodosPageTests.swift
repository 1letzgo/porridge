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

    private func launch(_ prefix: String, count: Int = 10, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-quietNotifications", "YES",
                                "-seedTodos", prefix, "-seedTodoCount", "\(count)"] + extra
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
            // A row half under the tab bar takes no swipe: moved up a little first.
            for _ in 0..<3 where app.placeTabBar.exists && cell.frame.maxY > app.placeTabBar.frame.minY - 8 {
                let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -180)))
            }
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
        XCTAssertTrue(back.switches.matching(NSPredicate(format: "value BEGINSWITH 'Not Done'")).firstMatch.exists, "the to-do brought back is not open")
        assertNoOverlap(app, prefix)

        // The box ticks too, with the same toast, and the row leaves.
        back.switches["To-do"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Done: “\(ticked[3])”"].waitForExistence(timeout: 5), "the box offers no undo toast")
        waitUntilGone(app, ticked[3])

        // Back to the top first: `reveal` only scrolls down, and the first rows may be out of view by now.
        for _ in 0..<6 where !app.staticTexts["\(prefix) long overdue"].firstMatch.exists { app.swipeDown() }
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

    /// The swipe's "Due…" (owner, 2026-11-28): Tomorrow moves a to-do due today to the agenda's block Tomorrow, before
    /// the one due later, without a row left lying over another.
    func testSwipeDueTomorrowMovesTheTodoToTomorrow() throws {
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
            let cell = self.row(app, title), tomorrow = app.staticTexts["AgendaBlock-Tomorrow"].firstMatch
            return cell.exists && tomorrow.exists && cell.frame.minY > tomorrow.frame.minY
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 5)
        assertBetween(app, title, header: "AgendaBlock-Tomorrow", below: row(app, "\(prefix) upcoming"))
        // The day column says Tomorrow (the row's footer leaves it out; VoiceOver hears it from the block's head).
        assertNoOverlap(app, prefix)
        shoot("due-moved")
    }

    /// Dragging a to-do onto another block of the agenda (woday stage 5): a long press and a move lift the row, the
    /// empty days of the week stand as places, and letting go over another block gives the to-do that block's day (the
    /// empty days come in under the finger, so it is the block there then), with the undo toast. XCUITest's drag is
    /// touchy: should it fail on its own, run it once more.
    func testDraggingATodoOntoADaySetsItsDueDay() throws {
        let prefix = unique("DragDay")
        let app = launch(prefix, count: 0)
        let title = "\(prefix) today"
        let cell = row(app, title)
        XCTAssertTrue(app.reveal(cell), "\(title) missing")
        XCTAssertTrue(app.staticTexts["AgendaBlock-Today"].firstMatch.exists)
        let target = row(app, "\(prefix) upcoming")
        XCTAssertTrue(target.exists)
        let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 1.0)
        let moved = expectation(for: NSPredicate { _, _ in !app.staticTexts["AgendaBlock-Today"].firstMatch.exists }, evaluatedWith: nil)
        wait(for: [moved], timeout: 8)
        XCTAssertTrue(row(app, title).exists, "the to-do stays on the page, on its new day")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Due '")).firstMatch.waitForExistence(timeout: 3),
                      "no undo toast")
        shoot("drag-day")
    }

    /// Select › Due for two to-dos without a due day: both move to Tomorrow at once, with one undo toast.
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
            assertBetween(app, title, header: "AgendaBlock-Tomorrow", below: row(app, "\(prefix) upcoming"))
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

    /// The Logbook (owner, 2026-11-28): a to-do ticked done is there under Today; Mark as Not Done opens it again with
    /// the undo toast, it leaves the Logbook and is back on the To-dos page.
    func testLogbookShowsADoneTodoAndMarkAsNotDoneBringsItBack() throws {
        let prefix = unique("Log")
        let app = launch(prefix, count: 0)
        let title = "\(prefix) today"
        let cell = row(app, title)
        XCTAssertTrue(app.reveal(cell), "\(title) missing")
        cell.switches["To-do"].firstMatch.tap()
        waitUntilGone(app, title)

        let logbook = app.buttons["TodosLogbook"]
        XCTAssertTrue(logbook.waitForExistence(timeout: 5), "the To-dos page has no Logbook")
        logbook.tap()
        XCTAssertTrue(app.staticTexts["Logbook"].firstMatch.waitForExistence(timeout: 5), "the Logbook did not open")
        let done = row(app, title)
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the done to-do is not in the Logbook")
        XCTAssertTrue(done.switches.matching(NSPredicate(format: "value == 'Done'")).firstMatch.exists, "the to-do in the Logbook is not done")
        XCTAssertFalse(row(app, "\(prefix) upcoming").exists, "an open to-do is in the Logbook")
        shoot("logbook")

        done.press(forDuration: 1.2)
        let notDone = app.buttons["Mark as Not Done"].firstMatch
        XCTAssertTrue(notDone.waitForExistence(timeout: 5), "the long press has no Mark as Not Done")
        notDone.tap()
        XCTAssertTrue(app.staticTexts["Not done: “\(title)”"].waitForExistence(timeout: 5), "Mark as Not Done offers no undo toast")
        waitUntilGone(app, title)
        XCTAssertTrue(app.staticTexts["No Done To-dos"].waitForExistence(timeout: 5), "the empty Logbook says nothing")

        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.waitForExistence(timeout: 5), "back did not lead to the To-dos page")
        let back = row(app, title)
        XCTAssertTrue(app.reveal(back), "the to-do is not on the To-dos page again")
        XCTAssertTrue(back.switches.matching(NSPredicate(format: "value BEGINSWITH 'Not Done'")).firstMatch.exists, "the to-do is not open again")
        shoot("logbook-back")
    }

    /// Part T7 (owner, 2026-11-28): an open to-do with two subtasks, one ticked, has the ring around its box and
    /// VoiceOver hears "1 of 2 subtasks done"; a repeating to-do ticked moves on and its round stands in the Logbook
    /// under Today (no box there), found by the Logbook's search, and a tap opens the to-do.
    func testRingOfSubtasksAndARepeatingRoundInTheLogbook() throws {
        let prefix = unique("Round")
        let app = launch(prefix, count: 0, extra: ["-seedTodoRounds", prefix])
        let subtasks = row(app, "\(prefix) subtasks")
        XCTAssertTrue(app.reveal(subtasks), "the to-do with subtasks is missing")
        let box = subtasks.switches["To-do"].firstMatch
        XCTAssertEqual(box.value as? String, "Not Done, 1 of 2 subtasks done", "the box does not say how many subtasks are done")
        let plain = row(app, "\(prefix) today").switches["To-do"].firstMatch
        XCTAssertTrue(app.reveal(plain))
        XCTAssertEqual(plain.value as? String, "Not Done", "a to-do without subtasks has no ring")
        shoot("ring")

        let title = "\(prefix) repeating"
        let repeating = row(app, title)
        XCTAssertTrue(app.reveal(repeating), "the repeating to-do is missing")
        repeating.switches["To-do"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Done: “\(title)”"].waitForExistence(timeout: 5), "ticking offers no undo toast")

        app.buttons["TodosLogbook"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Logbook"].firstMatch.waitForExistence(timeout: 5), "the Logbook did not open")
        let round = app.descendants(matching: .any).matching(identifier: "LogbookRound").firstMatch
        XCTAssertTrue(round.waitForExistence(timeout: 5), "the round of the repeating to-do is not in the Logbook")
        XCTAssertTrue(round.label.contains(title) && round.label.contains("repeats"), "the round's row says \(round.label)")
        XCTAssertTrue(app.staticTexts["Today"].firstMatch.exists, "the round is not under Today")
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "label == 'To-do'")).count, 0, "a round has a box to change")
        shoot("logbook-round")

        // The Logbook's search: the round matches its title, nothing matches other words.
        let field = app.textFields["TodosSearchField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the Logbook has no search field")
        field.tap()
        field.typeText("nothing like it")
        XCTAssertTrue(app.staticTexts["No To-dos Found"].waitForExistence(timeout: 5), "the Logbook's search finds what it should not")
        app.buttons["Clear Text"].firstMatch.tap()
        XCTAssertTrue(round.waitForExistence(timeout: 5), "clearing the search does not bring the round back")
        if app.keyboards.firstMatch.exists { app.swipeDown() }

        // A tap opens the to-do, open again for its next round.
        round.tap()
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "label == 'To-do' AND value BEGINSWITH 'Not Done'")).firstMatch.waitForExistence(timeout: 5),
                      "a tap on the round does not open the open to-do")
        shoot("logbook-round-opened")
    }

    /// Priority (owner, 2026-11-28, "todo auch mit mehr Funktionen", part T4): the long press's Priority › High puts
    /// "!!!" before the row's title ("High priority" for VoiceOver); the bar's menu Group By › Priority shows the group
    /// "High" with it, and Group By › Due Date the usual groups again.
    func testPriorityFromTheLongPressAndGroupByPriority() throws {
        let prefix = unique("Prio")
        let app = launch(prefix, count: 0)
        let title = "\(prefix) today"
        let cell = row(app, title)
        XCTAssertTrue(app.reveal(cell), "\(title) missing")
        cell.press(forDuration: 1.2)
        let menu = app.buttons["Priority"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the long press has no Priority")
        menu.tap()
        let high = app.buttons["High"].firstMatch
        XCTAssertTrue(high.waitForExistence(timeout: 5), "Priority offers no High")
        high.tap()
        let marked = app.staticTexts.matching(NSPredicate(format: "label == %@", "High priority, \(title)")).firstMatch
        XCTAssertTrue(marked.waitForExistence(timeout: 5), "the row does not say High priority")
        XCTAssertTrue(marked.isHittable || app.reveal(marked), "the marked row is not shown")
        shoot("priority-row")

        let sort = app.buttons["TodosSort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5), "the To-dos page has no Group and Sort menu")
        sort.tap()
        let groupBy = app.buttons["Group By"].firstMatch
        XCTAssertTrue(groupBy.waitForExistence(timeout: 5), "the menu has no Group By")
        groupBy.tap()
        let byPriority = app.buttons["Priority"].firstMatch
        XCTAssertTrue(byPriority.waitForExistence(timeout: 5), "Group By offers no Priority")
        byPriority.tap()
        let head = app.staticTexts["High"].firstMatch
        XCTAssertTrue(head.waitForExistence(timeout: 5), "no group High")
        XCTAssertTrue(app.staticTexts["No Priority"].firstMatch.exists, "no group No Priority")
        XCTAssertFalse(app.staticTexts["Overdue"].exists, "still grouped by due date")
        XCTAssertGreaterThan(marked.frame.minY, head.frame.minY, "the to-do is not under High")
        XCTAssertLessThan(marked.frame.minY, app.staticTexts["No Priority"].firstMatch.frame.minY, "the to-do is not in High")
        shoot("priority-groups")

        // Back to the groups by due date.
        sort.tap()
        XCTAssertTrue(groupBy.waitForExistence(timeout: 5))
        groupBy.tap()
        let byDue = app.buttons["Due Date"].firstMatch
        XCTAssertTrue(byDue.waitForExistence(timeout: 5), "Group By offers no Due Date")
        byDue.tap()
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.waitForExistence(timeout: 5), "not grouped by due date again")
    }

    /// Make To-do (part T8): the menu over a note's line "Buy milk tomorrow" makes the to-do "Buy milk", due tomorrow,
    /// in Tomorrow of the To-dos page; the note shows a link to it in place of the line.
    func testMakeToDoFromALineOfANote() throws {
        let prefix = unique("MakeLine")
        let app = launch(prefix, count: 0)
        app.newNote(title: prefix)
        let editor = makeToDoFromALine(app)
        let shown = (editor.value as? String) ?? ""
        XCTAssertFalse(shown.contains("milk tomorrow"), "the line stayed: \(shown)")
        shoot("make-todo-note")
        // The keyboard away, so the tab bar shows.
        app.buttons["Done"].firstMatch.tap()
        app.openTodos()
        let todo = row(app, "Buy milk")
        XCTAssertTrue(todo.waitForExistence(timeout: 10), "the to-do is not on the To-dos page")
        let tomorrow = app.staticTexts["AgendaBlock-Tomorrow"].firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "no block Tomorrow")
        XCTAssertGreaterThan(todo.frame.minY, tomorrow.frame.minY, "Buy milk is not in Tomorrow")
        shoot("make-todo-page")
    }

    /// A new note's line "Buy milk tomorrow" made a to-do from the editor's menu (Make To-do), the toast "To-do made"
    /// shown. Returns the editor.
    @discardableResult
    private func makeToDoFromALine(_ app: XCUIApplication) -> XCUIElement {
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        app.typeText("Buy milk tomorrow")
        usleep(500_000)
        // A double tap on a word selects it and shows the menu; a word alone means its line.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 50, dy: 14)).doubleTap()
        let make = app.menuItems.matching(NSPredicate(format: "label == %@ OR identifier == %@", "Make To-do", "EditorMakeTodo")).firstMatch
        let alsoButton = app.buttons.matching(NSPredicate(format: "label == %@", "Make To-do")).firstMatch
        if !make.waitForExistence(timeout: 3), !alsoButton.exists {
            // The menu's next page.
            let page = app.buttons["Next Page"].firstMatch
            let forward = page.exists ? page : app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'forward' OR label CONTAINS[c] 'next' OR identifier CONTAINS[c] 'forward'")).firstMatch
            if forward.exists { forward.tap() }
        }
        shoot("make-todo-menu")
        let item = make.exists ? make : alsoButton
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Make To-do missing in the menu")
        item.tap()
        XCTAssertTrue(app.staticTexts["To-do made"].firstMatch.waitForExistence(timeout: 5) || app.buttons["Undo"].firstMatch.exists,
                      "no toast")
        return editor
    }

    /// Make To-do taken back with the toast's Undo, then Done and back to the Inbox: the lists that held the to-do for a
    /// moment (the To-dos page opened before, the Inbox) let it go without stopping the app (found by the full test run
    /// on a79f101, 2026-11-30: SwiftData stopped the app in the Inbox's row reading the to-do's bowls).
    func testUndoOfMakeToDoThenBackToTheList() throws {
        let prefix = unique("UndoLine")
        let app = launch(prefix, count: 0)
        app.openTab("Inbox")
        app.newNote(title: prefix)
        makeToDoFromALine(app)
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the toast has no Undo")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5), "the toast stayed")
        let shown = (app.bodyEditor.value as? String) ?? ""
        XCTAssertTrue(shown.contains("milk tomorrow"), "Undo did not bring the line back: \(shown)")
        let done = app.buttons["Done"].firstMatch
        if done.exists { done.tap() }
        app.goBack()
        XCTAssertEqual(app.state, .runningForeground, "the app stopped going back to the list")
        XCTAssertTrue(row(app, prefix).waitForExistence(timeout: 10), "the note is not in the Inbox")
        XCTAssertFalse(row(app, "Buy milk").exists, "the to-do taken back is in the Inbox")
        shoot("undo-make-todo-inbox")
        app.openTodos()
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.waitForExistence(timeout: 10), "the To-dos page did not open")
        XCTAssertFalse(row(app, "Buy milk").exists, "the to-do taken back is on the To-dos page")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Show (woday stage 4): Group and Sort › Show › the seed's bowl leaves only that bowl's to-dos on the page, with a
    /// chip above the list; the chip shows every bowl again.
    func testShowOnlyOneBowl() throws {
        let prefix = unique("Show")
        let app = launch(prefix, count: 0)
        let sort = app.buttons["TodosSort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5), "the To-dos page has no Group and Sort menu")
        sort.tap()
        let show = app.buttons["TodosShow"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "the menu has no Show")
        show.tap()
        XCTAssertTrue(app.buttons["All Bowls"].firstMatch.waitForExistence(timeout: 5), "Show offers no All Bowls")
        XCTAssertTrue(app.buttons["Inbox Only"].firstMatch.exists, "Show offers no Inbox Only")
        // The seed's bowl is not pinned: it is under "Bowl" (or "Other Bowl" when another bowl is pinned).
        var bowl = app.buttons[prefix].firstMatch
        if !bowl.exists {
            let more = app.buttons.matching(NSPredicate(format: "label == 'Bowl' OR label == 'Other Bowl'")).firstMatch
            XCTAssertTrue(more.exists, "Show offers no bowl")
            more.tap()
            bowl = app.buttons[prefix].firstMatch
        }
        XCTAssertTrue(bowl.waitForExistence(timeout: 5), "Show does not offer the bowl \(prefix)")
        bowl.tap()
        let chip = app.buttons["TodosShowChip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no chip for the bowl shown")
        XCTAssertTrue(row(app, "\(prefix) long overdue").waitForExistence(timeout: 5), "the bowl's to-do is not shown")
        XCTAssertFalse(row(app, "\(prefix) today").exists, "a to-do of the Inbox stays")
        shoot("show-one-bowl")
        chip.tap()
        XCTAssertTrue(row(app, "\(prefix) today").waitForExistence(timeout: 5), "the chip does not show every bowl again")
        XCTAssertFalse(chip.exists, "the chip stays")
    }
}
