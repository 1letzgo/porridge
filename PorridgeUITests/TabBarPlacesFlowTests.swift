import XCTest

/// Owner, 2026-11-28: the round button right of the tab bar does what fits the place (`TabBarAction`): on To-dos New
/// To-do, on the chat page with a conversation New Chat, while choosing several it hides with the whole bar (the
/// selection bar takes its place). "+" in a bowl adds into it: `TabBarFlowTests.testPlusAddsIntoTheInboxOrTheOpenBowl`.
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
