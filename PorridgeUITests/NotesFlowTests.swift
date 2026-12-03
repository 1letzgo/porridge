import XCTest

final class NotesFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Creating a note must open it and keep it open.
    func testCreateNoteStaysOpen() throws {
        let app = launchApp()
        app.newNote()
        sleep(3)
        XCTAssertTrue(app.titleField.exists, "note closed again by itself")
        // The entry's page (its back pill), not the list ("+" of the tab bar shows on both).
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "list is showing again")
    }

    /// Create a note, leave it empty, go back, create another one: it must open and stay open.
    func testCreateNoteTwiceAfterLeavingEmpty() throws {
        let app = launchApp()
        for attempt in 1...3 {
            app.newNote()
            sleep(2)
            XCTAssertTrue(app.titleField.exists, "note closed by itself (attempt \(attempt))")
            // Back to the list without typing anything, and give the animation time to finish.
            app.goBack()
            sleep(2)
        }
    }

    /// Settings and its subpages open in place; afterwards the list still answers as before.
    func testRecordNewNotesSwitchInSettings() throws {
        let app = launchApp()
        // Settings is the gear in Today's bar.
        app.openSettings()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10), "settings did not open")
        // The settings are split into areas; the switch is in "Recording".
        app.buttons["Recording"].firstMatch.tap()
        XCTAssertTrue(app.reveal(app.switches["Record New Notes Automatically"].firstMatch), "switch missing")
    }

    /// Settings always open on General (owner, 2026-11-27): the area chosen last time is not remembered.
    func testSettingsAlwaysOpenOnGeneral() throws {
        let app = launchApp()
        app.openSettings()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10), "settings did not open")
        let general = app.buttons["General"].firstMatch
        let recording = app.buttons["Recording"].firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 5), "General pill missing")
        XCTAssertTrue(general.isSelected, "settings did not open on General")
        recording.tap()
        XCTAssertTrue(recording.isSelected, "Recording was not chosen")
        app.goBack()
        XCTAssertTrue(app.buttons["PlaceSettings"].waitForExistence(timeout: 10), "Today missing after going back")
        app.openSettings()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10), "settings did not open again")
        XCTAssertTrue(general.waitForExistence(timeout: 5), "General pill missing")
        XCTAssertTrue(general.isSelected, "settings opened on the area chosen last time")
        XCTAssertFalse(recording.isSelected, "Recording is still chosen")
    }

    func testSettingsSubpageAndBack() throws {
        let app = launchApp()
        app.openSettings()
        let row = app.buttons["Acknowledgements"].firstMatch
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10), "settings did not open")
        // The settings are split into areas; the row is in "General", which is still chosen after coming back.
        app.buttons["General"].firstMatch.tap()
        XCTAssertTrue(app.reveal(row), "acknowledgements row missing")
        row.tap()
        XCTAssertTrue(app.staticTexts["Libraries"].waitForExistence(timeout: 10), "acknowledgements did not open")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "settings missing after going back")
        app.goBack()
        // Back on Search: its round button is "+" (again since 2026-12-01).
        XCTAssertTrue(app.buttons["PlaceAdd"].waitForExistence(timeout: 5), "Search's + missing after going back")
        app.openTab("Inbox")
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 5))
        app.addButton.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5), "plus did not open the Add sheet")
    }

    /// A note with content is kept and can be opened again from the search.
    func testNoteWithContentIsKeptAndReopens() throws {
        let app = launchApp()
        let name = unique("Kept")
        app.newNote(title: name)
        app.goBack()
        sleep(2)

        app.search(for: name)
        let row = try XCTUnwrap(app.searchResult(name), "note with a title was not kept")
        row.tap()
        // A filled title field is known by its value: the placeholder "Title" is gone.
        let reopened = app.textFields.matching(NSPredicate(format: "value == %@", name)).firstMatch
        XCTAssertTrue(reopened.waitForExistence(timeout: 10), "note did not open from the search")
    }

    /// VoiceOver sees what this test sees: a row of the list has to be something to press.
    func testNoteRowIsAButtonForAssistiveTechnologies() throws {
        let app = launchApp()
        let title = unique("Row")
        app.create("Note")
        let field = app.titleField
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(title)
        app.buttons["Back"].firstMatch.tap()
        // A new note waits in the Inbox, the first row of Bowls.
        app.openTab("Inbox")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "row is not a button:\n\(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", title)).firstMatch.waitForExistence(timeout: 10), "row did not open the note")
    }

    /// The largest text size: a picture of the list to look at, and the buttons still there.
    func testLargestTextKeepsTheBottomButtons() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 30))
        XCTAssertTrue(app.addButton.isHittable, "the tab bar's + is cut off")
        // To-dos' round button is New To-do, the others' "+"; each place's own button stays whole.
        for tab in ["Inbox", "Bowls", "Search", "Today"] {
            // "Inbox": the Inbox page on Bowls' stack.
            app.openTab(tab)
            let button = app.placeButton
            XCTAssertTrue(button.waitForExistence(timeout: 5) && button.isHittable, "\(tab): the round button right of the tab bar is cut off")
        }
        app.openTab("Inbox")
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 5))
        app.addButton.tap()
        sleep(1)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "largest-text-add-sheet"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// After an export from Settings and going back, the Bowls bar shows its sort menu right away. (Presented by UIKit
    /// over the root, the export sheet once left a menu of the bar without its label for seconds.) Settings is on
    /// Today's stack now; the Bowls bar is checked after coming back to it.
    func testBarMenuShowsAfterExport() throws {
        let app = launchApp()
        app.openTab("Bowls")
        let importButton = app.buttons["BowlSort"]
        let trash = app.buttons["BowlsTrash"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 30), "sort menu missing")
        app.openSettings()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10), "settings did not open")
        app.buttons["General"].firstMatch.tap()
        let export = app.buttons["Export…"].firstMatch
        XCTAssertTrue(app.reveal(export), "export button missing")
        export.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 120), "export did not finish")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10), "export sheet did not close")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["PlaceSettings"].waitForExistence(timeout: 10), "Today missing after going back")
        app.openTab("Bowls")
        XCTAssertTrue(trash.waitForExistence(timeout: 10), "Bowls missing after going back")
        // The button is in the tree all along; what went missing was its picture. Compared with the trash next to it.
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let shown = Self.inkedPixels(importButton.screenshot().image)
            let reference = Self.inkedPixels(trash.screenshot().image)
            XCTAssertGreaterThan(shown, reference / 3, "sort menu drawn without its icon (\(shown) of \(reference))")
            if shown <= reference / 3 { break }
        }
    }

    /// Pixels that differ clearly from the top left corner (the bar behind the button).
    private static func inkedPixels(_ image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width, height = cgImage.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let background = (Int(data[0]), Int(data[1]), Int(data[2]))
        var count = 0
        for index in stride(from: 0, to: data.count, by: 4) {
            let difference = abs(Int(data[index]) - background.0) + abs(Int(data[index + 1]) - background.1) + abs(Int(data[index + 2]) - background.2)
            if difference > 120 { count += 1 }
        }
        return count
    }

    /// The places and the search are four tabs with "+" right of them; Today has the gear (Bowls not), the Inbox
    /// is the first row of Bowls (no tab, no switch), Smart is a tab with the smart filters (owner, 2026-12-02), Bowls
    /// ends in the Archive row and has the trash pill (both open pages, also when empty); Search's chat button opens
    /// the chat page.
    func testThreePlacesAsTabs() throws {
        let app = launchApp()
        for tab in ["Today", "Smart", "Bowls", "Search", "Add"] {
            XCTAssertTrue(app.tab(tab).waitForExistence(timeout: 30), "tab \(tab) missing")
        }
        XCTAssertFalse(app.tab("Chat").exists, "Chat still has a tab of its own")
        XCTAssertFalse(app.tab("Inbox").exists, "the Inbox still has a tab of its own")
        app.openTab("Today")
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 10), "the tab bar has no +")
        XCTAssertTrue(app.buttons["TodayChooseDay"].exists, "Today has no day picker")
        XCTAssertTrue(app.buttons["PlaceSettings"].exists, "Today has no Settings gear")
        app.openTab("Inbox")
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5), "Inbox has no Select")
        // The smart filters are a tab of their own (owner, 2026-12-02; before, a section of Bowls).
        app.openSmart()
        XCTAssertTrue(app.tab("Smart").waitForExistence(timeout: 5) && app.tab("Smart").isSelected, "Smart is not chosen")
        // New Smart Filter is a button of Smart's bar (owner, 2026-12-03; before, the list's last row).
        XCTAssertTrue(app.buttons["NewSmartFilter"].waitForExistence(timeout: 5), "New Smart Filter missing in Smart's bar")
        // Bowls comes back where it was left, on the Inbox; Back (or its tab once more) is Bowls itself.
        app.openTab("Bowls")
        XCTAssertTrue(app.buttons["InboxTriage"].waitForExistence(timeout: 5), "Bowls did not come back on the Inbox")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 5), "Bowls has no sort menu")
        XCTAssertTrue(app.buttons["BowlsInbox"].exists, "Bowls has no Inbox row")
        XCTAssertFalse(app.buttons["PlaceSettings"].exists, "Bowls still has the Settings gear")
        XCTAssertTrue(app.buttons["BowlsTrash"].exists, "Bowls has no trash pill")
        XCTAssertFalse(app.buttons["NewSmartFilter"].exists, "Bowls still has New Smart Filter")
        // Archive is the last section's row, Recently Deleted the trash pill; both open pages (also when empty).
        app.openArchive()
        XCTAssertTrue(app.staticTexts["Nothing Archived"].exists || app.staticTexts["Bowls"].exists, "Archive did not open")
        app.goBack()
        app.openRecentlyDeleted()
        XCTAssertTrue(app.staticTexts["Nothing Deleted"].exists || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Notes are deleted after'")).firstMatch.exists, "Recently Deleted did not open")
        app.goBack()
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 5), "Sort did not come back in Bowls")
        app.openTab("Search")
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 5), "the search tab has no field")
        app.openChat()
        XCTAssertTrue(app.headTitled("Chat"), "the chat does not show")
        app.openTab("Search")
    }

    /// "+" in a bowl: the Add sheet puts new things into that bowl ("Into:"); its ⋯ holds the bowl's management.
    func testAddSheetAndBowlMenu() throws {
        let app = launchApp()
        let name = unique("Bowl")
        app.openTab("Bowls")
        app.create("Bowl")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(name)
        app.confirmAlert("Create")
        // The new bowl opens on the Bowls tab.
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10), "the new bowl did not open")
        let menu = app.buttons["BowlMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "bowl has no ⋯")
        menu.tap()
        for item in ["Select Entries", "Pin", "Rename…", "Ask About This Bowl", "Export Bowl…", "Archive", "Delete Bowl…"] {
            XCTAssertTrue(app.buttons[item].waitForExistence(timeout: 3), "bowl menu lacks \(item)")
        }
        // Closed by a tap below it (with the largest text sizes the menu reaches down to 60 % at the left edge),
        // then "+" once the menu is gone and "+" can be pressed.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8)).tap()
        _ = app.buttons["Select Entries"].waitForNonExistence(timeout: 3)
        XCTAssertTrue(app.tapAddWhenHittable(), "the Add sheet did not open")
        let into = app.buttons["AddInto"]
        XCTAssertTrue(into.waitForExistence(timeout: 5), "Add sheet has no Into")
        XCTAssertTrue(into.label.contains(name), "Into is not the open bowl: \(into.label)")
        for item in ["Note", "To-do", "Meeting", "Link", "Photo or File"] {
            XCTAssertTrue(app.buttons[item].exists, "Add sheet lacks \(item)")
        }
        // The sheet opens at half height: on a 375 pt phone the first swipe makes it large, the next scrolls to its
        // end (one swipe left New Bowl… out of reach there).
        for item in ["Import Audio", "New Bowl…"] {
            let button = app.buttons[item]
            for _ in 0..<4 where !(button.waitForExistence(timeout: 1) && button.isHittable) { app.collectionViews.firstMatch.swipeUp() }
            XCTAssertTrue(button.exists && button.isHittable, "Add sheet lacks \(item)")
        }
        // Back up to Note, only while it is out of reach (a swipe down on the sheet's top would close it).
        let note = app.buttons["Note"]
        for _ in 0..<3 where !(note.exists && note.isHittable) { app.collectionViews.firstMatch.swipeDown() }
        note.tap()
        XCTAssertTrue(app.waitForTitleField(), "the note did not open")
        app.titleField.tap()
        app.titleField.typeText(unique("In bowl"))
        app.goBack()
        XCTAssertTrue(app.staticTexts[name].exists, "back is not the bowl")
    }

    /// A `porridge://entry/<id>` link opens the entry at once, on the tab in front, without another tap.
    func testEntryLinkOpensAtOnce() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-seedEntryKinds", "YES"]
        app.launch()
        app.openTab("Bowls")
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 30))
        app.open(URL(string: "porridge://entry/5EED0000-0000-4000-8000-000000000005")!)
        let opened = app.textFields.matching(NSPredicate(format: "value == %@", "Packing list & plan")).firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 5), "the entry of the link did not open by itself")
        // Again from another tab, with an entry open.
        app.openTab("Today")
        app.open(URL(string: "porridge://entry/5EED0000-0000-4000-8000-000000000002")!)
        let todo = app.textFields.matching(NSPredicate(format: "value == %@", "Choose worktop colour")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 5), "the second link did not open by itself")
        // `porridge://bowls` brings the Bowls place to the front.
        app.open(URL(string: "porridge://bowls")!)
        XCTAssertTrue(app.buttons["BowlSort"].waitForExistence(timeout: 5), "porridge://bowls did not open Bowls")
    }

    /// An entry's head opens Details at the section of a value; the bowl is changed there.
    func testMeetingDetailsFromMetaValueChangesBowl() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-seedEntryKinds", "YES"]
        app.launch()
        app.search(for: "Design Review")
        let row = try XCTUnwrap(app.searchResult("Design Review"), "seeded meeting missing")
        row.tap()
        // The speakers value of the meta line opens Details at Speakers.
        let speakers = app.buttons["4 Speakers · 1 unnamed"]
        XCTAssertTrue(speakers.waitForExistence(timeout: 10), "meta value missing")
        speakers.tap()
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 5), "Details did not open")
        XCTAssertTrue(app.buttons["Known Voices…"].waitForExistence(timeout: 5), "Speakers section missing")
        let bowl = app.buttons["Bowl"].firstMatch
        // Back up to Organize inside the sheet (a swipe on the app would close the sheet).
        let form = app.collectionViews.firstMatch
        app.navigationBars["Details"].swipeUp()
        for _ in 0..<4 where !bowl.isHittable { form.swipeDown() }
        XCTAssertTrue(bowl.isHittable, "bowl row missing")
        let before = bowl.value as? String ?? ""
        let target = before == "Inbox" ? "Q4 Planning" : "Inbox"
        bowl.tap()
        // The page behind the sheet may have a button of the same name: the menu's row is another one. The menu can take a
        // moment to open; it is opened again when it did not.
        let tab = app.tab(target)
        let tabFrame = tab.exists ? tab.frame : .zero
        func menuRow() -> XCUIElement? {
            app.buttons.matching(identifier: target).allElementsBoundByIndex.last { $0.exists && $0.isHittable && $0.frame != tabFrame }
        }
        var choice: XCUIElement?
        for attempt in 0..<3 where choice == nil {
            if attempt > 0 { bowl.tap() }
            let deadline = Date().addingTimeInterval(4)
            while choice == nil, Date() < deadline {
                choice = menuRow()
                if choice == nil { usleep(250_000) }
            }
        }
        XCTAssertNotNil(choice, "\(target) missing in the bowl menu")
        choice?.tap()
        let changed = NSPredicate(format: "value == %@", target)
        expectation(for: changed, evaluatedWith: bowl)
        waitForExpectations(timeout: 5)
        app.navigationBars["Details"].buttons["Done"].tap()
        // A name in the transcript opens the speaker menu, with "Only This Line".
        app.buttons["Transcript"].firstMatch.tap()
        let name = app.buttons.matching(NSPredicate(format: "label == 'Speaker Speaker 4'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "speaker name is no button")
        name.tap()
        XCTAssertTrue(app.buttons["Only This Line"].waitForExistence(timeout: 5), "speaker menu did not open")
        XCTAssertTrue(app.buttons["Other Name…"].exists)
    }

    /// ✦ AI · Share · ⋯ More of every kind show the items of `EntryMenus` (design table 3.1); screenshots of each
    /// open menu go to /tmp/porridge-s3-shots (or `SHOTS_DIR`) when that folder exists (simulator only).
    func testEntryPillsPerKind() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-seedEntryKinds", "YES"]
        app.launch()
        let kinds: [(name: String, title: String, ai: [String], notAI: [String], more: [String], notMore: [String])] = [
            ("note", "Packing list & plan", ["Enhance with AI…", "Rewrite Selection…", "Split into Bowl…", "Ask About This Bowl"], ["Suggest To-dos"],
             ["Pin", "Convert to To-do", "Save as Template…", "Delete"], ["Later"]),
            ("todo", "Choose worktop colour", ["Enhance with AI…", "Rewrite Selection…", "Split into Bowl…"], ["Suggest To-dos", "Summarize…"],
             ["Pin", "Mark as Done", "Convert to Note", "Save as Template…", "Delete"], []),
            ("meeting", "Design Review", ["Suggest To-dos", "Split into Bowl…", "Ask About This Bowl"], ["Enhance with AI…"],
             ["Pin", "Continue Recording", "Transcribe Again", "Merge with…", "Copy Transcript", "Delete Recording…", "Save as Template…", "Delete"], ["Convert to To-do"]),
            ("link", "The Case for Slow Software", ["Ask About This Bowl"], ["Suggest To-dos", "Enhance with AI…"],
             ["Pin", "Open in Browser", "Copy Link", "Load Page Again", "Delete"], ["Convert to To-do", "Save as Template…"]),
            ("image", "Whiteboard", ["Ask About This Bowl"], ["Suggest To-dos"], ["Pin", "Delete"], ["Save as Template…"]),
            ("pdf", "Invoice INV-2026-1142", [], ["Suggest To-dos", "Ask About This Bowl"],
             ["Pin", "Edit Pages…", "Delete"], ["Later", "Save as Template…", "Mark as Paid", "Mark as Unpaid"]),
        ]
        let shots = shotsFolder(default: "/tmp/porridge-s3-shots")
        func shoot(_ name: String) {
            guard FileManager.default.fileExists(atPath: shots.path) else { return }
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("ios-\(name).png"))
        }
        func dismissMenu() {
            // The left margin of the page: nothing there reacts to a tap.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6)).tap()
        }
        var searched = false
        for kind in kinds {
            if searched { app.searchAgain(for: kind.title) } else { app.search(for: kind.title) }
            searched = true
            let row = try XCTUnwrap(app.searchResult(kind.title), "seeded \(kind.name) missing")
            row.tap()
            let ai = app.buttons["entry.ai"]
            XCTAssertTrue(ai.waitForExistence(timeout: 10), "\(kind.name): ✦ AI pill missing")
            XCTAssertTrue(app.buttons["entry.share"].exists, "\(kind.name): Share pill missing")
            shoot("\(kind.name)-bar")
            ai.tap()
            for title in kind.ai {
                XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 3), "\(kind.name): AI lacks \(title)")
            }
            for title in kind.notAI { XCTAssertFalse(app.buttons[title].exists, "\(kind.name): AI has \(title)") }
            shoot("\(kind.name)-ai")
            dismissMenu()
            let more = app.buttons["entry.more"]
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            more.tap()
            for title in kind.more {
                XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 3), "\(kind.name): More lacks \(title)")
            }
            for title in kind.notMore { XCTAssertFalse(app.buttons[title].exists, "\(kind.name): More has \(title)") }
            shoot("\(kind.name)-more")
            dismissMenu()
            if kind.name == "pdf" {
                // Details of a bill: kind, sender, date and amount, no payment rows (documents keep no payment status).
                app.openDetails()
                let amount = app.staticTexts["Amount"]
                for _ in 0..<4 where !amount.isHittable { app.swipeUp() }
                XCTAssertTrue(amount.exists, "pdf: Details lacks Amount")
                for title in ["Pay By", "Paid", "Not yet", "Unpaid", "Overdue"] {
                    XCTAssertFalse(app.staticTexts[title].exists, "pdf: Details shows \(title)")
                }
                shoot("pdf-details")
                app.closeDetails()
            }
            let back = app.buttons["Back"].firstMatch
            if !back.waitForHittable(timeout: 5) { shoot("\(kind.name)-stuck") }
            back.tap()
        }
    }
}

private extension XCUIElement {
    func waitForHittable(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists, isHittable { return true }
            usleep(200_000)
        }
        return false
    }
}
