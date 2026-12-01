import XCTest

final class NotesFeaturesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func typeInBody(_ app: XCUIApplication, _ text: String) {
        app.typeText(text)
        usleep(350_000)
    }

    /// Opens the editor's Insert menu: "Insert" pressed until its first item, Add Link… or Edit Link…, is there (a press
    /// right after typing, while the keyboard's suggestions still change, may open nothing; a second press on an open
    /// menu would close it, so it is pressed again only while no item shows).
    private func openInsertMenu(_ app: XCUIApplication) {
        let first = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", "EditorAddLink", ["Add Link…", "Edit Link…"])).firstMatch
        for _ in 0..<3 {
            app.buttons["Insert"].tap()
            if first.waitForExistence(timeout: 5) { return }
        }
        XCTFail("the Insert menu did not open")
    }

    /// An item of an open menu, scrolled to: a phone's menu over the keyboard is shorter than its items (Callout on a
    /// 375 pt phone), and items past its visible part are not there until it is scrolled. The editor's menus open
    /// upward from the bar, their first item lowest: what comes later is above, so the menu is dragged down first (it
    /// was swiped up, which moved nothing there), then up.
    private func menuItem(_ app: XCUIApplication, _ label: String, anchors: [String]) -> XCUIElement {
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        // On the screen whole, clear of its top edge (XCUITest may count an item under the status bar as not hittable).
        func shown() -> Bool {
            guard item.waitForExistence(timeout: 1.5) else { return false }
            let frame = item.frame, screen = app.windows.firstMatch.frame
            return item.isHittable || (frame.minY >= screen.minY + 20 && frame.maxY <= screen.maxY && frame.width > 0)
        }
        for attempt in 0..<6 where !shown() {
            guard let anchor = (anchors + [label]).map({ app.buttons[$0] }).first(where: { $0.exists && $0.frame.minY > 0 }) else { break }
            // Dragged slowly by a short way, so the menu does not fling past the item.
            let start = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let by: CGFloat = attempt < 3 ? 120 : -120
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: by)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return item
    }

    private static let insertAnchors = ["Divider", "Image from Files", "Photo", "Table", "Heading", "Link to Entry [[", "Add Link…", "Edit Link…"]

    func testListsContinueInTheEditor() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Plan\n")
        typeInBody(app, "- one\n")
        typeInBody(app, "two\n")
        // Return on the empty item ends the list.
        typeInBody(app, "\n")
        typeInBody(app, "after")
        let value = try XCTUnwrap(editor.value as? String)
        for line in ["Plan", "one", "two", "after"] {
            XCTAssertTrue(value.contains(line), "\(line) missing in: \(value)")
        }
        XCTAssertFalse(value.contains("- two"), "the list mark stays out of the text: \(value)")
        XCTAssertTrue(app.buttons["Checklist"].exists, "format bar missing")
    }

    /// The "Aa" menu's Undo takes back the new list item that Return made, and Redo brings it back.
    func testUndoInTheFormatMenu() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "- one\n")
        func bullets() -> Int { ((editor.value as? String) ?? "").filter { $0 == "•" }.count }
        XCTAssertEqual(bullets(), 2, "Return made no new item: \(editor.value ?? "")")
        app.buttons["Format"].tap()
        // In a menu the system's row of buttons keeps their titles, not always their identifiers.
        func menuButton(_ id: String, _ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", id, title)).firstMatch
        }
        let undo = menuButton("EditorUndo", "Undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Undo missing in the Format menu")
        undo.tap()
        XCTAssertEqual(bullets(), 1, "Undo left the new item: \(editor.value ?? "")")
        app.buttons["Format"].tap()
        let redo = menuButton("EditorRedo", "Redo")
        XCTAssertTrue(redo.waitForExistence(timeout: 5), "Redo missing in the Format menu")
        redo.tap()
        XCTAssertEqual(bullets(), 2, "Redo did not bring the item back: \(editor.value ?? "")")
    }

    /// `- [ ] ` and `1. [ ] ` typed with the keyboard make checklist items (their box, not "[ ]" as text), as the
    /// Checklist button does.
    func testABoxTypedAfterAListMarkIsAChecklist() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "- [ ] box\n")
        typeInBody(app, "\n1. [x] done")
        let value = editor.value as? String ?? ""
        XCTAssertFalse(value.contains("[ ]") || value.contains("[x]"), "the box stayed text: \(value.debugDescription)")
        XCTAssertTrue(value.contains("box") && value.contains("done") && value.filter { $0 == "\u{FFFC}" }.count >= 2, value.debugDescription)
    }

    /// "~~x~~" is struck through as its last "~" is typed (the marks go); the "Aa" menu has Strikethrough, Highlight
    /// and Code, and Code puts what is typed next in a code span.
    func testMarksFormatAsTheyAreTyped() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Plan ~~old~~ new")
        XCTAssertEqual(editor.value as? String, "Plan old new", "the marks stayed")
        app.buttons["Format"].tap()
        _ = app.buttons["Bold"].waitForExistence(timeout: 3)
        usleep(600_000)
        Self.shoot("format-menu")
        // The marks are two rows of the menu (Bold, Italic, Underline; Strikethrough, Highlight, Code); should the menu
        // still be taller than the screen, an item further down is scrolled to.
        func reveal(_ title: String) -> XCUIElement {
            let item = app.buttons[title]
            for _ in 0..<4 where !(item.waitForExistence(timeout: 1.5) && item.isHittable) {
                let anchors = ["Bold", "Italic", "Strikethrough", "Highlight", "Code", "Underline", "Body", "Bulleted List"]
                guard let anchor = anchors.map({ app.buttons[$0] }).first(where: { $0.exists && $0.isHittable }) else { break }
                anchor.swipeUp()
            }
            return item
        }
        for title in ["Strikethrough", "Highlight"] {
            XCTAssertTrue(reveal(title).exists, "\(title) missing in the Format menu")
        }
        let code = reveal("Code")
        XCTAssertTrue(code.exists, "Code missing in the Format menu")
        code.tap()
        typeInBody(app, " x")
        XCTAssertEqual(editor.value as? String, "Plan old new x")
    }

    /// Typed with the keyboard, an entity shows its character at its ";", a line indented by four spaces after an empty
    /// line is code at its first letter (Return keeps its spaces), a web image its symbol at its ")": as when opened.
    func testEntityIndentedCodeAndImageAsTyped() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Fish &amp; chips\n\n")
        typeInBody(app, "    let a\nb")
        XCTAssertEqual(editor.value as? String, "Fish & chips\n\n    let a\n    b", "no entity or no code line as typed")
        typeInBody(app, "\n\nLook ![cat](https://x.y/c.png)")
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.hasSuffix("cat") && !value.contains("]("), "the image stayed Markdown: \(value)")
        Self.shoot("typed-formats")
    }

    /// "```" and Return open a code block with its closing fence, the cursor inside; the "Aa" menu's More Headings has
    /// Heading 4 to 6.
    func testCodeBlockAsTypedAndMoreHeadings() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Plan\n```\n")
        typeInBody(app, "let a = 1")
        XCTAssertEqual(editor.value as? String, "Plan\n```\nlet a = 1\n```", "no code block with its closing fence")
        app.buttons["Format"].tap()
        let more = app.buttons["More Headings"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "More Headings missing in the Format menu")
        more.tap()
        let heading = app.buttons["Heading 4"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "Heading 4 missing under More Headings")
        XCTAssertTrue(app.buttons["Heading 6"].exists)
    }

    /// Insert › Callout › Tip puts a callout in after the line, the cursor on its line of text.
    func testInsertACallout() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Plan")
        openInsertMenu(app)
        let callout = menuItem(app, "Callout", anchors: Self.insertAnchors)
        XCTAssertTrue(callout.exists, "Callout missing in the Insert menu")
        callout.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let tip = app.buttons["Tip"]
        XCTAssertTrue(tip.waitForExistence(timeout: 5), "Tip missing under Callout")
        XCTAssertTrue(app.buttons["Caution"].exists)
        tip.tap()
        typeInBody(app, "Hint")
        let value = editor.value as? String ?? ""
        // A keyboard that completes "Plan" (a German one, inline predictions) may leave a space after it: the callout
        // still goes after the line.
        let lines = value.components(separatedBy: "\n")
        XCTAssertTrue(lines.count >= 3 && lines[0].trimmingCharacters(in: .whitespaces) == "Plan" && value.hasSuffix("\nHint"),
                      "callout not put in: \(value.debugDescription)")
        Self.shoot("callout")
    }

    /// ✦ AI › Split into Bowl… can be chosen for a note typed with headings (two are enough, `NoteSplitter.canSplit`;
    /// a short note without them has it greyed: `AICaptureTests`), while the keyboard is still up (found by the full
    /// test run on 7c39e3d, 2026-12-01, not tried there).
    func testSplitIsOfferedForATypedNoteWithHeadings() throws {
        let app = launchApp()
        app.newNote(title: unique("Split"))
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "# Plan\nThe week\n# Budget\nThe money\n# Team\nThe people")
        let ai = app.buttons["entry.ai"]
        XCTAssertTrue(ai.waitForExistence(timeout: 5), "no AI menu")
        ai.tap()
        let split = app.buttons["Split into Bowl…"]
        XCTAssertTrue(split.waitForExistence(timeout: 5), "Split into Bowl… missing in the AI menu")
        XCTAssertTrue(split.isEnabled, "a note with three headings cannot be split: \(editor.value ?? "")")
    }

    /// ⋯ › Find in Note opens the text view's find bar over the note, which finds the word in the text; Details
    /// counts the note's words.
    func testFindInNoteAndWordCount() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Alpha **beta** gamma beta")
        let more = app.buttons["entry.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let find = app.buttons["Find in Note"]
        XCTAssertTrue(find.waitForExistence(timeout: 5), "Find in Note missing in More")
        find.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "find bar missing")
        field.typeText("beta")
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] '2'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), "no matches counted in the find bar")
        Self.shoot("find-in-note")
        // Details closes the find bar and counts the note.
        app.openDetails()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the find bar stays over Details")
        let words = app.descendants(matching: .any)["DetailsWords"]
        for _ in 0..<4 where !words.isHittable { app.swipeUp() }
        XCTAssertTrue(words.waitForExistence(timeout: 5), "Words missing in Details")
        XCTAssertTrue(words.label.contains("4 words · 21 characters · <1 min read"), "words: \(words.label)")
        Self.shoot("details-words")
        app.closeDetails()
    }

    private static func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PORRIDGE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// "[docs](https://x.y)" shows only "docs" once its ")" is typed; Insert › Add Link… puts a link in from its sheet,
    /// and in a link the Insert menu offers Edit Link… and Remove Link.
    func testLinksFromTypingAndTheInsertMenu() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, "Read [docs](https://x.y) and ")
        XCTAssertEqual(editor.value as? String, "Read docs and ", "the link's marks stayed")
        openInsertMenu(app)
        let add = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "EditorAddLink", "Add Link…")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Add Link… missing in the Insert menu")
        add.tap()
        let text = app.textFields["LinkText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "link sheet missing")
        text.tap()
        text.typeText("Site")
        let url = app.textFields["LinkURL"]
        url.tap()
        url.typeText("example.com")
        app.buttons["LinkDone"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "link sheet stayed")
        XCTAssertEqual(editor.value as? String, "Read docs and Site")
        // The cursor is at the end of the new link: the Insert menu is about it.
        openInsertMenu(app)
        XCTAssertTrue(app.buttons["Edit Link…"].waitForExistence(timeout: 5), "Edit Link… missing in a link")
        // The menu is taller than a phone's screen since Callout: Remove Link may be further down.
        XCTAssertTrue(menuItem(app, "Remove Link", anchors: ["Edit Link…", "Open Link", "Copy Link"]).exists, "Remove Link missing in a link")
        app.buttons["Remove Link"].tap()
        XCTAssertEqual(editor.value as? String, "Read docs and Site", "the text stays")
    }

    func testHeadScrollsAwayWithTheText() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "editor missing")
        editor.tap()
        typeInBody(app, (1...40).map { "Line \($0)" }.joined(separator: "\n"))
        // The software keyboard can still be coming in after the typing, and the editor's Done rises with it: a tap
        // where it was lands in the text and keeps the keyboard. Pressed again until the keyboard is gone.
        let done = app.buttons["EditorDone"]
        for _ in 0..<3 {
            done.tap()
            if app.keyboards.firstMatch.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Done left the keyboard up")

        for _ in 0..<4 { app.swipeDown() }
        let top = app.titleField.frame.minY
        app.swipeUp()
        // Scrolled off the screen, the title reports no position at all.
        let moved = app.titleField.frame.minY
        XCTAssertTrue(moved.isInfinite || moved < top - 100, "the head stays in place: \(top) -> \(moved)")
    }

    func testChecklistTextStaysClearOfTheBoxAndPlaceholder() throws {
        let app = launchApp()
        app.newNote()
        let editor = app.bodyEditor
        editor.tap()
        // The placeholder is the empty editor's value (no element of its own, so VoiceOver never reads it over text).
        let placeholder = "Start typing or dictate…"
        XCTAssertEqual(editor.value as? String, placeholder, "placeholder missing in the empty note")
        app.buttons["Checklist"].tap()
        app.typeText("Buy milk\nCall Maya\n")
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.contains("Buy milk"), "typed text missing: \(value)")
        XCTAssertFalse(value.contains(placeholder), "placeholder over the typed text: \(value)")
    }

    func testPinAndTrash() throws {
        let app = launchApp()
        let name = unique("Trash")
        app.newNote(title: name)
        app.goBack()
        // A new note waits in the inbox, the newest on top.
        app.openTab("Inbox")
        let row = app.staticTexts[name]
        XCTAssertTrue(app.reveal(row), "new note missing in the inbox")

        row.press(forDuration: 1.2)
        let pin = app.buttons["Pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "row menu missing")
        pin.tap()

        // Its menu now offers to unpin.
        XCTAssertTrue(app.reveal(app.staticTexts[name]), "pinned note missing")
        app.staticTexts[name].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Unpin"].waitForExistence(timeout: 5), "note was not pinned")

        // Delete it from the list: it goes to Recently Deleted.
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertFalse(app.staticTexts[name].waitForExistence(timeout: 3), "note still in the inbox")

        // Recently Deleted opens from the trash pill in the Bowls bar.
        app.openRecentlyDeleted()
        XCTAssertTrue(app.reveal(app.staticTexts[name]), "note not in the trash")
        app.goBack()
    }

    func testTagIsOfferedInTheSearch() throws {
        let app = launchApp()
        let title = unique("Tagged")
        let tag = "field\(UUID().uuidString.prefix(6).lowercased())"
        app.newNote(title: title)
        app.titleField.typeText("\n")
        // Tags are a row of Details.
        app.openDetails()
        XCTAssertTrue(app.buttons["Add Tag"].waitForExistence(timeout: 5))
        app.buttons["Add Tag"].tap()
        let input = app.textFields["Tag"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.typeText(tag)
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["#\(tag)"].waitForExistence(timeout: 5), "tag missing in Details")
        app.closeDetails()
        app.goBack()

        // The search offers the tags as chips; picking one filters the notes.
        app.openTab("Search")
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#\(tag)")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "tag not offered")
        // Earlier runs leave tags and recent searches behind: on a 375 pt phone the chip can lie under the tab bar,
        // where a tap reaches the bar instead.
        XCTAssertTrue(app.moveAboveTabBar(suggestion), "tag chip stays under the tab bar")
        suggestion.tap()
        XCTAssertTrue(app.buttons["Remove #\(tag)"].waitForExistence(timeout: 5), "the tag chip was not picked")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "note missing after filtering by the tag")
    }

    func testSearchNarrowsTheResults() throws {
        let app = launchApp()
        let alpha = unique("Alpha"), beta = unique("Beta")
        for title in [alpha, beta] {
            app.newNote(title: title)
            app.goBack()
        }
        app.search(for: alpha)
        XCTAssertNotNil(app.searchResult(alpha), "search did not find the note")
        XCTAssertNil(app.searchResult(beta, timeout: 2), "search did not filter")

        // The other way round: the card would show the other note if it matched.
        app.searchAgain(for: beta)
        XCTAssertNotNil(app.searchResult(beta), "search did not find the other note")
        XCTAssertNil(app.searchResult(alpha, timeout: 2), "search did not filter")
    }

    func testProjectIsCreatedAndPinned() throws {
        let app = launchApp()
        let name = unique("Project")
        app.create("Bowl")
        let field = app.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "name field missing")
        field.typeText(name)
        app.confirmAlert("Create")
        // A new project opens or shows in the list; go back to the list if it opened.
        if !app.buttons["BowlSort"].waitForExistence(timeout: 3) { app.goBack() }
        let back = app.buttons["Back"]
        if back.waitForExistence(timeout: 2) { back.tap() }
        let row = app.staticTexts[name]
        XCTAssertTrue(app.reveal(row), "new project missing")

        row.press(forDuration: 1.2)
        let pin = app.buttons["Pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "project menu missing")
        pin.tap()

        // A pinned project moves to the top. Its menu now offers to unpin.
        XCTAssertTrue(app.revealAbove(app.staticTexts[name]), "pinned project missing")
        app.staticTexts[name].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Unpin"].waitForExistence(timeout: 5), "project was not pinned")

        // Clean up, so runs do not pile projects up.
        let delete = app.buttons["Delete Bowl…"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Delete Bowl… missing in the bowl's menu")
        delete.tap()
        app.confirmAlert("Delete Bowl")
        XCTAssertTrue(app.staticTexts[name].waitForNonExistence(timeout: 5), "deleted bowl still listed")
    }

}
