import XCTest

/// Today, the first tab: its page with appointments and to-dos, and linking an entry to an appointment.
final class TodayFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTodayCardOpensTheDayAndAnEntryOffersAnAppointment() throws {
        let prefix = unique("Today")
        let app = XCUIApplication()
        // Today's clock at 19:00, while the seeded appointment (18:00–22:00) runs: after it ended Today has no timeline
        // and folds it (owner, 2026-11-29), so a run late in the evening found no appointment row.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'19:00"
        // On a store of its own in memory: what earlier runs left on the simulator (their seeded to-dos and bowls, a
        // test's notes) made Today long, and on a 375 pt phone the to-do looked for was never made in its list.
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-emptyStore", "YES",
                                "-seedTodos", prefix, "-seedAppointment", prefix + " Board", "-todayNow", formatter.string(from: Date())]
        app.launch()

        // Today is the first tab: "Appointments" with the seeded appointment (`AppointmentRow`), then "To-dos" (from two
        // hours before the day ends the card "Still Open Today" has them instead).
        app.openTab("Today")
        XCTAssertTrue(app.descendants(matching: .any)["AppointmentRow"].firstMatch.waitForExistence(timeout: 10), "no appointment on the Today page")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'To-dos' OR label == 'Still Open Today'")).firstMatch.exists,
                      "no to-dos due on the Today page")
        // The seeded to-do due today and the one long overdue are there (the late one in the card "Still Open from
        // Earlier" until the evening); the one due later is not.
        XCTAssertTrue(app.staticTexts["\(prefix) long overdue"].waitForExistence(timeout: 5), "an overdue to-do is missing")
        screenshot("today-page", app)

        // A note is linked to an appointment from the row of Details' Appointment section ("+ Appointment" in its
        // value column, as "+ Tag"; the section's header has no button).
        app.newNote(title: unique("Appointment note"))
        app.titleField.typeText("\n")
        app.openDetails()
        let link = app.buttons["DetailsAppointment"].firstMatch
        let form = app.collectionViews.firstMatch
        for _ in 0..<4 where !(link.exists && link.isHittable) { form.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5), "no + Appointment in the Linked row of Details")
        XCTAssertEqual(link.label, "Link Appointment")
        // 44 pt as laid out; the sheet at its medium height is drawn at 386/402 of its size (42 pt on screen).
        XCTAssertGreaterThanOrEqual(link.frame.height, 42, "the Linked row's target is smaller than 44 pt")
        XCTAssertFalse(app.buttons["Link…"].exists, "Link… is still in the Appointment section's header")
        link.tap()
        XCTAssertTrue(app.navigationBars["Appointment"].waitForExistence(timeout: 5), "the appointment picker did not open")
        screenshot("appointment-picker", app)
        app.buttons["Cancel"].tap()
    }

    /// Record Meeting from the appointment's row (owner, 2026-11-30: "Today: warum kann ich nicht direkt ein Meeting
    /// aufnehmen aus einem Termin?"): at 10:30 "Sprint Planning" (10:00–11:00) runs and has the mic left of its ⋯ button,
    /// no other row has one; a tap opens the recorder for it. An appointment of today that is over still offers Record
    /// Meeting in its menu. Pictures in light or dark (`SHOTS_DIR`, `SHOTS_SUFFIX`), no microphone needed: the recorder
    /// is only opened and discarded.
    func testTheRunningAppointmentRecordsFromItsRow() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTimeline", "YES", "-todayNow", "2026-11-30T10:30"]
        app.launch()
        app.openTab("Today")
        let record = app.buttons["AppointmentRecord"]
        XCTAssertTrue(record.waitForExistence(timeout: 15), "the running appointment has no Record button")
        XCTAssertEqual(app.buttons.matching(identifier: "AppointmentRecord").count, 1, "more than one row has a Record button")
        XCTAssertEqual(record.label, "Record Meeting")
        // In the running appointment's row: between its title and its line "Now · until 11:00".
        let title = app.staticTexts.matching(NSPredicate(format: "label == 'Sprint Planning'")).allElementsBoundByIndex.last { $0.isHittable }
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Now'")).firstMatch
        if let title, line.exists {
            XCTAssertTrue(record.frame.midY >= title.frame.minY && record.frame.midY <= line.frame.maxY, "the button is not in the running appointment's row")
            XCTAssertGreaterThan(record.frame.minX, title.frame.maxX, "the button covers the title")
        }
        let folder = shotsFolder(default: "/tmp/porridge-record-shots")
        if FileManager.default.fileExists(atPath: folder.path) {
            sleep(1)
            let suffix = ProcessInfo.processInfo.environment["SHOTS_SUFFIX"] ?? "light"
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: folder.appendingPathComponent("record-from-appointment-\(suffix).png"))
        }
        // The row's button opens the recorder.
        record.tap()
        let discard = app.buttons["Discard"]
        let cannot = app.alerts["Can't Record"]
        XCTAssertTrue(discard.waitForExistence(timeout: 10) || cannot.exists, "the recorder did not open")
        // A simulator without a microphone follows with "Can't Record"; else the recording is discarded.
        sleep(2)
        if cannot.exists {
            cannot.buttons["OK"].tap()
        } else if discard.exists {
            discard.tap()
            let confirm = app.alerts.buttons["Discard"]
            if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        }
        XCTAssertTrue(record.waitForExistence(timeout: 10), "Today did not come back after the recorder")
        // An appointment of today that is over ("Design Sync", 9:00–9:30) still offers Record Meeting in its menu.
        let over = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Design Sync'")).firstMatch
        if over.waitForExistence(timeout: 5) {
            over.press(forDuration: 1.0)
            // The menu's item, not the running appointment's mic of the same name.
            let item = app.buttons.matching(NSPredicate(format: "label == 'Record Meeting' AND identifier != 'AppointmentRecord'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "an appointment over today offers no Record Meeting")
            // Leave the menu.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        }
    }

    /// "New To-do" in an appointment's menu (owner, 2026-12-01: "In Details von Terminen auch \"add todo\""): at 12:45
    /// the ⋯ of "Lunch with Jonas" has New To-do after New Note; it opens a to-do to type, and back on Today it stands
    /// under the appointment with its box, before the next appointment ("Dentist").
    func testNewTodoFromAnAppointmentStandsUnderIt() throws {
        let app = XCUIApplication()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'12:45"
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTimeline", "YES", "-todayNow", formatter.string(from: Date())]
        app.launch()
        app.openTab("Today")
        let lunch = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Lunch with Jonas'")).firstMatch
        XCTAssertTrue(lunch.waitForExistence(timeout: 15), "no Lunch with Jonas on Today")
        // The row's ⋯ button, level with its title; scrolled until the button itself is free: the title can be
        // hittable while the button, a little lower, still lies under the tab bar.
        func lunchActions() -> XCUIElement? {
            app.buttons.matching(NSPredicate(format: "label == 'Appointment Actions'")).allElementsBoundByIndex
                .first { $0.frame.midY >= lunch.frame.minY && $0.frame.midY <= lunch.frame.maxY }
        }
        for _ in 0..<6 where !lunch.isHittable || !(lunchActions()?.isHittable ?? false) { app.swipeUp(velocity: .slow) }
        let menuButton = try XCTUnwrap(lunchActions().flatMap { $0.isHittable ? $0 : nil }, "the appointment has no ⋯ button")
        menuButton.tap()
        let newTodo = app.buttons["New To-do"].firstMatch
        XCTAssertTrue(newTodo.waitForExistence(timeout: 5), "the appointment's menu has no New To-do")
        let newNote = app.buttons["New Note"].firstMatch
        if newNote.exists { XCTAssertLessThan(newNote.frame.minY, newTodo.frame.minY, "New To-do is not after New Note") }
        screenshot("appointment-new-todo", app)
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "the new to-do did not open")
        app.titleField.tap()
        app.titleField.typeText("Bring the slides")
        app.goBack()
        let todo = app.staticTexts["Bring the slides"].firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 10), "the new to-do is not on Today")
        for _ in 0..<6 where !todo.isHittable { app.swipeUp(velocity: .slow) }
        let lunchNow = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Lunch with Jonas'")).firstMatch
        if lunchNow.exists, lunchNow.isHittable {
            XCTAssertGreaterThan(todo.frame.minY, lunchNow.frame.minY, "the to-do is not under its appointment")
        }
        let dentist = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Dentist'")).firstMatch
        if dentist.exists, dentist.isHittable {
            XCTAssertLessThan(todo.frame.minY, dentist.frame.minY, "the to-do is not under its appointment but further down")
        }
        let box = app.switches.matching(NSPredicate(format: "label == 'To-do'")).allElementsBoundByIndex
            .first { abs($0.frame.midY - todo.frame.midY) < 30 }
        XCTAssertNotNil(box, "the new to-do has no box")
    }

    /// A tap on an appointment in Today opens it as a page, like an entry (owner, 2026-12-01: "Today appointments auch als
    /// View öffnen nicht als popup genauso wie zb todos"): the entry's bar with its back pill, no sheet and no Done; a
    /// to-do made from it comes on top of it and back returns to it, and back again to Today.
    func testTappingAnAppointmentOpensItsPageAndBackReturnsToToday() throws {
        let app = XCUIApplication()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'12:45"
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTimeline", "YES", "-todayNow", formatter.string(from: Date())]
        app.launch()
        app.openTab("Today")
        let lunch = app.descendants(matching: .any).matching(identifier: "AppointmentRow")
            .matching(NSPredicate(format: "label CONTAINS 'Lunch with Jonas'")).firstMatch
        XCTAssertTrue(lunch.waitForExistence(timeout: 15), "no Lunch with Jonas on Today")
        // Scrolled until the whole row is free of the tab bar (its ⋯ button too), not only its title.
        func lunchActions() -> XCUIElement? {
            app.buttons.matching(NSPredicate(format: "label == 'Appointment Actions'")).allElementsBoundByIndex
                .first { $0.frame.midY >= lunch.frame.minY && $0.frame.midY <= lunch.frame.maxY }
        }
        for _ in 0..<6 where !lunch.isHittable || !(lunchActions()?.isHittable ?? false) { app.swipeUp(velocity: .slow) }
        // On the title, away from the row's buttons at its end.
        lunch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()

        let newTodo = app.buttons["AppointmentNewTodo"].firstMatch
        XCTAssertTrue(newTodo.waitForExistence(timeout: 5), "the appointment did not open")
        XCTAssertTrue(app.staticTexts["Lunch with Jonas"].firstMatch.exists, "the appointment's page has no title")
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists, "the appointment's page has no back pill")
        XCTAssertFalse(app.buttons["Done"].exists, "the appointment still has the sheet's Done")
        XCTAssertFalse(lunch.isHittable, "Today still lies in front of the appointment")
        screenshot("appointment-page", app)

        // A to-do made from the page comes on top of it; back returns to the page, with the to-do linked.
        newTodo.tap()
        XCTAssertTrue(app.waitForTitleField(), "the new to-do did not open")
        app.titleField.tap()
        app.titleField.typeText("Ask about the budget")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.titleField.waitForNonExistence(timeout: 10), "the to-do did not close")
        XCTAssertTrue(newTodo.waitForExistence(timeout: 5), "back from the to-do did not return to the appointment")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ask about the budget'")).firstMatch.waitForExistence(timeout: 5), "the new to-do is not among the linked entries")

        // Back from the appointment lands on Today.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(newTodo.waitForNonExistence(timeout: 5), "the appointment's page did not close")
        XCTAssertTrue(lunch.waitForExistence(timeout: 5), "back from the appointment did not land on Today")
        XCTAssertTrue(app.buttons["Today"].firstMatch.exists || app.staticTexts["Today"].firstMatch.exists, "not on Today")
    }

    /// Today has no "Up Next" (owner decision of 2026-11-27): a to-do due in five days is not due on today's page (made
    /// today, Captured Today may list it) but on the To-dos tab, and on its own day when Today is paged forward.
    func testTodayHasNoUpNext() throws {
        let prefix = unique("Next")
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-emptyStore", "YES", "-seedTodos", prefix]
        app.launch()
        app.openTab("Today")
        XCTAssertTrue(app.staticTexts["\(prefix) today"].waitForExistence(timeout: 10), "the to-do due today is missing")
        XCTAssertFalse(app.staticTexts["Up Next"].exists, "Today still shows Up Next")
        XCTAssertFalse(app.buttons["Up Next"].exists, "Today still shows Up Next")
        // Made today, it may stand under "Captured Today" (woday stage 2), but not as due (Appointments, To-dos, card).
        let upcoming = app.staticTexts["\(prefix) upcoming"].firstMatch
        if upcoming.exists {
            let captured = app.staticTexts["Captured Today"].firstMatch
            XCTAssertTrue(captured.exists && upcoming.frame.minY > captured.frame.minY,
                          "a to-do due in five days is on today's page as due, not only under Captured Today")
        }
        screenshot("today-no-up-next", app)
        // Five days ahead it is there.
        app.showTodayDay(5)
        XCTAssertTrue(app.staticTexts["\(prefix) upcoming"].waitForExistence(timeout: 5), "the to-do is not on its day")
        // And on the To-dos tab under its day (the agenda: a block of its own five days on).
        app.openTab("To-dos")
        XCTAssertTrue(app.staticTexts["\(prefix) upcoming"].waitForExistence(timeout: 5), "the to-do is not on the To-dos tab")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'AgendaBlock-' AND NOT identifier IN %@",
                                                           ["AgendaBlock-Overdue", "AgendaBlock-Today", "AgendaBlock-Tomorrow", "AgendaBlock-No Date"]))
                        .firstMatch.exists, "To-dos has no block for the day")
    }

    /// Plain headings in place of the greeting (owner, 2026-12-01: "Statt der Begrüßung lieber klassische Kategorie
    /// Überschriften für appointments und todo wenn vorhanden"): no sentence of the day above the list, "Appointments"
    /// over the timeline, the to-do with a reminder at 17:00 in it between the appointments (owner, 2026-12-01: "Todos
    /// mit Uhrzeit in zeitstrahl"), and "To-dos" under it over the to-do without a time.
    func testTodayHasHeadingsInPlaceOfTheGreeting() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTimeline", "YES", "-todayNow", "2026-11-30T10:30"]
        app.launch()
        app.openTab("Today")
        let appointments = app.staticTexts["Appointments"].firstMatch
        XCTAssertTrue(appointments.waitForExistence(timeout: 10), "no heading Appointments")
        XCTAssertTrue(app.descendants(matching: .any)["AppointmentRow"].firstMatch.exists, "no appointment under Appointments")
        XCTAssertFalse(app.descendants(matching: .any)["TodaySentence"].exists, "the sentence of the day is still there")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Good ' OR label CONTAINS 'is on now'")).firstMatch.exists,
                       "Today still greets")
        screenshot("today-headings", app)
        let photos = app.staticTexts["Pick up passport photos"].firstMatch
        // Its title begins with its priority's marks ("!!! Send offsite agenda to Mia").
        let agenda = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Send offsite agenda to Mia'")).firstMatch
        let headings = app.staticTexts.matching(NSPredicate(format: "label == 'To-dos'"))
        // Down to where the 17:00 to-do of the timeline and the heading To-dos under it are both in sight.
        func heading() -> XCUIElement? {
            headings.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > appointments.frame.minY && $0.frame.minY < app.frame.maxY - 120 }
        }
        for _ in 0..<16 where !(photos.exists && photos.isHittable && heading() != nil) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(photos.exists && photos.isHittable, "the to-do at 17:00 is missing")
        let found = heading()
        XCTAssertNotNil(found, "no heading To-dos under the timeline")
        if let found {
            XCTAssertLessThan(photos.frame.minY, found.frame.minY, "the to-do at 17:00 is not in the timeline above To-dos")
            XCTAssertTrue(agenda.exists, "the to-do without a time is missing")
            if agenda.isHittable { XCTAssertGreaterThan(agenda.frame.minY, found.frame.minY, "the to-do without a time is not under To-dos") }
        }
        screenshot("today-headings-timeline", app)
    }

    /// Done Today (owner, 2026-12-01: "Erledigte todo sollen auch angezeigt werden, aber in Done Today"): "Book the
    /// venue", done today, stands ticked under "Done Today" after the to-dos and before "Captured Today", without the
    /// old line "1 done today · Logbook"; unticked there it goes back to the to-dos with Undo, and the Logbook is still
    /// the To-dos page's "Logbook" and lists the to-do.
    func testDoneTodayShowsTheDoneTodoAndTheLogbookStaysOnTodos() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedTimeline", "YES", "-todayNow", "2026-11-30T10:30"]
        app.launch()
        app.openTab("Today")
        let doneToday = app.staticTexts["Done Today"].firstMatch
        let venue = app.staticTexts["Book the venue"].firstMatch
        let captured = app.staticTexts["Captured Today"].firstMatch
        for _ in 0..<12 where !(venue.exists && venue.isHittable && captured.exists && captured.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(doneToday.exists, "Done Today is missing")
        XCTAssertTrue(venue.exists && venue.isHittable, "the to-do done today is not on Today")
        if doneToday.isHittable { XCTAssertLessThan(doneToday.frame.minY, venue.frame.minY, "the done to-do is not under Done Today") }
        XCTAssertLessThan(venue.frame.minY, captured.frame.minY, "Done Today is not before Captured Today")
        XCTAssertFalse(app.buttons["TodayDoneRow"].exists, "Today has the old line of what was done again")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 done today'")).firstMatch.exists,
                       "Today has the old line of what was done again")
        screenshot("today-done-today", app)
        // Unticked there, it goes back to the to-dos, with Undo.
        let box = app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'")).firstMatch
        XCTAssertTrue(box.exists, "the done to-do has no ticked box")
        box.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5), "unticking in Done Today offers no Undo")
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts["Done Today"].firstMatch)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.staticTexts["Book the venue"].firstMatch.exists, "the unticked to-do left Today")
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["Done Today"].firstMatch.waitForExistence(timeout: 5), "Undo did not bring it back under Done Today")
        app.openTodos()
        let logbook = app.buttons["TodosLogbook"]
        XCTAssertTrue(logbook.waitForExistence(timeout: 5), "the To-dos page has no Logbook")
        logbook.tap()
        XCTAssertTrue(app.staticTexts["Book the venue"].firstMatch.waitForExistence(timeout: 5), "the to-do done today is not in the Logbook")
    }

    /// A to-do ticked on Today leaves its place with the undo toast and stands ticked under "Done Today" (owner,
    /// 2026-12-01: "Erledigte todo sollen auch angezeigt werden, aber in Done Today"), Undo brings it back; another day
    /// does not show it. The To-dos tab does not show it either (only open ones).
    func testTickedTodoLeavesToday() throws {
        let prefix = unique("Tick")
        let app = XCUIApplication()
        // Today's clock at 10:00 of the real day: in the evening the card "Still Open Today" took the to-dos and the
        // run depended on the hour.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'10:00"
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO", "-emptyStore", "YES", "-seedTodos", prefix,
                                "-todayNow", formatter.string(from: Date())]
        app.launch()
        app.openTab("Today")

        let title = app.staticTexts["\(prefix) today"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the to-do due today is missing")
        let open = app.switches.matching(NSPredicate(format: "label == 'To-do' AND value BEGINSWITH 'Not Done'"))
        let done = app.switches.matching(NSPredicate(format: "label == 'To-do' AND value == 'Done'"))
        let before = open.count
        XCTAssertGreaterThanOrEqual(before, 2, "the due and the overdue to-do should have boxes")
        open.firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5), "ticking in Today offers no Undo")
        let gone = NSPredicate(format: "count == %d", before - 1)
        expectation(for: gone, evaluatedWith: open)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.staticTexts["Done Today"].firstMatch.waitForExistence(timeout: 5), "the ticked to-do is not under Done Today")
        XCTAssertEqual(done.count, 1, "the ticked to-do is not shown ticked under Done Today")
        screenshot("today-ticked", app)

        app.buttons["Undo"].tap()
        expectation(for: NSPredicate(format: "count == %d", before), evaluatedWith: open)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(done.count, 0, "after Undo it is still under Done Today")

        // Ticked again; no other day shows it (yesterday, tomorrow).
        open.firstMatch.tap()
        expectation(for: gone, evaluatedWith: open)
        waitForExpectations(timeout: 5)
        app.showTodayDay(-1)
        XCTAssertEqual(done.count, 0, "yesterday shows a done to-do")
        app.showTodayDay(2, from: -1)
        XCTAssertEqual(done.count, 0, "tomorrow shows a done to-do")
        app.showTodayDay(-1, from: 1)

        // The To-dos tab shows only open ones: not it, no Done Today.
        app.openTodos()
        // (The first box ticked above is "long overdue", due first; "no date" is never ticked.)
        XCTAssertTrue(app.staticTexts["\(prefix) no date"].waitForExistence(timeout: 10), "the To-dos page did not open")
        XCTAssertFalse(app.staticTexts["Done Today"].exists, "the To-dos page still has Done Today")
        XCTAssertEqual(done.count, 0, "the ticked to-do is on the To-dos page")
    }

    /// The week strip under Today's bar (stage 3): a tap on a day shows it (the day is selected in the strip), a tap on
    /// today goes back. Monday, 30 November 2026 by Today's clock; Thursday is in the same week in every locale.
    func testTappingADayInTheStripShowsIt() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-todayNow", "2026-11-30T09:00"]
        app.launch()
        app.openTab("Today")
        let today = app.buttons["TodayStripDay-2026-11-30"]
        let thursday = app.buttons["TodayStripDay-2026-12-03"]
        XCTAssertTrue(thursday.waitForExistence(timeout: 10), "no week strip on Today")
        XCTAssertTrue(today.isSelected, "today is not the day shown")
        thursday.tap()
        XCTAssertTrue(app.buttons["TodayChooseDay"].waitForExistence(timeout: 5))
        XCTAssertTrue(thursday.isSelected, "the tapped day is not shown")
        XCTAssertFalse(today.isSelected)
        screenshot("today-strip-thursday", app)
        today.tap()
        XCTAssertTrue(today.isSelected, "today did not come back")
    }

    /// The strip pages a week at a time (owner, 2026-11-29: "optimiere scroll Verhalten"; since 2026-11-30 the system's
    /// paging of a `UICollectionView`): a slow drag over half its width pages, in both directions; a shorter one stays;
    /// a quick swipe pages one week, not several. The day shown stays. Monday, 30 November 2026 by Today's clock (its week ends by 13 December in every locale).
    func testTheStripPagesOneWeekForASlowOrAQuickDrag() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-todayNow", "2026-11-30T09:00"]
        app.launch()
        app.openTab("Today")
        let today = app.buttons["TodayStripDay-2026-11-30"]
        XCTAssertTrue(today.waitForExistence(timeout: 10), "no week strip on Today")
        let window = app.windows.firstMatch
        let origin = window.coordinate(withNormalizedOffset: .zero)
        let width = window.frame.width
        let y = today.frame.midY - window.frame.minY
        /// A drag over the strip from `from` to `to` (parts of the window's width), slow or quick.
        func drag(_ from: CGFloat, _ to: CGFloat, quick: Bool = false) {
            let start = origin.withOffset(CGVector(dx: width * from, dy: y))
            let end = origin.withOffset(CGVector(dx: width * to, dy: y))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: quick ? .fast : 250, thenHoldForDuration: quick ? 0 : 0.2)
            usleep(900_000)
        }
        /// Whether the strip shows the week of the day `key` (only the week in sight is read). Asked again for up to five
        /// seconds: under load the strip was still settling after the fixed pause (red in a full run on afc0fe8, green
        /// alone).
        func shows(_ key: String) -> Bool {
            let day = app.buttons["TodayStripDay-" + key]
            let deadline = Date().addingTimeInterval(5)
            repeat {
                if day.exists, day.isHittable { return true }
                usleep(200_000)
            } while Date() < deadline
            return false
        }
        let nextWeek = "2026-12-07", weekAfter = "2026-12-14"
        drag(0.8, 0.2)
        XCTAssertTrue(shows(nextWeek), "a slow drag forward over most of the strip left the week")
        drag(0.2, 0.8)
        XCTAssertTrue(shows("2026-11-30"), "a slow drag back did not page back")
        drag(0.6, 0.45)
        XCTAssertTrue(shows("2026-11-30"), "a short drag paged")
        drag(0.75, 0.4)
        XCTAssertTrue(shows("2026-11-30"), "a slow drag over a third of the strip paged (the system's half)")
        drag(0.85, 0.25)
        XCTAssertTrue(shows(nextWeek), "a slow drag over more than half of the strip did not page")
        drag(0.25, 0.85)
        XCTAssertTrue(shows("2026-11-30"), "a slow drag back over more than half of the strip did not page")
        drag(0.9, 0.1, quick: true)
        XCTAssertTrue(shows(nextWeek), "a quick swipe did not page a week")
        let after = app.buttons["TodayStripDay-" + weekAfter]
        XCTAssertFalse(after.exists && after.isHittable, "a quick swipe paged more than a week")
        drag(0.1, 0.9, quick: true)
        XCTAssertTrue(shows("2026-11-30"))
        XCTAssertTrue(app.buttons["TodayStripDay-2026-11-30"].isSelected, "paging changed the day shown")
        // A day of the next week tapped: the strip stays on that week, the day shown; Today in the picker goes back.
        drag(0.8, 0.2)
        let wednesday = app.buttons["TodayStripDay-2026-12-09"]
        XCTAssertTrue(shows("2026-12-09"))
        wednesday.tap()
        XCTAssertTrue(wednesday.waitForExistence(timeout: 2) && wednesday.isSelected, "the tapped day is not shown")
        XCTAssertTrue(shows("2026-12-09"), "the strip left the week of the tapped day")
        app.buttons["TodayChooseDay"].tap()
        let back = app.buttons["TodayPickerToday"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(shows("2026-11-30"), "Today did not bring back today's week")
        XCTAssertTrue(app.buttons["TodayStripDay-2026-11-30"].isSelected)
    }

    /// A press on Today's tab goes back to today (owner, 2026-11-30: "Druck auf Today soll auch die Anzeige des Datums
    /// zurück springen lassen"): another day chosen and the strip paged away, a tap on the tab shows today again and
    /// today's week; so does a tap when only the strip was paged away, and coming back from another tab. Monday,
    /// 30 November 2026 by Today's clock.
    func testPressingTodayGoesBackToToday() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-todayNow", "2026-11-30T09:00"]
        app.launch()
        app.openTab("Today")
        let today = app.buttons["TodayStripDay-2026-11-30"]
        XCTAssertTrue(today.waitForExistence(timeout: 10), "no week strip on Today")
        let window = app.windows.firstMatch
        let origin = window.coordinate(withNormalizedOffset: .zero)
        let width = window.frame.width
        let y = today.frame.midY - window.frame.minY
        /// A slow drag over the strip that pages a week on.
        func pageOn() {
            let start = origin.withOffset(CGVector(dx: width * 0.8, dy: y))
            let end = origin.withOffset(CGVector(dx: width * 0.2, dy: y))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 250, thenHoldForDuration: 0.2)
            usleep(900_000)
        }
        func shows(_ key: String) -> Bool {
            let day = app.buttons["TodayStripDay-" + key]
            return day.waitForExistence(timeout: 2) && day.isHittable
        }
        // Another day (Wednesday of the next week), then the strip a week further.
        pageOn()
        let wednesday = app.buttons["TodayStripDay-2026-12-09"]
        XCTAssertTrue(shows("2026-12-09"))
        wednesday.tap()
        XCTAssertTrue(wednesday.waitForExistence(timeout: 2) && wednesday.isSelected, "the tapped day is not shown")
        pageOn()
        XCTAssertTrue(shows("2026-12-16"), "the strip did not page on")
        app.openTab("Today")
        XCTAssertTrue(shows("2026-11-30"), "a tap on Today did not bring back today's week")
        XCTAssertTrue(app.buttons["TodayStripDay-2026-11-30"].isSelected, "a tap on Today did not show today")
        // Only the strip paged away, today still shown.
        pageOn()
        XCTAssertTrue(shows("2026-12-07"))
        app.openTab("Today")
        XCTAssertTrue(shows("2026-11-30"), "a tap on Today left the strip on another week")
        XCTAssertTrue(app.buttons["TodayStripDay-2026-11-30"].isSelected)
        // The same after a quick swipe, the tab tapped right after it, and once more after a slow drag (owner, 2026-11-30:
        // the strip paged away with today shown did not come back on the iPhone).
        origin.withOffset(CGVector(dx: width * 0.9, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: width * 0.1, dy: y)), withVelocity: .fast, thenHoldForDuration: 0)
        app.openTab("Today")
        usleep(900_000)
        XCTAssertTrue(shows("2026-11-30"), "a tap on Today after a quick swipe left the strip on another week")
        XCTAssertFalse(app.buttons["TodayStripDay-2026-12-07"].isHittable, "the strip stayed on the next week")
        pageOn()
        XCTAssertTrue(shows("2026-12-07"), "the strip did not page on after coming back")
        app.openTab("Today")
        XCTAssertTrue(shows("2026-11-30"), "a second tap on Today left the strip on another week")
        // The title "Today" brings it back too (on today, where it was no button before).
        pageOn()
        XCTAssertTrue(shows("2026-12-07"))
        let title = app.descendants(matching: .any)["PageTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 2), "no title")
        title.tap()
        XCTAssertTrue(shows("2026-11-30"), "a tap on the title Today left the strip on another week")
        // A tap on Today while the strip still glides after a quick swipe.
        origin.withOffset(CGVector(dx: width * 0.9, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: width * 0.1, dy: y)), withVelocity: .fast, thenHoldForDuration: 0)
        title.tap()
        usleep(900_000)
        XCTAssertTrue(shows("2026-11-30"), "a tap on the title during the glide left the strip on another week")
        // From another tab: another day and week, the Inbox, then Today.
        pageOn()
        let monday = app.buttons["TodayStripDay-2026-12-07"]
        XCTAssertTrue(shows("2026-12-07"))
        monday.tap()
        XCTAssertTrue(monday.waitForExistence(timeout: 2) && monday.isSelected)
        pageOn()
        XCTAssertTrue(shows("2026-12-14"))
        app.openTab("Inbox")
        app.openTab("Today")
        XCTAssertTrue(shows("2026-11-30"), "coming back to Today left the strip on another week")
        XCTAssertTrue(app.buttons["TodayStripDay-2026-11-30"].isSelected, "coming back to Today did not show today")
    }
}
