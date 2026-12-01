import XCTest

/// Owner revision 5: "+" in the middle of the tab bar, Search | Chat in one tab, Open To-dos and the Weekly Review at
/// the end of the Inbox, the gear (now in Search), the app always starting on Today, and a chat keyboard that goes away.
/// Owner revision 6: "+" raised and bigger, in a middle slot of its own (`PlaceTabBar`). Owner revision 13: the open
/// to-dos are the Inbox tab's To-dos side. Owner revision of 2026-11-27: five tabs without switches (their order the
/// owner's of 2026-11-27: Today · Inbox · Bowls · To-dos · Search), "+" a round button of its own right of the bar, Chat
/// a button in Search's bar. Owner, 2026-11-30: four tabs, Today · Bowls · To-dos · Search; the Inbox is the first row
/// of Bowls, a page on its stack, and its count the badge of Bowls.
final class TabBarFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO"] + extra
        app.launch()
        return app
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Four tabs, Today · Bowls · To-dos · Search, and the big "+" on its own right of them, its middle level with the
    /// bar's (owner revision of 2026-11-27; owner, 2026-11-30: no Inbox tab); every tab keeps its name and symbol.
    func testPlusStandsRightOfFourTabs() {
        let app = launch()
        let plus = app.addButton
        XCTAssertTrue(plus.waitForExistence(timeout: 30) && plus.isHittable, "+ is not on screen")
        let names = ["Today", "Bowls", "To-dos", "Search"]
        let tabs = names.map { app.tab($0) }
        XCTAssertTrue(tabs.allSatisfy(\.exists), "a tab is missing")
        XCTAssertFalse(app.tab("Inbox").exists, "the Inbox is still a tab")
        let order = tabs.map(\.frame.midX)
        XCTAssertEqual(order, order.sorted(), "the tabs are not Today · Bowls · To-dos · Search")
        XCTAssertEqual(tabs.map(\.label), names, "a tab is not named after its place")
        let search = app.tab("Search").frame
        XCTAssertGreaterThanOrEqual(plus.frame.minX, search.maxX + 4, "+ is not right of the bar")
        XCTAssertLessThanOrEqual(plus.frame.maxX, app.windows.firstMatch.frame.maxX - 10, "+ reaches the screen's edge")
        XCTAssertEqual(plus.frame.midY, search.midY, accuracy: 3, "+ is not level with the bar")
        XCTAssertGreaterThanOrEqual(plus.frame.width, 56, "+ is not clearly the bar's biggest element")
        XCTAssertLessThan(plus.frame.maxY, app.windows.firstMatch.frame.maxY - 16, "+ reaches down to the screen's edge")
        // The tabs lie side by side without overlapping.
        for (left, right) in zip(tabs, tabs.dropFirst()) {
            XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 0.5, "\(left.label) reaches under \(right.label)")
        }
        // "+" is no tab: the place in front stays.
        app.openTab("Bowls")
        XCTAssertTrue(app.tapAddWhenHittable(), "+ did not open the Add sheet")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Add"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.tab("Bowls").isSelected, "+ changed the tab")
        // Every tab keeps its name whatever is chosen.
        for name in names {
            app.openTab(name)
            XCTAssertTrue(app.tab(name).isSelected, "\(name) is not chosen")
            XCTAssertEqual(names.map { app.tab($0).label }, names, "a tab changed its name on \(name)")
        }
    }

    /// With a badge of three digits on Bowls, the Inbox's count (and each tab chosen once, its selection capsule drawn),
    /// the badge ends before the symbol of To-dos, its right neighbour without a badge, stays above its name and inside
    /// the bar; the Inbox's row on top of Bowls counts the same: pictures of the bar to look at (`SHOTS_DIR`).
    func testBowlsHasRoomForTheInboxsThreeDigitBadge() {
        let app = launch(["-emptyStore", "YES", "-seedInboxCount", "120", "-seedTodos", unique("Badge")])
        app.openTab("Bowls")
        XCTAssertTrue(app.tab("Bowls").waitForExistence(timeout: 30))
        let badge = app.tab("Bowls").value as? String ?? ""
        // 120 notes and the seeded to-dos in no bowl.
        XCTAssertEqual(badge.count, 3, "Bowls has no three-digit badge: \(badge)")
        XCTAssertTrue(app.buttons["BowlsInbox"].waitForExistence(timeout: 10), "Bowls has no Inbox row")
        XCTAssertTrue(app.buttons["BowlsInbox"].label.contains(badge), "the Inbox row does not count as the badge: \(app.buttons["BowlsInbox"].label)")
        XCTAssertEqual(app.tab("To-dos").value as? String ?? "", "", "To-dos has a badge")
        XCTAssertEqual(app.tab("Search").value as? String ?? "", "", "Search has a badge")
        let bowls = app.tab("Bowls").frame, todos = app.tab("To-dos").frame
        XCTAssertLessThanOrEqual(bowls.maxX, todos.minX + 0.5, "Bowls is not left of To-dos")
        XCTAssertTrue(app.addButton.isHittable)
        let folder = shotsFolder(default: "/tmp/porridge-s11-shots")
        let suffix = ProcessInfo.processInfo.environment["SHOTS_SUFFIX"] ?? ""
        for tab in ["Today", "Bowls", "To-dos", "Search"] {
            app.openTab(tab)
            XCTAssertTrue(app.tab(tab).isSelected, "\(tab) is not chosen")
            sleep(1)
            if FileManager.default.fileExists(atPath: folder.path) {
                let width = Int(app.windows.firstMatch.frame.width)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: folder.appendingPathComponent("ios-tabbar-120-\(tab.lowercased())-\(width)\(suffix).png"))
            }
        }
    }

    /// The Inbox's entries are right under its head (owner revision of 2026-11-27: no switch any more), and the last
    /// rows of the list still scroll clear of "+".
    func testTheInboxEntriesAreOnTopAndTheLastRowClearsThePlus() {
        let app = launch(["-emptyStore", "YES", "-seedInboxCount", "30"])
        app.openTab("Inbox")
        XCTAssertTrue(app.tab("Bowls").isSelected, "the Inbox is not on Bowls")
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox note '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "no entries")
        XCTAssertGreaterThan(first.frame.minY, app.buttons["InboxTriage"].frame.maxY, "the entries are not under the bar")
        let last = app.staticTexts["Inbox note 1"]
        for _ in 0..<20 where !(last.exists && last.isHittable && last.frame.maxY <= app.addButton.frame.minY) { app.swipeUp() }
        XCTAssertLessThanOrEqual(last.frame.maxY, app.addButton.frame.minY, "the last entry stays under +")
    }

    /// A link to the Inbox (`porridge://inbox`: the widgets, the shortcut Open Inbox) opens Bowls with the Inbox on its
    /// stack, the same way as its row on Bowls and the search's Go To: from another tab, and from Bowls with a page of
    /// its own on it (the Archive); Back returns to Bowls (found by the full test run on 7c39e3d, 2026-12-01, not tried
    /// there).
    func testAnInboxLinkOpensTheInboxOnBowls() {
        let app = launch(["-emptyStore", "YES", "-seedInboxCount", "3"])
        let inbox = URL(string: "porridge://inbox")!
        let entry = app.staticTexts["Inbox note 1"]
        func checkInboxOnBowls(_ from: String) {
            XCTAssertTrue(entry.waitForExistence(timeout: 10), "the link did not open the Inbox (\(from))")
            XCTAssertTrue(app.tab("Bowls").isSelected, "the Inbox is not on Bowls (\(from))")
            XCTAssertTrue(app.buttons["InboxTriage"].exists, "not the Inbox page (\(from))")
            app.buttons["Back"].firstMatch.tap()
            XCTAssertTrue(app.buttons["BowlsInbox"].waitForExistence(timeout: 5), "Back did not return to Bowls (\(from))")
        }
        app.openTab("Today")
        app.open(inbox)
        checkInboxOnBowls("Today")
        app.openTab("Search")
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 10))
        app.open(inbox)
        checkInboxOnBowls("Search")
        app.openArchive()
        app.open(inbox)
        checkInboxOnBowls("the Archive on Bowls")
    }

    /// "+" of the tab bar opens the Add sheet into the Inbox from the Inbox, into the bowl from a bowl.
    func testPlusAddsIntoTheInboxOrTheOpenBowl() {
        let app = launch(["-seedEntryKinds", "YES"])
        app.openTab("Inbox")
        XCTAssertTrue(app.tapAddWhenHittable(), "the Add sheet did not open from the Inbox")
        let into = app.buttons["AddInto"]
        XCTAssertTrue(into.waitForExistence(timeout: 5), "the Add sheet has no Into")
        XCTAssertEqual(into.label, "Into: Inbox", "from the Inbox it does not add into the Inbox")
        screenshot("add-sheet-inbox", app)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Add"].waitForNonExistence(timeout: 5))

        app.openTab("Bowls")
        let bowl = app.staticTexts["Kitchen Renovation"].firstMatch
        XCTAssertTrue(app.reveal(bowl), "seeded bowl missing")
        bowl.tap()
        XCTAssertTrue(app.buttons["BowlMenu"].waitForExistence(timeout: 10), "the bowl did not open")
        XCTAssertTrue(app.tapAddWhenHittable(), "the Add sheet did not open from the bowl")
        XCTAssertTrue(into.waitForExistence(timeout: 5))
        XCTAssertEqual(into.label, "Into: Kitchen Renovation", "from a bowl it does not add into the bowl")
        screenshot("add-sheet-bowl", app)
        app.buttons["Close"].tap()

        // A long press makes a note at once, in the bowl.
        XCTAssertTrue(app.navigationBars["Add"].waitForNonExistence(timeout: 5))
        app.addButton.press(forDuration: 1.0)
        XCTAssertTrue(app.waitForTitleField(), "a long press on + made no note")
        XCTAssertFalse(app.navigationBars["Add"].exists, "the long press also opened the Add sheet")
    }

    /// Search has the gear (Today and Bowls no longer): Settings opens on Search's own stack, and back is Search.
    func testSearchHasTheSettingsGear() {
        let app = launch()
        app.openTab("Today")
        XCTAssertTrue(app.buttons["TodayChooseDay"].waitForExistence(timeout: 30), "Today has no day picker")
        XCTAssertFalse(app.buttons["PlaceSettings"].exists, "Today still has the gear")
        app.openSettings()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5), "Settings did not open")
        XCTAssertTrue(app.tab("Search").isSelected, "Settings did not open on Search")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["PlaceSettings"].waitForExistence(timeout: 5), "back is not Search")
    }

    /// Every launch starts on Today, whatever tab was used last.
    func testTheAppStartsOnToday() {
        let app = launch()
        app.openTab("Bowls")
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 10))
        // Out to the home screen and back: the tab stays.
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 10), "coming back from the background left Bowls")
        XCTAssertTrue(app.tab("Bowls").isSelected)
        // A new launch: Today.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["TodayChooseDay"].waitForExistence(timeout: 30), "the app did not start on Today")
        XCTAssertTrue(app.tab("Today").isSelected, "the app did not start on Today")
        // A link still moves on from Today.
        app.open(URL(string: "porridge://bowls")!)
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 10), "a link did not win over Today")
    }

    /// The To-dos tab lists the open to-dos (owner revision of 2026-11-27: a tab of its own, no badge; before, the
    /// Inbox tab's To-dos side), and the Weekly Review opens from Today's bar as a page with a back pill (no sheet).
    func testToDosTabAndWeeklyReviewPageInToday() {
        let app = launch(["-seedTodos", unique("Card")])
        app.openTodos()
        XCTAssertTrue(app.staticTexts["Overdue"].firstMatch.waitForExistence(timeout: 10), "the To-dos tab shows no open to-dos")
        XCTAssertTrue(app.tab("To-dos").isSelected, "To-dos is not chosen")
        // Owner: no count on the tab; the list's section heads keep theirs.
        XCTAssertEqual(app.tab("To-dos").value as? String ?? "", "", "the To-dos tab has a badge")
        XCTAssertTrue(app.headTitled("To-dos"), "the head is not named To-dos")
        screenshot("todos-tab", app)
        app.openTab("Inbox")
        XCTAssertTrue(app.buttons["InboxTriage"].waitForExistence(timeout: 5), "the Inbox has no Triage")
        XCTAssertTrue(app.headTitled("Inbox"), "the head is not named Inbox")

        app.openTab("Today")
        let review = app.buttons["TodayWeeklyReview"]
        XCTAssertTrue(review.waitForExistence(timeout: 10), "no Weekly Review in Today's bar")
        review.tap()
        XCTAssertTrue(app.staticTexts["This Week"].waitForExistence(timeout: 5), "the Weekly Review did not open")
        XCTAssertTrue(app.tab("Today").isSelected, "the Weekly Review left Today")
        XCTAssertFalse(app.buttons["Done"].exists, "the Weekly Review is still a sheet")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5), "Back did not return to Today")
    }

    /// An empty Inbox says so and keeps its row on top of Bowls (so it is found); neither Bowls nor To-dos shows a "0".
    func testEmptyInboxSaysSo() {
        let app = launch(["-emptyStore", "YES"])
        app.openTab("Inbox")
        XCTAssertTrue(app.staticTexts["Inbox Empty"].waitForExistence(timeout: 10), "the empty Inbox says nothing")
        XCTAssertEqual(app.tab("Bowls").value as? String ?? "", "", "a 0 on Bowls")
        // Back to Bowls: the Inbox's row is still there.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["BowlsInbox"].waitForExistence(timeout: 5), "an empty Inbox has no row on Bowls")
        XCTAssertEqual(app.openTodos().value as? String ?? "", "", "a 0 on To-dos")
        app.openTab("Inbox")
        screenshot("inbox-empty", app)
    }

    /// The chat's keyboard goes away: with a tap in the conversation, and after sending. (A drag down through it:
    /// `testTheKeyboardGoesAwayWithADragDown`.)
    func testChatKeyboardCanBeDismissed() throws {
        let app = launch(["-seedEntryKinds", "YES", "-chatStub", "YES"])
        app.openTab("Chat")
        let field = app.textFields["ChatField"].exists ? app.textFields["ChatField"] : app.textViews["ChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no chat field")
        if app.buttons["New Chat"].firstMatch.exists { app.buttons["New Chat"].firstMatch.tap() }
        let keyboard = app.keyboards.firstMatch
        let conversation = app.descendants(matching: .any)["ChatConversation"].firstMatch

        // A tap in the conversation.
        field.tap()
        try skipWithoutSoftwareKeyboard(app)
        screenshot("chat-keyboard-open", app)
        XCTAssertTrue(conversation.exists, "no conversation area")
        // In the conversation's margin, above the field: nothing there to press.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: field.frame.minY - 30)).tap()
        XCTAssertTrue(app.waitForKeyboardGone(), "a tap in the conversation left the keyboard up")
        screenshot("chat-keyboard-dismissed", app)

        // Sending: the answer is not covered by the keyboard.
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let question = "worktop colour \(UUID().uuidString.prefix(4))"
        app.typeChecked(question, into: field)
        app.tapSendWhenAboveTheKeyboard()
        XCTAssertTrue(app.waitForKeyboardGone(), "sending left the keyboard over the answer")
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 10), "the question is not in the chat")
    }

    /// The keyboard goes away with a drag down: through the chat's conversation, and through the search's results
    /// into the keyboard (both lists let go of it interactively). A gesture of the on-screen keyboard: skipped where the
    /// simulator shows none (a hardware keyboard connected). The simulator now and then ends a fast drag before the list
    /// follows it, so a drag that left the keyboard is made once more, the same way; a list that does not let go of
    /// the keyboard at all still fails.
    func testTheKeyboardGoesAwayWithADragDown() throws {
        let app = launch(["-seedEntryKinds", "YES", "-chatStub", "YES"])
        app.openTab("Chat")
        let field = app.textFields["ChatField"].exists ? app.textFields["ChatField"] : app.textViews["ChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no chat field")
        if app.buttons["New Chat"].firstMatch.exists { app.buttons["New Chat"].firstMatch.tap() }
        let keyboard = app.keyboards.firstMatch
        field.tap()
        try skipWithoutSoftwareKeyboard(app)
        let question = "worktop colour \(UUID().uuidString.prefix(4))"
        app.typeChecked(question, into: field)
        app.tapSendWhenAboveTheKeyboard()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 10), "the question is not in the chat")
        _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From your notes' OR label BEGINSWITH 'I found nothing'")).firstMatch.waitForExistence(timeout: 90)

        // A drag down through the conversation.
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for _ in 0..<2 where app.keyboardIsUp {
            // Down into the keyboard, as the conversation lets go of it interactively (400 pt from the question stayed
            // above it on a large iPhone).
            let text = app.staticTexts[question]
            let top = text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: max(400, keyboard.frame.midY - text.frame.midY))))
            _ = app.waitForKeyboardGone(timeout: 4)
        }
        XCTAssertFalse(app.keyboardIsUp, "a drag down through the conversation left the keyboard up")

        // Back to Search: a drag through the results.
        app.openTab("Search")
        let search = app.textFields["SearchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        app.typeChecked("kitchen", into: search, replacing: true)
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let ask = app.buttons["SearchAsk"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        // The phone lets go of the keyboard interactively: the drag goes down into the keyboard (300 pt from the Ask
        // row stayed above it on a large iPhone).
        for _ in 0..<2 where app.keyboardIsUp {
            let below = ask.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let into = max(300, keyboard.frame.midY - ask.frame.midY)
            below.press(forDuration: 0.05, thenDragTo: below.withOffset(CGVector(dx: 0, dy: into)))
            _ = app.waitForKeyboardGone(timeout: 4)
        }
        XCTAssertFalse(app.keyboardIsUp, "a drag through the search results left the keyboard up")
        app.buttons["Clear Text"].tap()
    }

    /// Skips a test about the on-screen keyboard where a tap in a field brings none (the simulator with a hardware
    /// keyboard connected).
    private func skipWithoutSoftwareKeyboard(_ app: XCUIApplication) throws {
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) {
            throw XCTSkip("No on-screen keyboard: the simulator has a hardware keyboard connected (I/O › Keyboard › Connect Hardware Keyboard).")
        }
    }
}
