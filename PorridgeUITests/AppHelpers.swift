import XCTest

extension XCTestCase {
    /// The app without onboarding and without sync, so a run stays on this simulator.
    func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO"]
        app.launch()
        return app
    }

    /// Where the screenshot tests write their pictures: `SHOTS_DIR` (set as `TEST_RUNNER_SHOTS_DIR=<folder>` for
    /// `xcodebuild`), else the stage's default folder. Pictures are written only when the folder exists.
    func shotsFolder(default path: String) -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? path)
    }

    /// A title no earlier run left behind.
    func unique(_ prefix: String) -> String {
        "\(prefix) \(UUID().uuidString.prefix(8))"
    }
}

extension XCUIApplication {
    var titleField: XCUIElement { textViews["Title"].exists ? textViews["Title"] : textFields["Title"] }

    /// The body of the open note: one native text view.
    var bodyEditor: XCUIElement { textViews.matching(NSPredicate(format: "label != 'Title'")).firstMatch }

    /// Presses a button of the alert that is up. With the on-screen keyboard the alert is still moving when it is
    /// first pressed, and the press can miss: it is pressed again while the alert stays.
    func confirmAlert(_ button: String) {
        let alert = alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "alert missing")
        for _ in 0..<3 where alert.exists {
            alert.buttons[button].tap()
            if alert.waitForNonExistence(timeout: 3) { return }
        }
        XCTAssertFalse(alert.exists, "alert did not close")
    }

    /// Every open to-do: the To-dos tab (owner revision of 2026-11-27; before, the Inbox tab's To-dos side). Returns
    /// the tab.
    @discardableResult
    func openTodos() -> XCUIElement {
        openTab("To-dos")
        return tab("To-dos")
    }

    /// Recently Deleted: the trash pill in the Bowls bar pushes it as a page with a back pill (owner revision 10).
    func openRecentlyDeleted() {
        openTab("Bowls")
        let trash = buttons["BowlsTrash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 10), "no trash pill in the Bowls bar")
        trash.tap()
        XCTAssertTrue(staticTexts["Recently Deleted"].firstMatch.waitForExistence(timeout: 5), "Recently Deleted did not open")
    }

    /// The archived bowls: the row Archive, the last section of the Bowls side, pushes them as a page (owner
    /// revision 10).
    func openArchive() {
        openTab("Bowls")
        let row = buttons["BowlsArchive"]
        XCTAssertTrue(reveal(row), "no Archive row at the end of Bowls")
        row.tap()
        XCTAssertTrue(buttons["Back"].firstMatch.waitForExistence(timeout: 5), "Archive did not open as a page")
    }

    /// "+" right of the tab bar (on an iPad the last pill of the bar).
    var addButton: XCUIElement {
        buttons.matching(identifier: "PlaceAdd").allElementsBoundByIndex.first { $0.exists && $0.isHittable }
            ?? buttons.matching(identifier: "PlaceAdd").firstMatch
    }

    /// "+" once it can be pressed (a menu or sheet that is still going away covers it for a moment), pressed; a
    /// press that came too early and opened nothing is repeated once. Returns whether the Add sheet is up.
    @discardableResult
    func tapAddWhenHittable(timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !(addButton.exists && addButton.isHittable) { usleep(200_000) }
        XCTAssertTrue(addButton.isHittable, "PlaceAdd is not hittable")
        addButton.tap()
        if navigationBars["Add"].waitForExistence(timeout: 3) { return true }
        if addButton.exists, addButton.isHittable { addButton.tap() }
        return navigationBars["Add"].waitForExistence(timeout: 5)
    }

    /// Settings: the gear in Search's bar (iPhone, iPad of compact width); it opens on Search's own stack.
    func openSettings() {
        openTab("Search")
        let gear = buttons["PlaceSettings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 30), "Search has no Settings gear")
        gear.tap()
    }

    /// One of the places' tabs: Today, Bowls, To-dos, Search. "Chat" is the chat page on Search's stack, from the
    /// round button right of the tab bar on Search (`PlaceOpenChat`; no Search | Chat switch, no Chat pill); "Inbox"
    /// the Inbox page on Bowls' stack, from its row on top of Bowls (owner, 2026-11-30: no Inbox tab).
    func openTab(_ name: String) {
        if name == "Chat" {
            openChat()
            return
        }
        if name == "Inbox" {
            openInbox()
            return
        }
        let button = tab(name)
        XCTAssertTrue(button.waitForExistence(timeout: 30), "tab \(name) missing")
        button.tap()
    }

    /// The app's tab bar (`PlaceTabBar`: drawn by the app since owner revision 6, not a system tab bar).
    var placeTabBar: XCUIElement {
        descendants(matching: .any).matching(identifier: "PlaceTabBar").firstMatch
    }

    /// A tab of the app's tab bar by its place: Today, Bowls, To-dos, Search ("Add" is "+" right of the bar).
    /// Found by its identifier ("TabTo-dos"); there is no "TabChat".
    /// Today shows the day `offset` days from the day it shows now (`shownOffset` days from today), as a user gets
    /// there without ‹ › (owner, 2026-11-29): a tap on the day in the week strip, the strip swiped a week on or back
    /// first when the day is in another week.
    func showTodayDay(_ offset: Int, from shownOffset: Int = 0) {
        let calendar = Calendar.current
        guard let day = calendar.date(byAdding: .day, value: shownOffset + offset, to: calendar.startOfDay(for: Date())) else { return }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let cell = buttons["TodayStripDay-" + formatter.string(from: day)]
        let strip = descendants(matching: .any)["TodayDayStrip"].firstMatch
        for _ in 0..<4 where !(cell.exists && cell.isHittable) {
            if offset > 0 { strip.swipeLeft() } else { strip.swipeRight() }
        }
        cell.tap()
    }

    /// The Inbox: Bowls' tab (a tap on it in front takes its stack back to Bowls), then the Inbox's row on top of it.
    func openInbox() {
        let bowls = tab("Bowls")
        XCTAssertTrue(bowls.waitForExistence(timeout: 30), "tab Bowls missing")
        bowls.tap()
        let row = buttons["BowlsInbox"]
        if !row.waitForExistence(timeout: 5) {
            // Bowls came to the front with a page on its stack (the Inbox, a bowl): a second tap takes it back to Bowls.
            bowls.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Bowls has no Inbox row")
        row.tap()
    }

    func tab(_ name: String) -> XCUIElement {
        name == "Add" ? buttons["PlaceAdd"] : buttons["Tab" + name]
    }

    /// The chat page: the round button right of the tab bar on Search (`PlaceOpenChat`) pushes it onto Search's stack.
    /// From the chat page itself (the Search tab in front with the chat on it) the tab takes it back to Search first.
    /// With the keyboard up (something searched for) it covers the tab bar: the results are dragged down into it, which
    /// lets go of it (`.interactively`), as a user would.
    func openChat() {
        openTab("Search")
        if keyboards.firstMatch.exists {
            let from = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.1, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            XCTAssertTrue(keyboards.firstMatch.waitForNonExistence(timeout: 5), "dragging the results down kept the keyboard")
        }
        let chat = buttons["PlaceOpenChat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 30), "Search has no Chat button")
        chat.tap()
        XCTAssertTrue(chatPageShown(), "the chat page did not open")
    }

    /// Whether the chat page is in front (phone): its head says Chat or All Chats, the round button is no longer Chat.
    func chatPageShown(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !buttons["PlaceOpenChat"].exists, headTitled("Chat", timeout: 0) || headTitled("All Chats", timeout: 0) { return true }
            usleep(200_000)
        } while Date() < deadline
        return false
    }

    /// Whether the page's head is titled `name`: the phone's bar (`ChromeBar`, above the tab bar), on an iPad of
    /// regular width the list column's navigation bar.
    func headTitled(_ name: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if navigationBars[name].exists { return true }
            let top = placeTabBar.exists ? placeTabBar.frame.minY : .greatestFiniteMagnitude
            let texts = staticTexts.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            if texts.contains(where: { $0.exists && $0.frame.maxY <= top + 1 }) { return true }
            usleep(200_000)
        } while Date() < deadline
        return false
    }

    /// The chat's Send, once the keyboard has come in and the field has risen above it, and pressed again if the press
    /// sent nothing (Send stays enabled while the question is still in the field). With the largest text sizes the
    /// keyboard exists below the screen's edge for a moment while it comes in: a press then lands where Send was
    /// before the bar moved up, and the question is never sent.
    func tapSendWhenAboveTheKeyboard() {
        let send = buttons["ChatSend"]
        let keyboard = keyboards.firstMatch
        let bottom = windows.firstMatch.frame.maxY
        for _ in 0..<3 {
            let deadline = Date().addingTimeInterval(5)
            var last = CGRect.null
            while Date() < deadline, send.exists {
                let frame = send.frame
                let settled = !keyboard.exists || (keyboard.frame.minY < bottom - 1 && frame.maxY <= keyboard.frame.minY + 1)
                if settled, frame == last { break }
                last = frame
                usleep(250_000)
            }
            send.tap()
            // Sent: the field is empty and Send disabled while the answer comes.
            let sent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == false"), object: send)
            if XCTWaiter().wait(for: [sent], timeout: 3) == .completed { return }
        }
    }

    /// All Chats on the chat page: from an open conversation the bar's back pill goes to the chat's start, whose
    /// Recent Chats card leads to All Chats (owner revision 6: no list pill in the bar any more).
    func openAllChats() {
        let all = buttons["RecentAllChats"]
        for _ in 0..<2 where !all.waitForExistence(timeout: 2) {
            let back = buttons["Back"].firstMatch
            if back.exists { back.tap() }
        }
        XCTAssertTrue(all.waitForExistence(timeout: 5), "All Chats missing in Recent Chats")
        all.tap()
    }

    /// One of the choices of the Add sheet ("+" in the bar): Note, To-do, Meeting, Link, Photo or File, New Bowl…
    /// ("Bowl" stands for New Bowl…).
    func create(_ option: String) {
        // An alert that is still going away has a "Create" of its own.
        _ = alerts.firstMatch.waitForNonExistence(timeout: 5)
        // The round button right of the tab bar hides only while choosing several; on an open note it is Record
        // (`PlaceRecord`), so the list is first.
        if buttons["PlaceRecord"].exists, buttons["Back"].firstMatch.exists {
            buttons["Back"].firstMatch.tap()
            _ = buttons["PlaceRecord"].waitForNonExistence(timeout: 5)
        }
        // On To-dos the round button is New To-do (`PlaceNewTodo`): the same new to-do as the Add sheet's To-do.
        let newTodo = buttons["PlaceNewTodo"]
        if option == "To-do", newTodo.exists, newTodo.isHittable {
            newTodo.tap()
            return
        }
        // Elsewhere it may be New To-do, Record Meeting (Today during an appointment) or New Chat: the Inbox always
        // has "+".
        var plus = addButton
        if !(plus.waitForExistence(timeout: 5) && plus.isHittable) {
            openTab("Inbox")
            plus = addButton
        }
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "plus button missing")
        plus.tap()
        XCTAssertTrue(navigationBars["Add"].waitForExistence(timeout: 10), "the Add sheet did not open")
        let label = option == "Bowl" ? "New Bowl…" : option
        let choice = buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        // The sheet opens at half height: rows further down appear once it is scrolled.
        for _ in 0..<4 where !(choice.waitForExistence(timeout: 2) && choice.isHittable) {
            collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(label) missing in the Add sheet")
        choice.tap()
    }

    func newNote(title: String? = nil) {
        create("Note")
        XCTAssertTrue(waitForTitleField(), "note did not open")
        if let title {
            titleField.tap()
            titleField.typeText(title)
        }
    }

    func waitForTitleField(timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if titleField.exists { return true }
            usleep(200_000)
        }
        return false
    }

    /// Details of the open entry: "Details" at the end of the meta line under the title (the sheet opens at its top).
    func openDetails() {
        let details = buttons["Details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 10), "Details missing in the head of the entry")
        details.tap()
        XCTAssertTrue(navigationBars["Details"].waitForExistence(timeout: 5), "Details did not open")
    }

    /// Closes the Details sheet.
    func closeDetails() {
        navigationBars["Details"].buttons["Done"].tap()
        XCTAssertTrue(navigationBars["Details"].waitForNonExistence(timeout: 5), "Details did not close")
    }

    func goBack() {
        buttons["Back"].firstMatch.tap()
        // The list is back once the entry's title is gone and the round button is the place's own again (on the entry
        // it is Record): "+", on Search Chat, on To-dos New To-do, on Today Record Meeting while one is near.
        _ = titleField.waitForNonExistence(timeout: 10)
        XCTAssertTrue(placeButton.waitForExistence(timeout: 10), "list missing after going back")
    }

    /// The round button right of the tab bar as a place shows it (`TabBarAction`): "+" (`PlaceAdd`), Chat on Search
    /// (`PlaceOpenChat`), New To-do on To-dos (`PlaceNewTodo`) or Record Meeting on Today; not the note's Record.
    var placeButton: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier IN %@", ["PlaceAdd", "PlaceOpenChat", "PlaceNewTodo", "PlaceRecordMeeting"])).firstMatch
    }

    /// Earlier runs leave notes behind, so a new row can be below the fold.
    func reveal(_ element: XCUIElement) -> Bool {
        for _ in 0..<25 where !element.exists { swipeUp() }
        guard element.waitForExistence(timeout: 5) else { return false }
        for _ in 0..<4 where !element.isHittable { swipeUp() }
        return true
    }

    /// `reveal`, then a tap once the row stays put: with the largest text sizes a list can still be moving after the
    /// swipes and the row found a moment ago is gone again. Tried three times; returns whether it was tapped.
    @discardableResult
    func revealAndTap(_ element: XCUIElement) -> Bool {
        for _ in 0..<3 {
            guard reveal(element) else { return false }
            usleep(500_000)
            if element.exists, element.isHittable {
                element.tap()
                return true
            }
        }
        return false
    }

    /// Moves `element` up out from under the app's tab bar (`PlaceTabBar`, drawn over the bottom of the page): XCUITest
    /// counts an element covered by it as hittable and does not scroll it, and the tap then lands on the bar. On a
    /// 375 pt phone with ten recent searches Search's tag chips start right there. Dragged slowly by a short way, so
    /// the page does not fling past it; returns whether it ends above the bar.
    @discardableResult
    func moveAboveTabBar(_ element: XCUIElement) -> Bool {
        func covered() -> Bool { placeTabBar.exists && element.frame.maxY > placeTabBar.frame.minY }
        for _ in 0..<6 where covered() {
            let middle = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -120)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return !covered()
    }

    /// Same upwards: for a row that moved to the top of the list.
    func revealAbove(_ element: XCUIElement) -> Bool {
        for _ in 0..<12 where !element.isHittable { swipeDown() }
        return element.isHittable
    }

    func search(for text: String) {
        openTab("Search")
        let field = textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "search field missing")
        field.tap()
        field.typeText(text)
    }

    /// Replaces the text in the open search.
    func searchAgain(for text: String) {
        let field = textFields["SearchField"]
        // A tap in the results puts the keyboard away (opening one, scrolling): then the field is emptied and takes
        // the keyboard back.
        if !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) {
            let clear = buttons["Clear Text"]
            if clear.exists { clear.tap() }
            field.tap()
            _ = keyboards.firstMatch.waitForExistence(timeout: 5)
            field.typeText(text)
            return
        }
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + text)
    }

    /// A row of the search page. The list the search was opened from can stay in the hierarchy behind the page, so
    /// the row that can be pressed is the one.
    func searchResult(_ title: String, timeout: TimeInterval = 10) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for row in staticTexts.matching(identifier: title).allElementsBoundByIndex where row.exists && row.isHittable {
                return row
            }
            usleep(200_000)
        } while Date() < deadline
        return nil
    }
}
