import XCTest

/// A bowl's To-dos (the chip "To-dos" on a bowl's page) as the agenda by due day (woday stage 4; until 2026-12-02 also
/// the To-dos tab, which went for Smart: owner, 2026-12-02), and Make To-do from a note's line. The To-dos page's own
/// tests (swiping several done, choosing several, Select › Due, the Logbook, Group and Sort, Show) went with it.
/// Pictures go to /tmp/porridge-todos-shots (or `SHOTS_DIR`) when that folder exists.
final class BowlTodosTests: XCTestCase {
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

    /// `-seedTodos <prefix>`: "<prefix> long overdue" in the bowl <prefix>, three more in the Inbox.
    private func launch(_ prefix: String, count: Int = 0) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-quietNotifications", "YES",
                                "-seedTodos", prefix, "-seedTodoCount", "\(count)"]
        app.launch()
        return app
    }

    /// The row of the list that shows the to-do `title`.
    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.cells.containing(.staticText, identifier: title).firstMatch
    }

    /// The bowl `name` opened from Bowls, its chip "To-dos" chosen.
    private func openBowlTodos(_ app: XCUIApplication, _ name: String) {
        app.openTab("Bowls")
        let back = app.buttons["Back"].firstMatch
        if back.exists, !app.buttons["BowlSort"].exists { back.tap() }
        let bowl = app.cells.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(app.reveal(bowl), "the bowl \(name) is not in Bowls")
        bowl.tap()
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'To-dos'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the bowl has no To-dos chip")
        chip.tap()
    }

    /// The bowl's To-dos stand under the agenda's heads: the seeded overdue to-do under "Overdue"; the swipe's Due…
    /// › Tomorrow moves it under "Tomorrow" (the head's identifier `AgendaBlock-<title>`).
    func testABowlsTodosAreTheAgendaAndDueTomorrowMovesARow() throws {
        let prefix = unique("BowlAgenda")
        let app = launch(prefix)
        openBowlTodos(app, prefix)
        let title = "\(prefix) long overdue"
        let cell = row(app, title)
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "\(title) is not in its bowl's To-dos")
        let overdue = app.staticTexts["AgendaBlock-Overdue"].firstMatch
        XCTAssertTrue(overdue.exists, "no head Overdue")
        XCTAssertGreaterThan(cell.frame.minY, overdue.frame.minY, "the to-do is not under Overdue")
        shoot("bowl-agenda")
        // Half a swipe to the right shows the actions: Mark as Done, Due…, Pin.
        let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let end = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let due = app.buttons["Due…"].firstMatch
        XCTAssertTrue(due.waitForExistence(timeout: 5), "the swipe has no Due…")
        due.tap()
        // The alert "Due Date" (owner, 2026-12-03: "Ja, beide umstellen").
        let tomorrow = app.alerts["Due Date"].buttons["Tomorrow"]
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "Due… offers no Tomorrow")
        tomorrow.tap()
        let moved = expectation(for: NSPredicate { _, _ in
            let cell = self.row(app, title), head = app.staticTexts["AgendaBlock-Tomorrow"].firstMatch
            return cell.exists && head.exists && cell.frame.minY > head.frame.minY
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 5)
        XCTAssertFalse(app.staticTexts["AgendaBlock-Overdue"].firstMatch.exists, "Overdue stays without a to-do")
        shoot("bowl-agenda-moved")
    }

    /// Make To-do (part T8): the menu over a note's line "Buy milk tomorrow" makes the to-do "Buy milk", due tomorrow,
    /// on Today paged to tomorrow; the note shows a link to it in place of the line.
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
        app.openTab("Today")
        app.showTodayDay(1)
        let todo = row(app, "Buy milk")
        XCTAssertTrue(todo.waitForExistence(timeout: 10), "the to-do is not on tomorrow's Today")
        shoot("make-todo-tomorrow")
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
        XCTAssertTrue(app.staticTexts["To-do made"].firstMatch.waitForExistence(timeout: 5) || app.toastUndo.exists,
                      "no toast")
        return editor
    }

    /// Make To-do taken back with the toast's Undo, then Done and back to the Inbox: the lists that held the to-do for a
    /// moment (the Inbox, Today) let it go without stopping the app (found by the full test run
    /// on a79f101, 2026-11-30: SwiftData stopped the app in the Inbox's row reading the to-do's bowls).
    func testUndoOfMakeToDoThenBackToTheList() throws {
        let prefix = unique("UndoLine")
        let app = launch(prefix, count: 0)
        app.openTab("Inbox")
        app.newNote(title: prefix)
        makeToDoFromALine(app)
        let undo = app.toastUndo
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
        app.openTab("Today")
        app.showTodayDay(1)
        XCTAssertFalse(row(app, "Buy milk").waitForExistence(timeout: 3), "the to-do taken back is on tomorrow's Today")
        XCTAssertEqual(app.state, .runningForeground)
    }
}
