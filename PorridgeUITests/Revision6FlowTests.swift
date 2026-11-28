import XCTest

/// Owner revision 6, as changed by owner revisions 10 and 13 and the owner revision of 2026-11-27: the Bowls tab
/// without a switch (To-dos is a tab of its own), the trash pill and the Archive row, and the chat page (pushed onto
/// Search's stack from its chat button) without a list pill in the bar.
final class Revision6FlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-chatStub", "YES"] + extra
        app.launch()
        return app
    }

    private var deletedPredicate: NSPredicate {
        NSPredicate(format: "label BEGINSWITH 'Notes are deleted after' OR label == 'Nothing Deleted'")
    }

    /// Owner revision 13: Bowls has no switch (the open to-dos are the To-dos tab); the trash pill in the
    /// bar opens Recently Deleted as a page with Delete All (when something is there); the Archive row at the end
    /// opens the archived bowls as a page; Sort and the trash pill are Bowls'; To-dos has no "+ To-do" of its own ("+" › To-do).
    func testBowlsWithoutSwitchTrashPillAndArchiveRow() throws {
        let app = launch()
        app.openTab("Bowls")
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 10), "no Sort in Bowls")
        XCTAssertFalse(app.segmentedControls["BowlsSide"].exists, "Bowls still has a switch")
        XCTAssertFalse(app.segmentedControls["InboxSide"].exists, "the Inbox's switch shows in Bowls")
        XCTAssertFalse(app.buttons["TodosAdd"].exists, "New To-do shows in Bowls")
        XCTAssertTrue(app.buttons["BowlsTrash"].exists, "no trash pill in Bowls")
        XCTAssertTrue(app.reveal(app.buttons["NewSmartFilter"]), "Smart Filters missing in Bowls")
        XCTAssertTrue(app.reveal(app.buttons["BowlsArchive"]), "no Archive row after the smart filters")
        XCTAssertGreaterThan(app.buttons["BowlsArchive"].frame.minY, app.buttons["NewSmartFilter"].frame.maxY, "Archive is not the last section")

        app.openTodos()
        XCTAssertTrue(app.tab("To-dos").isSelected, "To-dos is not chosen")
        XCTAssertFalse(app.buttons["BowlSort"].exists, "Sort shows in To-dos")
        XCTAssertFalse(app.buttons["BowlsTrash"].exists, "the trash pill shows in To-dos")
        XCTAssertFalse(app.buttons["TodosAdd"].exists, "To-dos still has its own New To-do")
        app.openTab("Bowls")

        // The Archive, a page with a back pill.
        app.openArchive()
        XCTAssertFalse(app.buttons["BowlSort"].exists, "Sort shows on the Archive page")
        app.goBack()

        // Something in Recently Deleted: a note made and deleted.
        let name = unique("Gone")
        app.newNote(title: name)
        app.goBack()
        app.openTab("Inbox")
        let row = app.staticTexts[name]
        XCTAssertTrue(app.reveal(row), "the new note is not in the Inbox")
        row.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()

        app.openRecentlyDeleted()
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "Recently Deleted has no back pill")
        XCTAssertTrue(app.staticTexts.matching(deletedPredicate).firstMatch.waitForExistence(timeout: 5), "no 30-days hint")
        XCTAssertTrue(app.reveal(app.staticTexts[name]), "the deleted note is not in Recently Deleted")
        XCTAssertTrue(app.buttons["TrashDeleteAll"].exists, "no Delete All in Recently Deleted")
        XCTAssertFalse(app.buttons["BowlSort"].exists, "Sort shows in Recently Deleted")
        app.goBack()
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 5), "Back did not return to Bowls")
    }

    /// Go To rows of the search open Recently Deleted and the Archive as pages of the Bowls tab, with a back pill.
    func testGoToArchiveAndRecentlyDeletedOpenTheirPages() throws {
        let app = launch()
        app.search(for: "Recently Deleted")
        let goTo = app.buttons.matching(identifier: "GoTo").matching(NSPredicate(format: "label CONTAINS 'Recently Deleted'")).firstMatch
        XCTAssertTrue(goTo.waitForExistence(timeout: 10), "no Go To row for Recently Deleted")
        goTo.tap()
        XCTAssertTrue(app.tab("Bowls").waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.tab("Bowls"))
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.staticTexts.matching(deletedPredicate).firstMatch.waitForExistence(timeout: 5), "Go To Recently Deleted did not open it")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "Recently Deleted was not pushed as a page")
        app.goBack()

        app.openTab("Search")
        app.searchAgain(for: "Archive")
        let archive = app.buttons.matching(identifier: "GoTo").matching(NSPredicate(format: "label BEGINSWITH 'Archive'")).firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 10), "no Go To row for Archive")
        archive.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.tab("Bowls"))
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForExistence(timeout: 5), "Archive was not pushed as a page")
    }

    /// The chat page (owner revision of 2026-11-27: pushed onto Search's stack from the chat button): no list pill in
    /// the bar; a conversation has New Chat and a back pill to the chat's start; All Chats is in the Recent Chats card,
    /// and its back pill returns to the chat's start; a chat picked there goes back to the list; the chat's start goes
    /// back to Search. The Search tab stays chosen and named Search all the way.
    func testChatPageNavigation() throws {
        let app = launch()
        app.openTab("Chat")
        if app.buttons["ChatNewChat"].exists { app.buttons["ChatNewChat"].tap() }
        XCTAssertFalse(app.buttons["All Chats"].exists && app.buttons["All Chats"].identifier != "RecentAllChats",
                       "the bar has a list pill on the chat page")
        XCTAssertFalse(app.buttons["ChatNewChat"].exists, "New Chat shows at the chat's start")
        XCTAssertTrue(app.buttons["Back"].exists, "no back pill to Search at the chat's start")

        let field = app.textFields["ChatField"].exists ? app.textFields["ChatField"] : app.textViews["ChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no chat field")
        let question = unique("Where is the worktop")
        field.tap()
        // The field moves up with the keyboard: typing starts once it has the keyboard.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard for the chat field")
        field.typeText(question)
        app.tapSendWhenAboveTheKeyboard()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 90), "question missing")
        XCTAssertTrue(app.buttons["ChatNewChat"].waitForExistence(timeout: 5), "no New Chat while a conversation is open")
        XCTAssertTrue(app.buttons["Back"].exists, "no back pill while a conversation is open")
        XCTAssertTrue(app.chatPageShown())
        XCTAssertTrue(app.headTitled("Chat"), "an open conversation's head is not titled Chat")
        XCTAssertEqual(app.tab("Search").label, "Search", "the last tab changed its name in a conversation")

        // Back: the chat's start, with this chat among the recent ones.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["RecentAllChats"].waitForExistence(timeout: 5), "back did not go to the chat's start")
        XCTAssertTrue(app.chatPageShown(), "back left the chat page")
        XCTAssertTrue(app.tab("Search").isSelected)

        // All Chats: a chat picked there goes back to the list, the list back to the start.
        app.buttons["RecentAllChats"].tap()
        let row = app.staticTexts[question].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the chat is not in All Chats")
        XCTAssertTrue(app.buttons["Back"].exists, "All Chats has no back pill")
        XCTAssertTrue(app.headTitled("All Chats"), "All Chats is not titled All Chats")
        row.tap()
        XCTAssertTrue(app.buttons["ChatNewChat"].waitForExistence(timeout: 5), "the chat did not open from All Chats")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "back from a chat picked in All Chats did not return to the list")
        XCTAssertTrue(app.chatPageShown())
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["RecentAllChats"].waitForExistence(timeout: 5), "back from All Chats did not go to the chat's start")
        XCTAssertTrue(app.chatPageShown(), "back from All Chats left the chat page")

        // New Chat from an open conversation: an empty chat.
        app.buttons.matching(identifier: "RecentChat").firstMatch.tap()
        XCTAssertTrue(app.buttons["ChatNewChat"].waitForExistence(timeout: 5))
        app.buttons["ChatNewChat"].tap()
        XCTAssertTrue(app.staticTexts["Ask Your Bowls"].waitForExistence(timeout: 5), "New Chat did not start an empty chat")

        // Back from the chat's start: Search, with the round button Chat and its gear.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["PlaceOpenChat"].waitForExistence(timeout: 5), "back from the chat's start did not return to Search")
        XCTAssertTrue(app.buttons["PlaceSettings"].exists, "Search has no gear")
        XCTAssertTrue(app.textFields["SearchField"].exists, "back from the chat is not Search")
    }
}
