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

    /// Settings: the gear in Today's bar (iPhone, iPad of compact width), where the Weekly Review was (owner,
    /// 2026-12-01); it opens on Today's own stack.
    func openSettings() {
        // An iPad of regular width: the gear in the sidebar's bottom bar (Settings as a sheet).
        if usesSidebar() {
            let gear = buttons["SidebarSettings"].firstMatch
            revealSidebar(showing: gear)
            XCTAssertTrue(gear.waitForExistence(timeout: 10), "the sidebar has no Settings gear")
            gear.tap()
            return
        }
        openTab("Today")
        let gear = buttons["PlaceSettings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 30), "Today has no Settings gear")
        gear.tap()
    }

    /// One of the places' tabs: Today, Bowls, To-dos, Search. "Chat" is the chat page on Search's stack (`openChat`;
    /// no Search | Chat switch, no Chat pill, and since 2026-12-01 Search's round button is "+" again); "Inbox"
    /// the Inbox page on Bowls' stack, from its row on top of Bowls (owner, 2026-11-30: no Inbox tab).
    func openTab(_ name: String) {
        if name == "Chat" {
            openChat()
            return
        }
        // An iPad of regular width has no tab bar: the places (the Inbox too) are rows of the sidebar.
        if usesSidebar() {
            let row = sidebarRow(name)
            revealSidebar(showing: row)
            XCTAssertTrue(row.waitForExistence(timeout: 10), "sidebar row \(name) missing")
            row.tap()
            return
        }
        if name == "Inbox" {
            openInbox()
            return
        }
        let button = tab(name)
        XCTAssertTrue(button.waitForExistence(timeout: 30), "tab \(name) missing")
        // On a phone the keyboard covers the tab bar: a tap there reached a key ("kitchen" became "kitchenN" on a
        // 375 pt phone, found by the full test run on 7c39e3d, 2026-12-01). It is put away first, as a user would.
        if keyboardCovers(button) {
            XCTAssertTrue(dismissKeyboardByDragging(), "the keyboard stays over the tab bar")
        }
        button.tap()
    }

    /// Whether the on-screen keyboard is up: an element of it on the screen. Gone, it can stay in the hierarchy for a
    /// while below the screen's edge (seen on a 390 pt phone: "Keyboard at {{0, 888}, …}" on a screen 844 pt high).
    var keyboardIsUp: Bool {
        let keyboard = keyboards.firstMatch
        return keyboard.exists && keyboard.frame.minY < windows.firstMatch.frame.maxY - 1
    }

    /// Waits until the keyboard is gone (`keyboardIsUp`); returns whether it went.
    func waitForKeyboardGone(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !keyboardIsUp { return true }
            usleep(200_000)
        } while Date() < deadline
        return !keyboardIsUp
    }

    /// Whether the on-screen keyboard is up and over `element`.
    func keyboardCovers(_ element: XCUIElement) -> Bool {
        guard keyboardIsUp, element.exists else { return false }
        return keyboards.firstMatch.frame.intersects(element.frame)
    }

    /// Puts the keyboard away by dragging the page down into it (the app's lists and the chat let go of it
    /// interactively); dragged again from further up, then once more slowly, while it stays: a single fast drag in the
    /// simulator now and then ends before the list follows. Returns whether the keyboard is gone.
    @discardableResult
    func dismissKeyboardByDragging() -> Bool {
        let keyboard = keyboards.firstMatch
        guard keyboardIsUp else { return true }
        // Into the middle of the keyboard (the lists let go of it as the finger reaches it), not to the screen's
        // bottom edge, where the system takes the drag on a phone with a home indicator.
        let origin = coordinate(withNormalizedOffset: .zero)
        let width = windows.firstMatch.frame.width, height = windows.firstMatch.frame.height
        for start in [0.35, 0.25, 0.45] as [CGFloat] {
            let from = origin.withOffset(CGVector(dx: width / 2, dy: height * start))
            let end = max(keyboard.frame.midY, height * start + 200)
            from.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: width / 2, dy: end)))
            if waitForKeyboardGone(timeout: 3) { return true }
        }
        return !keyboardIsUp
    }

    /// Types `text` into `field` and checks what it holds afterwards: the simulator's keyboard now and then doubles
    /// a key or takes a key early; what went wrong is deleted and typed again (three times at most). `replacing`: the
    /// field's text before is removed first.
    func typeChecked(_ text: String, into field: XCUIElement, replacing: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        func value() -> String {
            let current = field.value as? String ?? ""
            return current == field.placeholderValue ? "" : current
        }
        let before = replacing ? "" : value()
        if replacing, !value().isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value().count))
        }
        field.typeText(text)
        // The field's value can lag behind the last keys for a moment.
        func settled() -> Bool {
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                if value() == before + text { return true }
                usleep(200_000)
            }
            return false
        }
        for _ in 0..<3 where !settled() {
            let wrong = value().count - before.count
            if wrong > 0 { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: wrong)) }
            field.typeText(text)
        }
        XCTAssertEqual(value(), before + text, "the field does not hold what was typed", file: file, line: line)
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

    /// The Inbox: Bowls' tab (a tap on it in front takes its stack back to Bowls), then the Inbox's row on top of it,
    /// scrolled back to where Bowls was left further down (the Archive row at its end, a long list): the list keeps
    /// where it was, and the row on top is then off the screen, or not made at all.
    func openInbox() {
        let bowls = tab("Bowls")
        XCTAssertTrue(bowls.waitForExistence(timeout: 30), "tab Bowls missing")
        bowls.tap()
        let row = buttons["BowlsInbox"]
        // Bowls itself is in front once its Sort is (a page on its stack has none).
        if !buttons["BowlSort"].waitForExistence(timeout: 5) {
            // Bowls came to the front with a page on its stack (the Inbox, a bowl): a second tap takes it back to Bowls.
            bowls.tap()
            XCTAssertTrue(buttons["BowlSort"].waitForExistence(timeout: 10), "Bowls did not come back to its list")
        }
        for _ in 0..<15 where !(row.exists && row.isHittable) {
            // Dragged down from the middle of the list, as a user scrolls back up.
            let middle = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 350)))
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Bowls has no Inbox row")
        XCTAssertTrue(row.isHittable, "the Inbox row is not on the screen")
        row.tap()
    }

    func tab(_ name: String) -> XCUIElement {
        name == "Add" ? buttons["PlaceAdd"] : buttons["Tab" + name]
    }

    /// A place's row in the iPad's sidebar (regular width): SidebarToday, SidebarInbox, SidebarTodos, SidebarBowls,
    /// SidebarSearch.
    func sidebarRow(_ name: String) -> XCUIElement {
        descendants(matching: .any)["Sidebar" + name.replacingOccurrences(of: "-", with: "").capitalized].firstMatch
    }

    /// The system's button that brings the split view's sidebar in where it is put away (an iPad window narrower than
    /// the three columns: portrait, a smaller window; its list column shows "Show Sidebar" in the bar).
    var showSidebarButton: XCUIElement {
        buttons.matching(NSPredicate(format: "label == 'Show Sidebar'")).firstMatch
    }

    /// Whether the places are the sidebar's rows (an iPad of regular width) rather than the app's tab bar; false on a
    /// phone. Three states, whichever shows first (at most `timeout`): the sidebar's rows, the tab bar (an iPad window
    /// of compact width), or the sidebar put away with only "Show Sidebar" (found by the test run on c9f83aa: the
    /// simulator started the app as an 834 × 667 window, the wait for a row or the tab bar ran out after 30 s).
    func usesSidebar(timeout: TimeInterval = 15) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if sidebarRow("Today").exists || showSidebarButton.exists { return true }
            if placeTabBar.exists { return false }
            usleep(200_000)
        } while Date() < deadline
        return false
    }

    /// iPad of regular width: brings the sidebar in with "Show Sidebar" when `element` (a row, the gear) is not on the
    /// screen because the sidebar is put away.
    func revealSidebar(showing element: XCUIElement) {
        if element.exists, element.isHittable { return }
        let show = showSidebarButton
        guard show.exists else { return }
        show.tap()
        _ = element.waitForExistence(timeout: 5)
        // The sidebar slides in: the row is there before it can be tapped.
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !element.isHittable { usleep(200_000) }
    }

    /// Search's field: the app's own (`SearchField`), on an iPad of regular width the system's in the navigation bar.
    func searchField(timeout: TimeInterval = 10) -> XCUIElement {
        let own = textFields["SearchField"]
        let system = searchFields.firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if own.exists { return own }
            if system.exists { return system }
            usleep(200_000)
        } while Date() < deadline
        return own
    }

    /// The chat: Search in its conversation state (owner, 2026-12-01: Chat and Search one page), here by
    /// `porridge://chat` opened by the system, as a widget or a shortcut does (`XCUIApplication.open` would start the
    /// app anew, and what it held, Search's text, would be gone).
    func openChat() {
        // The results dragged down into the keyboard first (`openTab` does so when the keyboard covers the tab).
        if keyboardIsUp {
            XCTAssertTrue(dismissKeyboardByDragging(), "dragging the results down kept the keyboard")
        }
        XCUIDevice.shared.system.open(URL(string: "porridge://chat")!)
        XCTAssertTrue(chatPageShown(timeout: 10), "the chat did not open")
    }

    /// Whether Search shows the chat (phone): its head says Chat (the conversation) or All Chats.
    func chatPageShown(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if headTitled("Chat", timeout: 0) || headTitled("All Chats", timeout: 0) { return true }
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

    /// "✦ Ask" in Search's field, once it can be pressed; asking puts the keyboard away.
    func tapAsk() {
        let ask = buttons["SearchAskButton"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "no Ask in the field")
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !ask.isHittable { usleep(200_000) }
        ask.tap()
        _ = waitForKeyboardGone()
    }

    /// Types `question` into Search's field (the search's or, on Follow-up and in the conversation, the question's)
    /// and asks it.
    func ask(_ question: String) {
        let field = textFields["SearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "search field missing")
        field.tap()
        typeChecked(question, into: field)
        tapAsk()
    }

    /// All Chats on Search: at the top of a conversation, or in "Recent" of the empty Search (the back pill goes to the
    /// results, an emptied field shows "Recent").
    func openAllChats() {
        let fromConversation = buttons["ConversationAllChats"]
        if fromConversation.waitForExistence(timeout: 2) {
            fromConversation.tap()
            return
        }
        let all = buttons["RecentAllChats"]
        for _ in 0..<3 where !all.waitForExistence(timeout: 2) {
            let back = buttons["Back"].firstMatch
            if back.exists {
                back.tap()
            } else if buttons["Clear Text"].exists {
                buttons["Clear Text"].tap()
                if keyboardIsUp { _ = dismissKeyboardByDragging() }
            }
        }
        XCTAssertTrue(all.waitForExistence(timeout: 5), "All Chats missing in Recent")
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
        // it is Record): "+", on To-dos New To-do, on Today Record Meeting while one is near.
        _ = titleField.waitForNonExistence(timeout: 10)
        XCTAssertTrue(placeButton.waitForExistence(timeout: 10), "list missing after going back")
    }

    /// The round button right of the tab bar as a place shows it (`TabBarAction`): "+" (`PlaceAdd`, on Search too),
    /// New To-do on To-dos (`PlaceNewTodo`) or Record Meeting on Today; not the note's Record.
    var placeButton: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier IN %@", ["PlaceAdd", "PlaceNewTodo", "PlaceRecordMeeting"])).firstMatch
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
        let field = searchField()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "search field missing")
        field.tap()
        typeChecked(text, into: field)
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
