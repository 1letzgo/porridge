import XCTest

/// Owner, 2026-11-28: the round button right of the tab bar does what fits the place (`TabBarAction`): on To-dos New
/// To-do, on Search Chat, on the chat page with a conversation New Chat, while choosing several it hides with the
/// whole bar (the selection bar takes its place). "+" in a bowl adds into it: `TabBarFlowTests.testPlusAddsIntoTheInboxOrTheOpenBowl`.
/// Today's Record Meeting needs an appointment running now and is left to the unit tests (`TabBarPlacesTests`).
final class TabBarPlacesFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            usleep(200_000)
        }
        return false
    }

    func testTodosButtonMakesATodo() {
        let app = launchApp()
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "+ is not on screen")
        let plusFrame = plus.frame
        app.openTodos()
        let newTodo = app.buttons["PlaceNewTodo"]
        XCTAssertTrue(waitHittable(newTodo), "the round button is not New To-do on To-dos")
        XCTAssertEqual(newTodo.label, "New To-do")
        XCTAssertFalse(plus.exists, "+ still stands on To-dos")
        XCTAssertEqual(newTodo.frame.midX, plusFrame.midX, accuracy: 1, "New To-do is not where + was")
        XCTAssertEqual(newTodo.frame.width, plusFrame.width, accuracy: 1, "New To-do is not as big as +")
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "New To-do opened nothing")
        XCTAssertFalse(app.navigationBars["Add"].exists, "New To-do opened the Add sheet")
        XCTAssertTrue(app.switches["To-do"].firstMatch.waitForExistence(timeout: 5), "New To-do made a note, not a to-do")
        let title = unique("Tab bar to-do")
        app.titleField.tap()
        app.titleField.typeText(title)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(waitHittable(newTodo), "back on To-dos the button is not New To-do")
        XCTAssertTrue(app.reveal(app.staticTexts[title].firstMatch), "the new to-do is not on To-dos")
        // The Inbox keeps "+".
        app.openTab("Inbox")
        XCTAssertTrue(waitHittable(plus), "+ did not come back on the Inbox")
        XCTAssertFalse(newTodo.exists)
    }

    /// A day typed at the end of a new to-do's title (owner, 2026-11-28, `TodoDateParser`): Return takes it out of the
    /// title as the due day with the toast "Due Tomorrow"; Undo puts the title back without a day. Another new to-do
    /// keeps its day and stands under Upcoming.
    func testNewTodoTakesTheDayFromItsTitle() {
        let app = launchApp()
        app.openTodos()
        let newTodo = app.buttons["PlaceNewTodo"]
        XCTAssertTrue(waitHittable(newTodo), "the round button is not New To-do on To-dos")

        // Undo first.
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "New To-do opened nothing")
        let kept = unique("Call Mom")
        app.titleField.tap()
        app.titleField.typeText(kept + " tomorrow\n")
        XCTAssertTrue(app.staticTexts["Due Tomorrow"].waitForExistence(timeout: 5), "no toast for the due day")
        XCTAssertEqual(app.titleField.value as? String, kept, "the day stayed in the title")
        app.buttons["Undo"].firstMatch.tap()
        let typed = expectation(for: NSPredicate(format: "value == %@", kept + " tomorrow"), evaluatedWith: app.titleField)
        wait(for: [typed], timeout: 5)
        app.buttons["Back"].firstMatch.tap()

        // Then one that keeps its day.
        XCTAssertTrue(waitHittable(newTodo), "back on To-dos the button is not New To-do")
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "New To-do opened nothing")
        let title = unique("Call Dad")
        app.titleField.tap()
        app.titleField.typeText(title + " tomorrow\n")
        XCTAssertTrue(app.staticTexts["Due Tomorrow"].waitForExistence(timeout: 5), "no toast for the due day")
        let shortened = expectation(for: NSPredicate(format: "value == %@", title), evaluatedWith: app.titleField)
        wait(for: [shortened], timeout: 5)
        app.buttons["Back"].firstMatch.tap()

        let row = app.cells.containing(.staticText, identifier: title).firstMatch
        XCTAssertTrue(app.reveal(row), "the to-do is not on To-dos under its short title")
        // The agenda's block Tomorrow (woday stage 4; before, the section Upcoming).
        let tomorrow = app.staticTexts["AgendaBlock-Tomorrow"].firstMatch
        XCTAssertTrue(tomorrow.exists, "no block Tomorrow")
        XCTAssertGreaterThan(row.frame.minY, tomorrow.frame.minY, "the to-do is not under Tomorrow")
        // The undone one keeps its whole title and no day.
        XCTAssertTrue(app.reveal(app.staticTexts[kept + " tomorrow"].firstMatch), "the undone to-do lost its title")
    }

    func testChoosingSeveralHidesTheButton() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedInboxCount", "3"]
        app.launch()
        app.openTab("Inbox")
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(waitHittable(plus), "+ is not on the Inbox")
        let select = app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 10), "the Inbox has no Select")
        select.tap()
        XCTAssertTrue(app.buttons["SelectionMove"].waitForExistence(timeout: 5), "the selection bar did not come")
        XCTAssertTrue(plus.waitForNonExistence(timeout: 5), "+ stays while choosing several")
        XCTAssertFalse(app.placeTabBar.exists, "the tab bar stays under the selection bar")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(waitHittable(plus), "+ did not come back after choosing")
        XCTAssertFalse(app.buttons["SelectionMove"].exists)
    }

    /// Search shows "+" again (owner, 2026-12-01: "Auf Search dann auch wieder "+" Button zeigen"), in the same place
    /// as on the other tabs and doing the same: the Add sheet into the Inbox. With the keyboard up (something typed)
    /// it is covered as on every tab and comes back when the keyboard goes; the field stays clear of it.
    func testSearchShowsPlus() {
        let app = launchApp()
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "+ is not on screen")
        let plusFrame = plus.frame
        app.openTab("Search")
        XCTAssertTrue(waitHittable(plus), "+ is not on Search")
        XCTAssertFalse(app.buttons["PlaceOpenChat"].exists, "the round button is still Chat on Search")
        XCTAssertEqual(plus.label, "Add")
        XCTAssertEqual(plus.frame.midX, plusFrame.midX, accuracy: 1, "+ is not where it is on the other tabs")
        XCTAssertEqual(plus.frame.midY, plusFrame.midY, accuracy: 1, "+ is not where it is on the other tabs")
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Search has no field")
        XCTAssertFalse(field.frame.intersects(plus.frame), "+ covers the search field")
        // Typing: the keyboard covers the bar as on every tab, and "+" comes back when it goes.
        field.tap()
        field.typeText("kitchen")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard")
        XCTAssertTrue(app.dismissKeyboardByDragging(), "dragging the results down kept the keyboard")
        XCTAssertTrue(waitHittable(plus), "+ did not come back on Search after typing")
        XCTAssertEqual(field.value as? String, "kitchen", "the search text did not stay")
        // A tap: the Add sheet, as on the other tabs.
        plus.tap()
        XCTAssertTrue(app.navigationBars["Add"].waitForExistence(timeout: 5), "+ on Search did not open the Add sheet")
    }

    func testChatButtonStartsANewChat() {
        let app = launchApp()
        app.openTab("Chat")
        if app.buttons["ChatNewChat"].exists { app.buttons["ChatNewChat"].tap() }
        // At a new chat's start there is nothing to begin anew: "+".
        XCTAssertTrue(waitHittable(app.buttons["PlaceAdd"]), "the chat's start has no +")
        XCTAssertFalse(app.buttons["PlaceNewChat"].exists, "New Chat at a new chat's start")
        let field = app.textFields["ChatField"].exists ? app.textFields["ChatField"] : app.textViews["ChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no chat field")
        let question = unique("Tab bar chat")
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        field.typeText(question)
        app.tapSendWhenAboveTheKeyboard()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 90), "question missing")
        // Opened again from Recent Chats, without the keyboard over the bar.
        app.buttons["Back"].firstMatch.tap()
        let recent = app.buttons.matching(identifier: "RecentChat").firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 10), "no recent chat")
        recent.tap()
        let newChat = app.buttons["PlaceNewChat"]
        XCTAssertTrue(waitHittable(newChat, timeout: 15), "the round button is not New Chat in a conversation")
        XCTAssertEqual(newChat.label, "New Chat")
        newChat.tap()
        XCTAssertTrue(app.staticTexts["Ask Your Bowls"].waitForExistence(timeout: 5), "New Chat did not start an empty chat")
        XCTAssertTrue(waitHittable(app.buttons["PlaceAdd"]), "+ did not come back at the new chat's start")
        XCTAssertTrue(app.chatPageShown(), "New Chat left the chat page")
    }
}
