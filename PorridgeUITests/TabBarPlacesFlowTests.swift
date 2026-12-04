import XCTest

/// Owner, 2026-11-28: the round button right of the tab bar does what fits the place (`TabBarAction`): "+" on every
/// place (Smart too since 2026-12-02, when New To-do went with the To-dos tab), while choosing several it hides with the
/// whole bar (the selection bar takes its place). "+" in a bowl adds into it: `TabBarFlowTests.testPlusAddsIntoTheInboxOrTheOpenBowl`.
/// Today has "+" too, also during an appointment (owner, 2026-12-04; before, Record Meeting): `TabBarPlacesTests`.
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

    /// Smart, where To-dos was (owner, 2026-12-02), keeps "+" in its place: the Add sheet, whose To-do lands in the
    /// Inbox (there is no New To-do button any more).
    func testSmartShowsPlusAndItsTodoLandsInTheInbox() {
        let app = launchApp()
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "+ is not on screen")
        let plusFrame = plus.frame
        app.openSmart()
        XCTAssertTrue(waitHittable(plus), "+ is not on Recipes")
        XCTAssertFalse(app.buttons["PlaceNewTodo"].exists, "New To-do is still there")
        XCTAssertEqual(plus.frame.midX, plusFrame.midX, accuracy: 1, "+ moved on Recipes")
        app.create("To-do")
        XCTAssertTrue(app.waitForTitleField(), "To-do opened nothing")
        XCTAssertTrue(app.switches["To-do"].firstMatch.waitForExistence(timeout: 5), "To-do made a note, not a to-do")
        let title = unique("Recipes tab to-do")
        app.titleField.tap()
        app.titleField.typeText(title)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(waitHittable(plus), "back on Recipes + is gone")
        app.openTab("Inbox")
        XCTAssertTrue(app.reveal(app.staticTexts[title].firstMatch), "the new to-do is not in the Inbox")
    }

    /// A day typed at the end of a new to-do's title (owner, 2026-11-28, `TodoDateParser`): Return takes it out of the
    /// title as the due day with the toast "Due Tomorrow"; Undo puts the title back without a day. Another new to-do
    /// keeps its day and its short title. (Made with "+" now: New To-do went with the To-dos tab, 2026-12-02.)
    func testNewTodoTakesTheDayFromItsTitle() {
        let app = launchApp()
        app.openTab("Inbox")

        // Undo first.
        app.create("To-do")
        XCTAssertTrue(app.waitForTitleField(), "To-do opened nothing")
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
        app.create("To-do")
        XCTAssertTrue(app.waitForTitleField(), "To-do opened nothing")
        let title = unique("Call Dad")
        app.titleField.tap()
        app.titleField.typeText(title + " tomorrow\n")
        XCTAssertTrue(app.staticTexts["Due Tomorrow"].waitForExistence(timeout: 5), "no toast for the due day")
        let shortened = expectation(for: NSPredicate(format: "value == %@", title), evaluatedWith: app.titleField)
        wait(for: [shortened], timeout: 5)
        app.buttons["Back"].firstMatch.tap()

        XCTAssertTrue(app.reveal(app.cells.containing(.staticText, identifier: title).firstMatch), "the to-do is not in the Inbox under its short title")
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

    /// The chat on Search keeps "+" right of the tab bar (owner, 2026-12-01: one page); New Chat is the pill of its bar.
    func testTheChatKeepsPlusAndNewChatIsInTheBar() {
        let app = launchApp()
        app.openTab("Chat")
        XCTAssertTrue(waitHittable(app.buttons["PlaceAdd"]), "the chat's start has no +")
        XCTAssertFalse(app.buttons["PlaceNewChat"].exists, "the round button is New Chat")
        let question = unique("Tab bar chat")
        app.ask(question)
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 90), "question missing")
        XCTAssertTrue(waitHittable(app.buttons["PlaceAdd"], timeout: 15), "+ is gone in a conversation")
        let newChat = app.buttons["ChatNewChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 5), "no New Chat in the bar")
        newChat.tap()
        XCTAssertTrue(app.staticTexts["Try Asking"].waitForExistence(timeout: 5), "New Chat did not start an empty chat")
        XCTAssertTrue(waitHittable(app.buttons["PlaceAdd"]), "+ is gone at the new chat's start")
        XCTAssertTrue(app.chatPageShown(), "New Chat left the chat")
    }
}
