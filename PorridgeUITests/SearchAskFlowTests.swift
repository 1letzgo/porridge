import XCTest

/// Search & Ask and the chat (stage 5; since the owner revision of 2026-11-27 the chat is a page pushed onto Search's
/// stack from the chat button in its bar): the search offers "Ask Porridge: …" first, then where to go, then the
/// entries; asking opens the chat page and asks there; Ask About This Bowl opens the chat page about the bowl; a chat's changes are confirmed on one card and undone from the toast; Delete Chat asks and can be undone.
/// The model is the Debug stand-in (`-chatStub YES`): no model and no network.
final class SearchAskFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-seedEntryKinds", "YES", "-chatStub", "YES"] + extra
        app.launch()
        return app
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func chatField(_ app: XCUIApplication) -> XCUIElement {
        app.textFields["ChatField"].exists ? app.textFields["ChatField"] : app.textViews["ChatField"]
    }

    /// The Search tab is one page: no Search | Chat switch, no Chat tab, no Chat pill in its bar (owner, 2026-11-28);
    /// the round button right of the tab bar (`PlaceOpenChat`) pushes the chat page onto Search's stack, and its back pill returns to Search. The tab says Search all the way.
    func testTheChatButtonInSearchOpensTheChatPage() throws {
        let app = launch()
        let tabs = ["Today", "Bowls", "To-dos", "Inbox", "Search", "Add"]
        for tab in tabs {
            XCTAssertTrue(app.tab(tab).waitForExistence(timeout: 30), "tab \(tab) missing")
        }
        let order = tabs.map { app.tab($0).frame.midX }
        XCTAssertEqual(order, order.sorted(), "the tabs are not in the order Today · Bowls · To-dos · Inbox · Search · +")
        XCTAssertFalse(app.tab("Chat").exists, "Chat still has a tab of its own")
        app.openTab("Search")
        XCTAssertFalse(app.segmentedControls["SearchSide"].exists, "Search still has its switch")
        XCTAssertTrue(app.headTitled("Search"), "the Search page's head is not titled Search")
        let chat = app.buttons["PlaceOpenChat"]
        let gear = app.buttons["PlaceSettings"]
        XCTAssertTrue(chat.waitForExistence(timeout: 5), "Search has no Chat button")
        XCTAssertTrue(gear.exists, "Search has no gear")
        XCTAssertFalse(app.buttons["PlaceChat"].exists, "Search's bar still has the Chat pill")
        XCTAssertFalse(app.buttons["PlaceAdd"].exists, "+ still stands on Search")
        XCTAssertEqual(chat.frame.midY, app.tab("Search").frame.midY, accuracy: 4, "Chat is not right of the tab bar")
        screenshot("search-bar-chat-gear", app)
        chat.tap()
        XCTAssertTrue(app.chatPageShown(), "the chat page did not open")
        XCTAssertTrue(app.buttons["Chat About"].waitForExistence(timeout: 5), "the chat page shows no chat")
        XCTAssertTrue(chatField(app).exists, "the chat page has no field")
        XCTAssertFalse(app.textFields["SearchField"].exists, "the chat page still shows the search field")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "the chat page has no back pill")
        XCTAssertTrue(app.tab("Search").isSelected, "the chat left the Search tab")
        XCTAssertEqual(app.tab("Search").label, "Search", "the last tab changed its name on the chat page")
        screenshot("chat-page-pushed", app)
        // Away and back: the Search tab keeps its stack, the chat page on it.
        app.openTab("Inbox")
        app.openTab("Search")
        XCTAssertTrue(app.chatPageShown(), "the Search tab forgot the chat page on its stack")
        // Back: Search.
        if app.buttons["ChatNewChat"].exists { app.buttons["ChatNewChat"].tap() }
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 5), "back from the chat is not Search")
        XCTAssertFalse(chatField(app).exists, "Search still shows the chat")
        XCTAssertTrue(app.headTitled("Search"), "back on Search the head is not titled Search")
        // The tab in front takes the chat page off its stack too.
        chat.tap()
        XCTAssertTrue(app.chatPageShown())
        app.tab("Search").tap()
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 5), "the Search tab did not take the chat page off")
        // A new launch: an old "searchSide" kept by an earlier version changes nothing.
        app.terminate()
        app.launchArguments += ["-searchSide", "chat"]
        app.launch()
        app.openTab("Search")
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 10), "Search does not open on Search")
        XCTAssertFalse(app.buttons["SearchChat"].exists, "the search still has the old Chat row")
    }

    func testSearchOffersAskThenGoToThenEntries() throws {
        let app = launch()
        app.search(for: "kitchen")
        let ask = app.buttons["SearchAsk"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "no Ask Porridge row")
        XCTAssertTrue(ask.label.contains("Ask Porridge: “kitchen”"), "the ask row does not say what it asks: \(ask.label)")
        let goTo = app.buttons.matching(identifier: "GoTo").firstMatch
        XCTAssertTrue(goTo.waitForExistence(timeout: 5), "no Go To row for the bowl")
        XCTAssertTrue(goTo.label.contains("Kitchen Renovation"), "the bowl is not offered: \(goTo.label)")
        XCTAssertLessThan(ask.frame.minY, goTo.frame.minY, "Ask Porridge is not the first row")
        screenshot("search-ask-kitchen", app)

        // Typing never asks by itself: the chat has no chat about "kitchen".
        app.openChat()
        XCTAssertFalse(app.staticTexts["kitchen"].exists, "typing started a chat")

        // The second door to Settings. Search kept its query, like every tab keeps its place.
        app.openTab("Inbox")
        app.openTab("Search")
        app.openTab("Search")
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "kitchen", "the Search tab did not keep its query")
        XCTAssertTrue(app.buttons["SearchAsk"].exists, "the kept query shows no results")
        app.buttons["Clear Text"].tap()
        field.tap()
        field.typeText("settings")
        let settings = app.buttons.matching(NSPredicate(format: "identifier == 'GoTo' AND label BEGINSWITH 'Settings'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "no Settings row")
        settings.tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5), "Settings did not open")
        XCTAssertTrue(app.tab("Search").isSelected, "Settings did not open in the Search tab")

        // What was searched for is kept: the empty field lists it.
        app.openTab("Search")
        app.buttons["Clear Text"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "RecentSearch").firstMatch.waitForExistence(timeout: 5), "no recent searches")
    }

    func testAskHandsTheQuestionToTheChatTabAndChangesAreConfirmedOnOneCard() throws {
        let app = launch()
        let question = "worktop colour"
        app.search(for: question)
        let ask = app.buttons["SearchAsk"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "no Ask Porridge row")
        ask.tap()
        XCTAssertTrue(app.tab("Search").isSelected, "the question left the Search tab")
        XCTAssertTrue(app.chatPageShown(), "the question did not open the chat page")
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 10), "the question is not in the chat")
        let answer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From your notes'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 90), "no answer")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Choose worktop colour'")).firstMatch.exists, "the answer names no source")
        screenshot("chat-answer-sources", app)

        // A change: one card with Confirm All, then the one undo toast.
        let field = chatField(app)
        field.tap()
        field.typeText("Mark the worktop to-do as checked")
        app.buttons["ChatSend"].tap()
        let confirmAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confirm All'")).firstMatch
        XCTAssertTrue(confirmAll.waitForExistence(timeout: 90), "no card to confirm")
        screenshot("chat-confirm-card", app)
        confirmAll.tap()
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no undo toast after confirming")
        undo.tap()

        // Back from the conversation the question opened: Search, with the question still in the field.
        app.buttons["Back"].firstMatch.tap()
        let search = app.textFields["SearchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "back from the asked chat is not Search")
        XCTAssertEqual(search.value as? String, question, "Search lost the question")
    }

    func testAskAboutThisBowlOpensTheChatPage() throws {
        let app = launch()
        app.openTab("Bowls")
        let bowl = app.staticTexts["Kitchen Renovation"].firstMatch
        XCTAssertTrue(app.reveal(bowl), "seeded bowl missing")
        bowl.tap()
        let menu = app.buttons["BowlMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "bowl menu missing")
        menu.tap()
        app.buttons["Ask About This Bowl"].tap()
        XCTAssertTrue(app.tab("Search").isSelected, "Ask About This Bowl did not open the Search tab")
        XCTAssertTrue(app.chatPageShown(), "Ask About This Bowl did not open the chat page")
        let about = app.buttons["Chat About"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertEqual(about.value as? String, "Kitchen Renovation", "the chat is not about the bowl")
        // The scope stays changeable: the Inbox.
        about.tap()
        let inbox = app.buttons.matching(NSPredicate(format: "label == 'Inbox'")).allElementsBoundByIndex.last { $0.isHittable && $0.frame != app.tab("Inbox").frame }
        XCTAssertNotNil(inbox, "the scope menu has no Inbox")
        inbox?.tap()
        XCTAssertEqual(about.value as? String, "Inbox", "the scope did not change")
    }

    func testDeleteChatAsksAndCanBeUndone() throws {
        let app = launch()
        app.openTab("Chat")
        let field = chatField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let question = "Delete me \(UUID().uuidString.prefix(6))"
        field.tap()
        field.typeText(question)
        app.buttons["ChatSend"].tap()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 10), "question missing")
        _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From your notes' OR label BEGINSWITH 'I found nothing'")).firstMatch.waitForExistence(timeout: 90)
        app.openAllChats()
        let row = app.staticTexts[question].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "chat not in All Chats")
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.alerts.buttons["Delete Chat"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete Chat does not ask first")
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "chat not deleted")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no undo after deleting a chat")
        undo.tap()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 5), "undo did not bring the chat back")
    }

    /// `porridge://chat` opens the chat page on the Search tab, `porridge://search` Search itself.
    func testTheChatAndSearchLinksOpenTheirPages() throws {
        let app = launch()
        app.openTab("Today")
        app.open(URL(string: "porridge://chat")!)
        let selected = NSPredicate(format: "isSelected == true")
        expectation(for: selected, evaluatedWith: app.tab("Search"))
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.buttons["Chat About"].waitForExistence(timeout: 5), "porridge://chat shows no chat")
        XCTAssertTrue(app.chatPageShown())
        app.openTab("Today")
        app.open(URL(string: "porridge://search?q=kitchen")!)
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "porridge://search did not open Search")
        XCTAssertTrue(app.tab("Search").isSelected)
        XCTAssertFalse(app.chatPageShown(timeout: 1), "porridge://search left the chat page on top")
        XCTAssertEqual(field.value as? String, "kitchen", "the link's query is not in the field")
    }
}
