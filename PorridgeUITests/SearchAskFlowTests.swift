import XCTest

/// Search & Ask and the chat as one page (owner, 2026-12-01: "Chat und Search zu einer einheitlichen Oberfläche
/// verschmelzen", design A): typing only searches (Go To, then the entries); "✦ Ask" in the field puts the question to
/// Porridge and the answer comes as a card above the results, with its sources (a filter of the results), Follow-up and
/// Open Chat (the whole conversation on the same page); a chat's changes are confirmed on one card and undone from the
/// toast; Ask About This Bowl opens Search with the bowl's chip; Delete Chat asks and can be undone; a link to the chat
/// keeps the search text. The model is the Debug stand-in (`-chatStub YES`): no model and no network.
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

    private func answerText(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From your notes' OR label BEGINSWITH 'I found nothing'")).firstMatch
    }

    /// The Search tab is one page: no Search | Chat switch, no Chat tab, "+" right of the tab bar. The chat is Search
    /// itself in its conversation state (here by `porridge://chat`): the head says Chat, the one field asks, the back
    /// pill and the tab in front return to the results. The tab says Search all the way.
    func testTheChatIsSearchItself() throws {
        let app = launch()
        let tabs = ["Today", "Bowls", "Recipes", "Search", "Add"]
        for tab in tabs {
            XCTAssertTrue(app.tab(tab).waitForExistence(timeout: 30), "tab \(tab) missing")
        }
        let order = tabs.map { app.tab($0).frame.midX }
        XCTAssertEqual(order, order.sorted(), "the tabs are not in the order Today · Bowls · Recipes · Search · +")
        XCTAssertFalse(app.tab("Chat").exists, "Chat still has a tab of its own")
        app.openTab("Search")
        XCTAssertTrue(app.headTitled("Search"), "the Search page's head is not titled Search")
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "Search has no +")
        XCTAssertFalse(app.buttons["PlaceSettings"].exists, "Search still has the gear (it is in Today's bar)")
        XCTAssertTrue(app.staticTexts["Try Asking"].exists, "the empty Search does not offer questions")
        screenshot("search-empty", app)
        app.openChat()
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the conversation has no field")
        XCTAssertEqual(field.placeholderValue, "Ask Porridge", "the field does not ask in the conversation")
        XCTAssertEqual(app.textFields.count, 1, "a second field")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "the conversation has no back pill")
        XCTAssertTrue(app.tab("Search").isSelected, "the chat left the Search tab")
        XCTAssertEqual(app.tab("Search").label, "Search", "the last tab changed its name in the chat")
        // Away and back: the Search tab keeps the conversation.
        app.openTab("Inbox")
        app.openTab("Search")
        XCTAssertTrue(app.chatPageShown(), "the Search tab forgot the conversation")
        // Back: the results.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.headTitled("Search"), "back from the chat is not Search")
        XCTAssertEqual(field.placeholderValue, "Search or Ask")
        // The tab in front goes back to the results too.
        app.openChat()
        app.tab("Search").tap()
        XCTAssertTrue(app.headTitled("Search"), "the Search tab did not go back to the results")
        // A new launch: an old "searchSide" kept by an earlier version changes nothing.
        app.terminate()
        app.launchArguments += ["-searchSide", "chat"]
        app.launch()
        app.openTab("Search")
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 10), "Search does not open on Search")
        XCTAssertTrue(app.headTitled("Search"))
    }

    /// Typing searches and never asks: Go To, then the entries, no answer; the query stays through a link to the chat.
    func testTypingOnlySearchesAndTheQueryStays() throws {
        let app = launch()
        app.search(for: "kitchen")
        XCTAssertTrue(app.buttons["SearchAskButton"].waitForExistence(timeout: 5), "no Ask in the field")
        XCTAssertFalse(app.buttons["SearchAsk"].exists, "the Ask Porridge row is still there")
        let goTo = app.buttons.matching(identifier: "GoTo").firstMatch
        XCTAssertTrue(goTo.waitForExistence(timeout: 5), "no Go To row for the bowl")
        XCTAssertTrue(goTo.label.contains("Kitchen Renovation"), "the bowl is not offered: \(goTo.label)")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "SearchAnswer").firstMatch.exists, "typing asked the model")
        screenshot("search-kitchen", app)

        // The chat link and back: the query is still there (the link opened by the system, as a widget does: the test
        // tool's own `open(_:)` starts the app anew, which no user's link does).
        app.openChat()
        app.buttons["Back"].firstMatch.tap()
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "kitchen", "the chat link lost the search text")
        // Away and back as well.
        app.openTab("Inbox")
        app.openTab("Search")
        XCTAssertEqual(field.value as? String, "kitchen", "the Search tab did not keep its query")
        // The second door to Settings.
        app.buttons["Clear Text"].tap()
        field.tap()
        app.typeChecked("settings", into: field)
        let settings = app.buttons.matching(NSPredicate(format: "identifier == 'GoTo' AND label BEGINSWITH 'Settings'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "no Settings row")
        settings.tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5), "Settings did not open")
        // Settings belongs to Today's stack (its bar has the gear since 2026-12-01), so Go To brings Today to the front.
        XCTAssertTrue(app.tab("Today").isSelected, "Settings did not open on Today's stack")
        // Back from Settings and over to Search: the search is still there as it was left.
        app.goBack()
        app.openTab("Search")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Search lost its field")
        XCTAssertEqual(field.value as? String, "settings", "Search lost its text on the way to Settings and back")
        XCTAssertTrue(settings.exists, "Search lost its results on the way to Settings and back")

        // What was searched for is kept: the empty field lists it under Recent, no chat about "kitchen".
        app.buttons["Clear Text"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "RecentSearch").firstMatch.waitForExistence(timeout: 5), "no recent searches")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier == 'RecentChat' AND label BEGINSWITH 'kitchen'")).firstMatch.exists,
                       "typing started a chat")
    }

    /// iPad: All Chats at the top of the conversation answers the first tap. The system's search stayed presented with
    /// its field emptied for asking and took the first tap only to end itself (test run on afc0fe8, 3 of 3).
    func testAllChatsAnswersTheFirstTapOnTheIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's system search field")
        let app = launch()
        app.search(for: "worktop colour")
        app.tapAsk()
        XCTAssertTrue(answerText(app).waitForExistence(timeout: 90), "no answer")
        app.buttons["AnswerOpenChat"].tap()
        let allChats = app.buttons["ConversationAllChats"]
        XCTAssertTrue(allChats.waitForExistence(timeout: 5), "no All Chats in the conversation")
        sleep(1)
        allChats.tap()
        XCTAssertTrue(app.headTitled("All Chats", timeout: 3), "All Chats did not answer the first tap")
    }

    /// Ask: the answer as a card above the results, its sources a filter of the results, Follow-up asks on in the
    /// card (a change confirmed on one card, undone from the toast), Open Chat shows the whole conversation; the search
    /// text stays all the way.
    func testAskPutsTheAnswerAboveTheResults() throws {
        let app = launch()
        let question = "worktop colour"
        app.search(for: question)
        app.tapAsk()
        let card = app.descendants(matching: .any).matching(identifier: "SearchAnswer").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no answer card")
        XCTAssertTrue(answerText(app).waitForExistence(timeout: 90), "no answer")
        XCTAssertTrue(app.headTitled("Search"), "asking left the results")
        let source = app.buttons.matching(NSPredicate(format: "identifier == 'ChatSource' AND label CONTAINS 'Choose worktop colour'")).firstMatch
        XCTAssertTrue(source.exists, "the answer names no source")
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Choose worktop colour' AND identifier != 'ChatSource'")).firstMatch
        if entry.exists { XCTAssertLessThan(card.frame.minY, entry.frame.minY, "the card is not above the results") }
        let field = app.textFields["SearchField"]
        XCTAssertEqual(field.value as? String, question, "asking took the search text")
        screenshot("search-answer-card", app)

        // N Sources: exactly the answer's entries, then all results again.
        let sources = app.buttons["AnswerSources"]
        XCTAssertTrue(sources.exists, "no Sources on the card")
        sources.tap()
        XCTAssertTrue(sources.isSelected, "Sources is not chosen")
        XCTAssertFalse(app.buttons.matching(identifier: "GoTo").firstMatch.exists, "Go To stays with the sources")
        sources.tap()
        XCTAssertFalse(sources.isSelected)

        // Follow-up: the field asks in this chat; a change is confirmed on one card, then the one undo toast.
        app.buttons["AnswerFollowUp"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.placeholderValue, "Ask a follow-up", "Follow-up did not make the field ask")
        app.typeChecked("Mark the worktop to-do as checked", into: field)
        app.tapAsk()
        let confirmAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confirm All'")).firstMatch
        XCTAssertTrue(confirmAll.waitForExistence(timeout: 90), "no card to confirm")
        XCTAssertEqual(field.value as? String, question, "the follow-up did not give the search text back")
        confirmAll.tap()
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no undo toast after confirming")
        undo.tap()

        // Open Chat: both questions on the same page; back to the results with the search text.
        app.buttons["AnswerOpenChat"].tap()
        XCTAssertTrue(app.chatPageShown(), "Open Chat did not show the conversation")
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 5), "the first question is not in the conversation")
        XCTAssertTrue(app.staticTexts["Mark the worktop to-do as checked"].exists, "the follow-up is not in the conversation")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.headTitled("Search"))
        XCTAssertEqual(field.value as? String, question, "Search lost the question")
        XCTAssertTrue(card.exists, "the card went with the conversation")
        app.buttons["AnswerClose"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "the card did not close")
    }

    func testAskAboutThisBowlOpensSearchWithTheBowl() throws {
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
        XCTAssertTrue(app.chatPageShown(), "Ask About This Bowl did not open the chat")
        let scope = app.buttons["Search In"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "Kitchen Renovation", "the chat is not about the bowl")
        XCTAssertFalse(app.buttons["Chat About"].exists, "a second scope")
        // The scope stays changeable: the Inbox.
        scope.tap()
        let inbox = app.buttons.matching(NSPredicate(format: "label == 'Inbox'")).allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(inbox, "the scope menu has no Inbox")
        inbox?.tap()
        XCTAssertEqual(scope.value as? String, "Inbox", "the scope did not change")
    }

    func testDeleteChatAsksAndCanBeUndone() throws {
        let app = launch()
        let question = "Delete me \(UUID().uuidString.prefix(6))"
        app.search(for: question)
        app.tapAsk()
        _ = answerText(app).waitForExistence(timeout: 90)
        app.openAllChats()
        XCTAssertTrue(app.headTitled("All Chats"), "All Chats did not show")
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

    /// `porridge://chat` opens the chat on the Search tab, `porridge://search` Search's results.
    func testTheChatAndSearchLinksOpenTheirPages() throws {
        let app = launch()
        app.openTab("Today")
        app.open(URL(string: "porridge://chat")!)
        let selected = NSPredicate(format: "isSelected == true")
        expectation(for: selected, evaluatedWith: app.tab("Search"))
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.chatPageShown())
        app.openTab("Today")
        app.open(URL(string: "porridge://search?q=kitchen")!)
        let field = app.textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "porridge://search did not open Search")
        XCTAssertTrue(app.tab("Search").isSelected)
        XCTAssertFalse(app.chatPageShown(timeout: 1), "porridge://search left the chat on top")
        XCTAssertEqual(field.value as? String, "kitchen", "the link's query is not in the field")
    }

}
