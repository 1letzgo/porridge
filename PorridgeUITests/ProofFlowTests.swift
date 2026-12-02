import XCTest

/// Proofs on the running app of what unit tests cover only in parts (owner, 2026-11-28): the to-do reminder's real
/// notification and its actions, the shortcut "Add To-do" run in the app, the editor's menus and keyboard shortcuts on
/// an iPad, the round button in dark mode, Record from a note without microphone access. Pictures and texts go to
/// `SHOTS_DIR` (set as `TEST_RUNNER_SHOTS_DIR=<folder>`) when that folder exists.
final class ProofFlowTests: XCTestCase {
    private lazy var folder = shotsFolder(default: "/tmp/porridge-proof-shots")

    override func setUp() {
        continueAfterFailure = false
    }

    private func shoot(_ name: String, _ screenshot: XCUIScreenshot = XCUIScreen.main.screenshot()) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func note(_ name: String, _ text: String) {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? text.write(to: folder.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES"] + extra
        app.launch()
        return app
    }

    /// Back from an entry or the Logbook (on the To-dos page the round button is New To-do, not "+").
    private func back(_ app: XCUIApplication) {
        app.buttons["Back"].firstMatch.tap()
        _ = app.titleField.waitForNonExistence(timeout: 10)
        sleep(1)
    }

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    // MARK: A. A to-do's reminder

    /// The banner of a reminder, looked for on the Home Screen, else in the Notification Center (a banner goes away
    /// after a few seconds).
    private func notification(_ title: String, timeout: TimeInterval) -> XCUIElement? {
        let board = springboard
        let match = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        if match.waitForExistence(timeout: timeout) { return match }
        // The Notification Center: dragged down from the top left.
        let start = board.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.005))
        start.press(forDuration: 0.1, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)))
        return match.waitForExistence(timeout: 5) ? match : nil
    }

    /// Long press on the notification, then the action.
    private func perform(_ action: String, on banner: XCUIElement) {
        banner.press(forDuration: 1.2)
        let button = springboard.buttons[action]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the notification has no \(action)")
        shoot("A-actions-\(action.replacingOccurrences(of: " ", with: "-"))")
        button.tap()
    }

    private func time(inMinutes minutes: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date().addingTimeInterval(TimeInterval(minutes * 60)))
    }

    /// A to-do with a reminder in two minutes, made on its page with the time in its title, asks for notifications; in
    /// the background its notification comes and its Mark as Done ticks it. A seeded one's notification, tapped,
    /// opens it; a repeating one's Mark as Done moves it to tomorrow.
    func testTodoReminderNotificationAndItsActions() throws {
        let prefix = unique("RemA")
        let app = launch(["-liveTodoReminders", "YES", "-seedReminderTodos", prefix, "-seedReminderMinutes", "4"])
        var log = "start \(Date())\n"
        let monitor = addUIInterruptionMonitor(withDescription: "notifications") { alert in
            for title in ["Allow", "Erlauben"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        defer { removeUIInterruptionMonitor(monitor) }

        // New To-do, the round button on the To-dos page.
        app.openTodos()
        let newTodo = app.buttons["PlaceNewTodo"]
        XCTAssertTrue(newTodo.waitForExistence(timeout: 30), "no New To-do on the To-dos page")
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "the to-do did not open")
        app.titleField.tap()
        let typed = "\(prefix) done at \(time(inMinutes: 2))"
        app.titleField.typeText(typed + "\n")
        log += "typed \(typed.debugDescription)\n"
        // The permission dialog is the system's (SpringBoard).
        // The simulator's language may be German ("Erlauben").
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Erlauben"])).firstMatch
        if allow.waitForExistence(timeout: 8) {
            shoot("A-permission")
            allow.tap()
            log += "permission dialog: Allow tapped\n"
        } else {
            log += "permission dialog: none (already decided)\n"
        }
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Today'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the time in the title made no reminder today")
        log += "chip: \(chip.label)\n"
        shoot("A-todo-with-reminder")

        XCUIDevice.shared.press(.home)
        let doneTitle = "\(prefix) done"
        guard let first = notification(doneTitle, timeout: 200) else {
            note("A-log", log)
            return XCTFail("no notification for \(doneTitle)")
        }
        log += "notification at \(Date()): \(first.label)\n"
        shoot("A-notification")
        perform("Mark as Done", on: first)
        log += "Mark as Done tapped at \(Date())\n"
        sleep(3)

        // The second: a tap opens the to-do.
        let tapTitle = "\(prefix) tap"
        guard let second = notification(tapTitle, timeout: 200) else {
            note("A-log", log)
            return XCTFail("no notification for \(tapTitle)")
        }
        log += "notification at \(Date()): \(second.label)\n"
        second.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "a tap did not bring the app")
        XCTAssertTrue(app.waitForTitleField(timeout: 10), "a tap did not open an entry")
        let opened = (app.titleField.value as? String) ?? ""
        log += "tap opened: \(opened.debugDescription)\n"
        XCTAssertEqual(opened, tapTitle, "a tap opened another entry")
        shoot("A-tap-opened")

        // The first is done: not on the To-dos page, in the Logbook.
        back(app)
        app.openTodos()
        XCTAssertTrue(app.cells.containing(.staticText, identifier: tapTitle).firstMatch.waitForExistence(timeout: 5), "the open to-do is missing")
        XCTAssertFalse(app.cells.containing(.staticText, identifier: doneTitle).firstMatch.exists, "Mark as Done left the to-do open")
        app.buttons["TodosLogbook"].firstMatch.tap()
        XCTAssertTrue(app.cells.containing(.staticText, identifier: doneTitle).firstMatch.waitForExistence(timeout: 5), "the done to-do is not in the Logbook")
        log += "Logbook has \(doneTitle)\n"
        shoot("A-logbook-done")
        back(app)

        // The third: a repeating one's Mark as Done moves it on to tomorrow.
        XCUIDevice.shared.press(.home)
        let repeatTitle = "\(prefix) repeating"
        guard let third = notification(repeatTitle, timeout: 200) else {
            note("A-log", log)
            return XCTFail("no notification for \(repeatTitle)")
        }
        log += "notification at \(Date()): \(third.label)\n"
        perform("Mark as Done", on: third)
        sleep(3)
        app.activate()
        app.openTodos()
        let row = app.cells.containing(.staticText, identifier: repeatTitle).firstMatch
        XCTAssertTrue(app.reveal(row), "the repeating to-do is not open any more")
        log += "repeating row: \(row.label)\n"
        let labels = row.staticTexts.allElementsBoundByIndex.map(\.label)
        log += "repeating row texts: \(labels)\n"
        // The day stands in the head of the row's block (`AgendaBlockHead`, "Tomorrow 1"), not in the row (f3f63b6):
        // the nearest head above the row (a pinned one included) is the block "Tomorrow".
        let heads = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'AgendaBlock-'")).allElementsBoundByIndex
        let above = heads.filter { $0.frame.minY <= row.frame.minY }.max { $0.frame.minY < $1.frame.minY }
        log += "repeating row's block: \(above?.identifier ?? "none") of \(heads.map(\.identifier))\n"
        shoot("A-repeating-next")
        note("A-log", log)
        XCTAssertEqual(above?.identifier, "AgendaBlock-Tomorrow", "the repeating to-do is not due tomorrow: \(row.label) \(labels)")
    }

    // MARK: B. Add To-do

    /// "Add To-do" (`AddTodoIntent.perform()`) run in the app as the Shortcuts app runs it: the to-do is in the list.
    func testAddTodoShortcutAddsATodo() throws {
        let out = folder.appendingPathComponent("B-intent.txt").path
        let app = launch(["-proofAddTodo", "Proof shortcut call Mom tomorrow 3pm", "-proofAddTodoOut", out])
        app.openTodos()
        let row = app.cells.containing(NSPredicate(format: "label CONTAINS 'Proof shortcut call Mom'")).firstMatch
        let found = app.reveal(row)
        shoot("B-todos-page")
        XCTAssertTrue(found, "the shortcut's to-do is not on the To-dos page")
        note("B-row", "row: \(row.label)\ntexts: \(row.staticTexts.allElementsBoundByIndex.map(\.label))")
        shoot("B-todos-page")
        row.tap()
        XCTAssertTrue(app.waitForTitleField(), "the to-do did not open")
        sleep(1)
        shoot("B-todo-page")
    }

    // MARK: C. iPad editor menus and shortcuts

    private func probe(_ app: XCUIApplication) -> String {
        let element = app.descendants(matching: .any)["EditorMarkdownProbe"]
        return (element.value as? String) ?? "-"
    }

    private func visibleButtons(_ app: XCUIApplication) -> [String] {
        let shown: [XCUIElement] = app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
        let pairs: [(CGRect, String)] = shown.map { ($0.frame, $0.label) }
        let sorted = pairs.sorted { (a: (CGRect, String), b: (CGRect, String)) -> Bool in
            a.0.minY == b.0.minY ? a.0.minX < b.0.minX : a.0.minY < b.0.minY
        }
        return sorted.map { (pair: (CGRect, String)) -> String in "\(pair.1) @\(Int(pair.0.minX)),\(Int(pair.0.minY))" }
    }

    func testEditorMenusAndShortcutsOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        let app = launch(["-editorProbe", "YES"])
        app.newNote(title: unique("Shortcuts"))
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        app.typeText("Bold me")
        var log = ""

        let format = app.buttons["Format"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 5), "no Aa menu")
        format.tap()
        _ = app.buttons["Bold"].waitForExistence(timeout: 5)
        usleep(700_000)
        shoot("C-format-menu")
        log += "Aa menu:\n" + visibleButtons(app).joined(separator: "\n") + "\n\n"
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        if app.buttons["Bold"].exists { format.tap() }
        usleep(500_000)

        let insert = app.buttons["Insert"].firstMatch
        insert.tap()
        _ = app.buttons["EditorAddLink"].waitForExistence(timeout: 5)
        usleep(700_000)
        shoot("C-insert-menu")
        log += "Insert menu:\n" + visibleButtons(app).joined(separator: "\n") + "\n\n"
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        if app.buttons["EditorAddLink"].exists { insert.tap() }
        usleep(500_000)

        // ⌘B on the line selected.
        editor.tap()
        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: .command)
        app.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [.command, .shift])
        app.typeKey("b", modifierFlags: .command)
        usleep(800_000)
        log += "after ⌘B: \(probe(app).debugDescription) shown \((editor.value as? String ?? "").debugDescription)\n"
        // ⌘U on a new line selected.
        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: .command)
        app.typeText("\nUnder me")
        app.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [.command, .shift])
        app.typeKey("u", modifierFlags: .command)
        usleep(800_000)
        log += "after ⌘U: \(probe(app).debugDescription)\n"
        // ⇧⌘7 on a new line: a numbered list.
        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: .command)
        app.typeText("\nItem one")
        app.typeKey("7", modifierFlags: [.command, .shift])
        usleep(800_000)
        log += "after ⇧⌘7: \(probe(app).debugDescription) shown \((editor.value as? String ?? "").debugDescription)\n"
        shoot("C-after-shortcuts")
        // ⌥⌘K: the link sheet.
        app.typeKey("k", modifierFlags: [.command, .option])
        let text = app.textFields["LinkText"]
        let sheet = text.waitForExistence(timeout: 5)
        log += "after ⌥⌘K: link sheet \(sheet)\n"
        if sheet { shoot("C-link-sheet") }
        note("C-log", log)
        let markdown = probe(app)
        XCTAssertTrue(markdown.contains("**Bold me**"), "⌘B did not make bold: \(markdown)")
        // Bold goes on as typed after ⌘B (the typing attributes at the end of the bold line), so the next lines are bold
        // too: `**<u>Under me</u>**`, `1. **Item one**`.
        XCTAssertTrue(markdown.contains("<u>Under me</u>"), "⌘U did not underline: \(markdown)")
        XCTAssertTrue(markdown.contains("\n1. ") && markdown.contains("Item one"), "⇧⌘7 did not number: \(markdown)")
        XCTAssertTrue(sheet, "⌥⌘K opened no link sheet")
    }

    // MARK: D. Dark mode (the simulator set to dark before the run)

    func testDarkTodosAndSearchButtons() throws {
        let prefix = unique("Dark")
        let app = launch(["-seedTodos", prefix, "-seedTodoCount", "0"])
        app.openTodos()
        let newTodo = app.buttons["PlaceNewTodo"]
        XCTAssertTrue(newTodo.waitForExistence(timeout: 10), "no New To-do button on the To-dos page")
        sleep(1)
        shoot("D-todos-dark")
        let todoInfo = "New To-do: \(newTodo.label) \(newTodo.frame)"
        app.openTab("Search")
        let plus = app.buttons["PlaceAdd"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "no + on Search")
        sleep(1)
        shoot("D-search-dark")
        note("D-log", "\(todoInfo)\n+: \(plus.label) \(plus.frame)")
    }

    // MARK: F. Record from a note without the microphone

    /// The microphone is refused (`simctl privacy revoke microphone` before the run): Record on a note says so, the
    /// button stays Record, the note stays usable.
    func testRecordFromANoteWithoutTheMicrophone() throws {
        let app = launch([])
        let title = unique("Rec")
        app.newNote(title: title)
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        editor.typeText("Words before recording")
        let done = app.buttons["EditorDone"]
        for _ in 0..<3 where done.exists {
            done.tap()
            if done.waitForNonExistence(timeout: 3) { break }
        }
        // A tap into the text and typing, without Record: where the cursor goes. A tap at the middle of the text view
        // (far below the one line) and a tap just under the line.
        var log = "editor frame \(editor.frame)\n"
        editor.tap()
        editor.typeText(" mid")
        log += "without Record, tap at the middle and type: \((editor.value as? String ?? "").debugDescription)\n"
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 50)).tap()
        editor.typeText(" low")
        log += "without Record, tap under the line and type: \((editor.value as? String ?? "").debugDescription)\n"
        for _ in 0..<3 where done.exists {
            done.tap()
            if done.waitForNonExistence(timeout: 3) { break }
        }
        let record = app.buttons["PlaceRecord"]
        XCTAssertTrue(record.waitForExistence(timeout: 10), "no Record on the note")
        log += "before: \(record.label)\n"
        shoot("F-before")
        record.tap()
        let alert = app.alerts.firstMatch
        let shown = alert.waitForExistence(timeout: 5)
        log += "alert: \(shown ? alert.label : "none") \(shown ? alert.staticTexts.allElementsBoundByIndex.map(\.label).description : "")\n"
        shoot("F-after-tap")
        if shown { alert.buttons.firstMatch.tap() }
        XCTAssertTrue(record.waitForExistence(timeout: 5), "the button is gone")
        log += "after: \(record.label) hittable=\(record.isHittable)\n"
        // Still usable: typing goes on, back to the list works.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 50)).tap()
        editor.typeText(" and after")
        log += "after Record, tap and type: \((editor.value as? String ?? "").debugDescription)\n"
        app.goBack()
        XCTAssertTrue(app.buttons["PlaceAdd"].waitForExistence(timeout: 10), "the list did not come back")
        shoot("F-back")
        note("F-log", log)
        XCTAssertEqual(record.exists, false)
    }
}
