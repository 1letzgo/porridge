#if DEBUG
import AppKit
import SwiftData

/// Lets a developer drive the app from the command line in a debug build, for checking the interface without
/// clicking: with PORRIDGE_DEBUG_DRIVER set, commands written to `commandFile` are run. Not part of release builds.
///
/// Commands: `page today|inbox|smart|bowls|chat|archive|trash|search|filter:<name>`, `search-ask <text>`, `search-ask-key …`,
/// `shot-ask <path.png>`, `shot-settings <path.png>`, `bucket <name>`, `select <row>`, `menu <Top>/<Item>[/<Sub>]`,
/// `search <text>`, `dump`, `shot <path.png>`, `now <HH:mm>|off` (Today's clock), `today-dump` (Today's timeline,
/// card, done and captured), `today-card move|pick <yyyy-MM-dd>|hide|unhide`,
/// `strip <yyyy-MM-dd>` (a day of the week strip), `day-picker open|pick <yyyy-MM-dd>|today|close` (Today's day picker), `drop-day <yyyy-MM-dd|nodate|later> <title>[|<title>…]` and
/// `drop-sidebar today <title>` (to-dos dropped on a day, woday stage 5), `drag-begin` (the agenda's empty days), the Inbox rail (woday stage 6) `rail open|close|focus|inbox|todos|nodue|captured|bowl <name>|smart <name>|filter <kind|all>|menu`, `rail-add <text>` / `rail-add-todo <text>` (Return / ⌘Return in its field), `rail-dump`, `rail-rows` / `list-rows` (row heights against what the cells ask for), `rail-select <title>`, `rail-drop <yyyy-MM-dd|nodate|later|sidebar> <title>[|…]`, `seed-timeline`, `seed-plan`, `seed-appointment-kinds`, `key <window title>` (orders a window front), `title <text>` / `body <text>` (types
/// into the open note), `settings <tab>`, `settings-rows` (the open Settings tab's rows), `settings-sheet <name>` /
/// `settings-sheet-close` (a sheet of Settings), `rewrite-bar` (✦ of the format bar, logging what it showed), `dismiss`,
/// `import-meeting <file>` (a stereo file as a meeting with the Mac's sound),
/// `speakers <title>` (that meeting's speakers, transcript and recording, while it is processed too), `replay-live <file>`,
/// `live-dump`, `call-mic <bundle id> …|none|off` (processes that count as using a microphone, for the call offers), `call-dump`, `stop-recording`, `discard-recording`, `list-width <pt>`, `row-check [<pt>,…] [rail]` and `layout-watch [reset]` (rows inside their column, layout passes; `LayoutWatch`), `open-appointment <title>` (the appointment in the detail column, as a click on its row; logs `appointment-dump`), `appointment-dump`, `link-entry <query>|<title>` / `link-entry-close` (its Link Entry sheet), `find-replace-all <find>|<replace>` (the open note's find bar
/// does Replace All; logs the note's Markdown, the Undo step's name, and the Markdown after Undo), and the editor's own
/// `ed-…` commands (`DebugEditorDriver`: a note made, keys typed through the text view, commands by their selectors, the
/// Markdown and Undo read back). Commands also run while a menu or a modal alert is open.
@MainActor
enum DebugDriver {
    /// The file the commands are read from (one per line), and the file answers go to.
    /// In the folder `PORRIDGE_DEBUG_DRIVER` names when it is an absolute path (so two debug apps of two checks do not
    /// read each other's commands), else in the temporary folder.
    static let folder: URL = {
        if let path = ProcessInfo.processInfo.environment["PORRIDGE_DEBUG_DRIVER"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: NSTemporaryDirectory())
    }()
    static let commandFile = folder.appendingPathComponent("porridge-debug-commands")
    static let outputFile = folder.appendingPathComponent("porridge-debug-output")
    private static var timer: Timer?
    private static var activity: NSObjectProtocol?

    static func start() {
        guard ProcessInfo.processInfo.environment["PORRIDGE_DEBUG_DRIVER"] != nil else { return }
        try? FileManager.default.removeItem(at: commandFile)
        let timer = Timer(timeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let text = try? String(contentsOf: commandFile, encoding: .utf8), !text.isEmpty else { return }
                try? FileManager.default.removeItem(at: commandFile)
                for line in text.split(separator: "\n") { run(String(line)) }
            }
        }
        // In the common modes: commands still run while a menu is open or an alert runs modally (`dismiss`
        // closes them), instead of waiting until someone clicks it away.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // A test run stays in the background (`TestDefaults`), where App Nap would hold the timer back for minutes.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Debug driver")
        // `-seedAppointmentPlan YES` at launch (as on iOS): `seed-plan` once the window is up; only on test data.
        if UserDefaults.standard.bool(forKey: "seedAppointmentPlan"), DataLocation.testFolder != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated { run("seed-plan") }
            }
        }
    }

    /// The window and its child panels (the results of Search or Ask, the toast) in one picture.
    static func shotWithPanels(_ window: NSWindow?, _ path: String) {
        guard let window, let content = window.contentView?.superview ?? window.contentView,
              let base = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { log("shot: no window"); return }
        content.cacheDisplay(in: content.bounds, to: base)
        let size = window.frame.size
        let image = NSImage(size: size)
        image.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size))
        for child in window.childWindows ?? [] where child.isVisible {
            guard let view = child.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let origin = NSPoint(x: child.frame.minX - window.frame.minX, y: child.frame.minY - window.frame.minY)
            NSColor.black.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: NSRect(origin: origin, size: child.frame.size).offsetBy(dx: 0, dy: -3), xRadius: 12, yRadius: 12).fill()
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: NSRect(origin: origin, size: child.frame.size), xRadius: 12, yRadius: 12).fill()
            bitmap.draw(in: NSRect(origin: origin, size: child.frame.size))
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { log("shot: no image"); return }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            log("shot: \(path)")
        } catch {
            log("shot: \(error.localizedDescription)")
        }
    }

    /// The visible texts of a view tree, in order.
    static func texts(_ view: NSView) -> [String] {
        var found: [String] = []
        if let field = view as? NSTextField, !field.isHidden, !field.stringValue.isEmpty { found.append(field.stringValue) }
        for sub in view.subviews where !sub.isHidden { found += texts(sub) }
        return found
    }

    /// The first image of a view tree (a row's symbol), in order.
    static func firstImage(in view: NSView) -> NSImage? {
        if let image = (view as? NSImageView)?.image { return image }
        for sub in view.subviews { if let found = firstImage(in: sub) { return found } }
        return nil
    }

    /// The to-do sync against Reminders in memory (a run started with `-taskSyncFake YES`, test data only):
    /// `tasksync add-caldav [name]`, `map-caldav <collection> <target>` (with `-taskSyncFakeCalDAV YES`),
    /// `tasksync map <list> inbox|none|<bowl name>`, `add <title>` (into "Reminders"), `add-work <title>`,
    /// `done <title>`, `due <title>|<day [time]>`, `notes <title>|<text>`, `delete <title>`, `run`, `reminders` (what
    /// Reminders has, with due dates and notes), `status`, `confirm <list>`,
    /// `keep <list>`, `calendars` (the CalDAV calendars read into the cache and today's appointments of them).
    static func taskSync(_ argument: String) {
        let parts = argument.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        let sync = TaskSyncCoordinator.shared
        guard let backend = TaskSyncCoordinator.memoryBackend else { log("tasksync: not a -taskSyncFake run"); return }
        let account = SyncAccount.appleID
        switch parts.first ?? "" {
        case "add-caldav":
            // The account of the CalDAV server in memory (`-taskSyncFakeCalDAV YES`).
            Task { @MainActor in
                let result = await sync.addCalDAVAccount(name: rest.isEmpty ? "Test Cloud" : rest, server: "caldav.test", username: "test", password: "test")
                switch result {
                case .success(let added): log("tasksync: added CalDAV account \(added.name) \(added.id)")
                case .failure(let error): log("tasksync: CalDAV \(error)")
                }
            }
        case "map-caldav":
            // `map-caldav <collection> inbox|none|<bowl>` for the first CalDAV account.
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard pieces.count == 2, let caldav = sync.caldavAccounts.first else { log("tasksync map-caldav <collection> <target>"); return }
            let target: String? = pieces[1] == "inbox" ? TaskSyncBowl.inbox : pieces[1] == "none" ? nil
                : Library.shared.projects.first { $0.name == pieces[1] }.map(Projects.key)
            Task { @MainActor in
                await sync.setList(account: caldav.id, list: "/dav/calendars/test/\(pieces[0])/", title: pieces[0], target: target)
                log("tasksync: CalDAV \(pieces[0]) → \(target ?? "none")")
            }
        case "map":
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard pieces.count == 2 else { log("tasksync map <list> <target>"); return }
            let target: String?
            switch pieces[1] {
            case "inbox": target = TaskSyncBowl.inbox
            case "none": target = nil
            default: target = Library.shared.projects.first { $0.name == pieces[1] }.map(Projects.key)
            }
            Task { @MainActor in
                await sync.setList(account: account, list: pieces[0], title: pieces[0], target: target)
                log("tasksync: \(pieces[0]) → \(target ?? "none")")
            }
        case "calendars":
            // The CalDAV calendars read into this Mac's cache (`CalendarHub`), read again first, with today's appointments.
            Task { @MainActor in
                await CalendarHub.shared.refresh()
                let day = Calendar.current.startOfDay(for: TodayClock.now)
                let today = CalendarHub.cachedAppointments(from: day, to: day.addingTimeInterval(86400))
                log("tasksync calendars: " + CalendarHub.cachedCalendars.map { "\($0.title) (\($0.account)) \($0.id)" }.joined(separator: "; ")
                    + "\ntoday: " + today.map { "\($0.title) \($0.calendarName)" }.joined(separator: "; "))
            }
        case "add": backend.add(title: rest); log("tasksync: added \(rest)")
        case "add-work": backend.add(title: rest, list: "R-work"); log("tasksync: added \(rest) to Work")
        case "done": backend.complete(rest); log("tasksync: done \(rest)")
        case "due":
            // `due <title>|2027-01-05 15:00` (empty after | takes it away).
            let pieces = rest.components(separatedBy: "|")
            guard pieces.count == 2 else { log("tasksync due <title>|<day [time]>"); return }
            backend.setDue(pieces[0], pieces[1]); log("tasksync: due \(pieces[0]) \(pieces[1])")
        case "notes":
            // `notes <title>|☐ first / ☑ second`.
            let pieces = rest.components(separatedBy: "|")
            guard pieces.count == 2 else { log("tasksync notes <title>|<text>"); return }
            backend.setNotes(pieces[0], pieces[1]); log("tasksync: notes \(pieces[0])")
        case "delete": backend.delete(rest); log("tasksync: deleted \(rest)")
        case "run":
            Task { @MainActor in
                await sync.runAll()
                log("tasksync: ran; " + (sync.statuses[account]?.line() ?? "no status"))
            }
        case "reminders": log("tasksync reminders:\n" + backend.summary.joined(separator: "\n"))
        case "status":
            let status = sync.statuses[account]
            log("tasksync status: \(status?.line() ?? "none"); pauses \(status?.pauses.map { "\($0.listID) \($0.toTrash)/\($0.toDelete)" } ?? [])")
        case "confirm": sync.confirmPause(account: account, list: rest); log("tasksync: confirmed \(rest)")
        case "keep": sync.keepPaused(account: account, list: rest); log("tasksync: kept \(rest)")
        default: log("tasksync: unknown \(argument)")
        }
    }

    static func log(_ text: String) {
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: outputFile) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: outputFile, atomically: true, encoding: .utf8)
        }
    }

    static func run(_ command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        let controller = MainWindowController.frontIfAny ?? MainWindowController.front
        let state = controller.state
        let library = Library.shared
        switch parts.first ?? "" {
        case "page":
            switch argument {
            case "chat": state.page = .chat
            case "smart": state.page = .smart
            case "today": state.page = .today
            case "bowls": state.page = .bowls
            case "archive": state.page = .archive
            case "trash": state.page = .trash
            case "search": state.page = .search
            // `page filter:<name>`: that smart filter opened, as from its row under Smart.
            case let name where name.hasPrefix("filter:"):
                let filter = SmartFilterStore.shared.filters.first { $0.name == String(name.dropFirst("filter:".count)) }
                state.page = filter.map { .smartFilter($0.id) } ?? .smart
            default: state.page = .inbox
            }
        case "bucket":
            if let project = library.projects.first(where: { $0.name == argument }) { state.page = .project(project.id) }
        case "select":
            let built = NoteListContent.build(for: state, library: library)
            let ids = built.sections.flatMap(\.1).compactMap { item -> UUID? in
                if case .note(let id) = item { return id }
                return nil
            }
            if let index = Int(argument), index < ids.count { state.selection = [ids[index]] }
        case "search":
            state.page = .search
            state.searchText = argument
        case "menu":
            let path = argument.split(separator: "/").map(String.init)
            var menu = NSApp.mainMenu
            for (index, title) in path.enumerated() {
                guard let item = menu?.items.first(where: { isTitled($0, title) }) else { log("no menu item \(title)"); return }
                if index == path.count - 1 {
                    // Through the window's responder chain, also while the app is in the background.
                    if item.target == nil, let action = item.action, let responder = controller.window?.firstResponder {
                        let ok = controller.validateMenuItem(item)
                        log("menu item \(title) enabled=\(ok)")
                        if ok, !responder.tryToPerform(action, with: item) { _ = controller.tryToPerform(action, with: item) }
                    } else if let menu, let i = menu.items.firstIndex(of: item) {
                        menu.performActionForItem(at: i)
                    }
                } else {
                    menu = item.submenu
                    menu?.update()
                    if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
                }
            }
        case "key":
            // Asked for on purpose: also in a test run (`TestDefaults.allowsActivation`).
            TestDefaults.allowsActivation = true
            NSApp.activate()
            TestDefaults.allowsActivation = false
            NSApp.windows.first { $0.title == argument }?.makeKeyAndOrderFront(nil)
        case "title":
            controller.split.detail.noteDetail?.debugType(title: argument)
        case "body":
            controller.split.detail.noteDetail?.debugType(body: argument)
        case "command":
            if let raw = Int(argument), let command = NoteCommand(rawValue: raw) { controller.split.detail.noteDetail?.perform(command) }
        case "action":
            // Sends an action up the responder chain without asking whether it is enabled.
            // Never to an object that lacks it: the exception would stop the driver's timer for good.
            if !NSApp.sendAction(Selector(argument), to: nil, from: nil) {
                if controller.responds(to: Selector(argument)) { _ = controller.perform(Selector(argument), with: nil) } else { log("action: nobody answers \(argument)") }
            }
        case "suggest":
            controller.split.detail.noteDetail?.debugSuggestions(argument)
        case "events":
            controller.split.detail.noteDetail?.debugEvents(argument)
        case "tasksync":
            taskSync(argument)
        case "seed-todos":
            // Four open to-dos as the iOS test seed makes them: long overdue (in a new bowl named like the
            // prefix), today, upcoming (in five days), no date.
            let bucket = Projects.create(argument, in: library.context)
            let today = Date()
            let soon = Calendar.current.date(byAdding: .day, value: 5, to: today) ?? today
            for (name, due) in [("long overdue", "2000-01-01"), ("today", Todos.dueKey(today)), ("upcoming", Todos.dueKey(soon)), ("no date", nil)] as [(String, String?)] {
                let todo = Note()
                todo.title = "\(argument) \(name)"
                todo.titleIsCustom = true
                todo.source = .note
                todo.todoState = .open
                todo.todoDueDay = due
                if due == "2000-01-01", let bucket {
                    todo.projectIDs = [Projects.key(bucket)]
                    todo.filedAt = today
                }
                library.context.insert(todo)
            }
            library.save()
        case "purge-prefix":
            // Removes the test to-dos and the bowl "seed-todos" made.
            for note in library.notes where note.title.hasPrefix(argument + " ") { NoteStore.deletePermanently(note, in: library.context) }
            for project in library.projects where project.name == argument { Projects.delete(project, in: library.context) }
        case "replay-live":
            // A stereo file (microphone left, Mac's sound right) in real time as a new recording with the Mac's sound
            // (file, live transcript, journal; no microphone); `live-dump` lists what it heard, `stop-recording`
            // ends it as Stop does ("Replay <file name>").
            Capture.replay(URL(fileURLWithPath: (argument as NSString).expandingTildeInPath))
            log("replay-live: \(argument)")
        case "live-dump":
            log(MeetingRecorder.liveLines.joined(separator: "\n"))
        case "call-mic":
            // Pretends these processes use a microphone (`none`, or `off` for Core Audio's own again).
            log(CallOfferController.shared.debugSetHolders(argument))
        case "call-dump":
            log(CallOfferController.shared.debugSummary)
        case "stop-recording":
            // The running recording (a replay too) ends as Stop does: the meeting is made and processed.
            log(MeetingRecorder.stopCurrent() ? "stop-recording: stopped" : "stop-recording: no recording")
        case "discard-recording":
            // The running recording (a replay too) is discarded as Discard does, without asking.
            log(MeetingRecorder.discardCurrent() ? "discard-recording: discarded" : "discard-recording: no recording")
        case "seed-plan":
            // The shared text "Club Plan 2027" with five suggested appointments (`TestSeed`), opened; only on test data.
            guard DataLocation.testFolder != nil else { log("seed-plan: test data only"); return }
            let plan = TestSeed.seedAppointmentPlan(library.context)
            state.page = .inbox
            state.open(plan.id)
        case "seed-meeting":
            // A summarized meeting whose summary has three tasks (the user's, somebody else's with a date,
            // nobody's), as the iOS test seed makes it but without a bowl.
            let meeting = Note()
            meeting.title = argument
            meeting.titleIsCustom = true
            meeting.source = .meeting
            meeting.segments = [TranscriptSegment(start: 0, end: 5, text: "Let's wrap up.")]
            let due = Todos.dueKey(Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date())
            meeting.summary = """
            ## Summary
            The team planned the launch.

            ## Action Items
            - [ ] Send the offer to the customer – \(AppSettings.myName ?? "Me")
            - [ ] Book the venue – Anna – \(due)
            - [ ] Update the roadmap
            """
            meeting.summaryModel = "Test"
            meeting.summarizedAt = Date()
            TodoSuggestions.offer(meeting)
            library.context.insert(meeting)
            library.save()
            state.page = .inbox
            state.open(meeting.id)
        case "purge-from":
            // Removes the to-dos made from a test meeting (by its title), then the meeting.
            for meeting in library.notes where meeting.title == argument {
                for todo in library.notes where todo.todoSourceID == meeting.id.uuidString { NoteStore.deletePermanently(todo, in: library.context) }
                NoteStore.deletePermanently(meeting, in: library.context)
            }
        case "bucket-new":
            // Makes a bowl the way "New Bowl" does once its name is given; "!" before the name pins it.
            let pinned = argument.hasPrefix("!")
            if let project = Projects.create(pinned ? String(argument.dropFirst()) : argument, in: library.context), pinned {
                project.isPinned = true
                library.save()
            }
        case "bucket-archive":
            // Archives the bowl of that name (test data for the Bowls place and the archive).
            for project in library.projects where project.name == argument { Archive.set(true, project, in: library.context) }
        case "smart-filter-sheet":
            // The sheet of a new smart filter, as the "+" in the head of Smart opens it.
            SmartFilterSheet.create(SmartFilterCriteria(), in: controller.window) { state.page = .smartFilter($0.id) }
        case "onboarding-step":
            // `onboarding-step <n>`: the onboarding sheet (a run with `-onboardingDone NO`) at that step.
            guard let onboarding = controller.window?.attachedSheet?.contentViewController as? OnboardingController else { log("onboarding-step: no onboarding"); return }
            onboarding.debugShow(step: Int(argument) ?? 0)
        case "smart-filter":
            // `smart-filter <name>`: a smart filter for meetings, named so.
            _ = SmartFilterStore.shared.add(name: argument, criteria: SmartFilterCriteria(kind: .meetings))
        case "list":
            // The rows of the middle column as built: "[section]" then the items.
            let built = NoteListContent.build(for: state, library: library)
            var rows: [String] = []
            for (section, items) in built.sections {
                rows.append("[\(section.title)\(section.footnote.map { " – " + $0 } ?? "")]")
                for item in items {
                    switch item {
                    case .note(let id):
                        rows.append(library.note(id)?.displayTitle ?? "?")
                    case .project(let id): rows.append("bowl " + (library.project(id)?.name ?? "?"))
                    case .appointment(let key): rows.append("appointment " + key)
                    case .link(let link): rows.append("link \(link)")
                    case .daySlot: rows.append("empty day")
                    case .todayCardHead: rows.append("card head")
                    case .todayCardActions: rows.append("card actions")
                    case .timelineGap: rows.append("free")
                    }
                }
            }
            // The head's buttons at its right end (Smart: NewSmartFilter).
            let head = controller.split.content.notes.headerView.trailingIdentifiers
            log("list \(state.page): " + (rows.isEmpty ? "empty – \(built.emptyTitle)" : rows.joined(separator: " | ")) + (head.isEmpty ? "" : " · head " + head.joined(separator: ", ")))
        case "plus-menu":
            // The toolbar's "+" menu as titles.
            guard let item = controller.window?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "new" }) as? NSMenuToolbarItem else { log("plus-menu: none"); return }
            item.menu.update()
            log("plus-menu: " + item.menu.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.keyEquivalent.isEmpty ? "" : " ⌘" + $0.keyEquivalent) }.joined(separator: " · "))
        case "shot-sidebar":
            // The sidebar alone, drawn into an image (its window material does not come out in `shot`).
            let view = controller.split.sidebar.view
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { log("shot-sidebar: none"); return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
            log("shot-sidebar: \(argument)")
        case "toolbar":
            log("toolbar: " + (controller.window?.toolbar?.items.map(\.itemIdentifier.rawValue).joined(separator: ", ") ?? "none"))
        case "bucket-delete":
            for project in library.projects where project.name == argument { Projects.delete(project, in: library.context) }
        case "sidebar":
            log("sidebar: " + controller.split.sidebar.debugRows.joined(separator: " | "))
            log("sidebar geometry: " + controller.split.sidebar.debugGeometry)
        case "filter":
            state.kindFilter = KindFilter(rawValue: argument)
        case "due":
            // Sets the due day ("yyyy-MM-dd", or "clear") of the selected to-dos.
            TodoBridge.setDue(argument == "clear" ? nil : argument, controller.selectedNotes)
        case "appearance":
            NSApp.appearance = argument == "dark" ? NSAppearance(named: .darkAqua) : argument == "light" ? NSAppearance(named: .aqua) : nil
        case "settings":
            SettingsWindowController.shared.show(tab: argument.isEmpty ? nil : argument)
        case "purge":
            // Removes notes made for testing, by their exact title.
            for note in library.notes where note.title == argument { NoteStore.deletePermanently(note, in: library.context) }
        case "quit":
            // A regular quit, so the windows' state is written for the next launch.
            NSApp.terminate(nil)
        case "fake-appointment":
            // `fake-appointment <title>`: an appointment of the next hour, in memory only, linked to the open note.
            let start = TodayClock.now.addingTimeInterval(600)
            let appointment = CalendarAppointment(id: "debug-\(argument)", title: argument, start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarName: "Debug", externalID: "debug-\(argument)")
            TodayCalendar.shared.addForTesting(appointment)
            if let note = library.notes.first(where: { !$0.isDeleted && $0.isRecording }) { AppointmentLinks.shared.link(note, to: appointment, in: nil) }
            if let note = library.notes.first(where: { !$0.isDeleted && !$0.isRecording && !$0.isTodo }) { AppointmentLinks.shared.link(note, to: appointment, in: nil) }
        case "now":
            // `now <HH:mm>`: Today's clock fixed at that time of the day it shows as today (`TodayClock`); `now off`:
            // the real time again.
            if argument == "off" {
                TodayCalendar.shared.setClockForTesting(nil)
            } else if let date = TodayClock.parse(Todos.dueKey(TodayCalendar.shared.today) + "T" + argument) {
                TodayCalendar.shared.setClockForTesting(date)
            }
            log("now \(TodayClock.now)")
        case "seed-timeline":
            // Appointments (in memory) and to-dos of a day for Today's timeline (`TestSeed.seedTimeline`).
            TestSeed.seedTimeline(library.context)
        case "today-dump":
            // Today as built (`TodayPlan`): one line per row of the timeline with its time and kind, then the to-dos.
            let plan = NoteListContent.todayPlan(library.notes, day: state.todayShownDay)
            var rows: [String] = []
            for item in plan.timeline {
                switch item {
                case .allDay(let a, let linked):
                    rows.append("All Day appointment \(a.title)" + (plan.recordKey == a.key ? " [record]" : ""))
                    rows += linked.map { "  linked \($0.displayTitle)" }
                case .appointment(let a, let linked, let running, let over):
                    rows.append("\(TodayPlan.time(a.start)) appointment \(a.title)" + (running ? " [running]" : "") + (over ? " [over]" : "") + (plan.recordKey == a.key ? " [record]" : ""))
                    rows += linked.map { "  linked \($0.displayTitle)" }
                case .todo(let note, let at): rows.append("\(TodayPlan.time(at)) todo \(note.displayTitle)")
                }
            }
            rows += plan.todos.map { "todo: \($0.displayTitle)" }
            rows += plan.done.map { "done: \($0.note.displayTitle)" + ($0.isRound ? " [round]" : "") }
            if let card = plan.card { rows.insert("card \(card.title): " + card.notes.map(\.displayTitle).joined(separator: ", "), at: 0) }
            if plan.capturedTotal > 0 { rows.append("captured \(plan.capturedTotal): " + plan.captured.map(\.displayTitle).joined(separator: ", ")) }
            // The week strip: each day with its dots (a appointments, d due, o overdue) and today's ring.
            let calendar = TodayCalendar.shared
            let days = DayStrip.marks(for: DayStrip.week(containing: state.todayShownDay), notes: library.notes,
                                      appointments: calendar.status == .granted ? calendar.windowAppointments() : [], now: TodayClock.now)
            rows.insert("strip: " + days.map { day in
                Todos.dueKey(day.date) + (day.hasAppointments ? " a\(day.appointments)" : "") + (day.hasDue ? " d\(day.due)" : "")
                    + (day.hasOverdue ? " o\(day.overdue)" : "") + (day.progress.map { " \($0.done)/\($0.total)" } ?? "")
            }.joined(separator: ", "), at: 0)
            log("today-dump: " + (rows.isEmpty ? "empty" : rows.joined(separator: " | ")))
        case "strip":
            // `strip <yyyy-MM-dd>`: a click on that day of Today's week strip (shows it).
            if let day = Todos.dueDate(argument) { state.todayDay = TodayDay.isToday(day) ? nil : day }
            let strip = controller.split.content.notes.dayStrip
            log("strip \(Todos.dueKey(state.todayShownDay)) width=\(Int(strip.bounds.width)) days=\(strip.debugDayCount) week=\(strip.debugWeek)")
        case "strip-page":
            // `strip-page <weeks>`: a swipe over the strip by that many weeks (the day shown stays).
            let strip = controller.split.content.notes.dayStrip
            strip.page(by: Int(argument) ?? 1)
            log("strip-page shown=\(Todos.dueKey(state.todayShownDay)) week=\(strip.debugWeek)")
        case "sidebar-click":
            // `sidebar-click today|inbox|smart|bowls|search`: a click on that row of the sidebar (its selection, then the
            // click's action, as the mouse does; also on the row already chosen).
            let page: SidebarPage? = switch argument {
            case "today": .today
            case "inbox": .inbox
            case "smart": .smart
            case "bowls": .bowls
            case "search": .search
            default: nil
            }
            guard let page else { log("sidebar-click: no row \(argument)"); return }
            controller.split.sidebar.debugClick(page)
            DispatchQueue.main.async {
                let strip = controller.split.content.notes.dayStrip
                log("sidebar-click \(argument): page=\(state.page) shown=\(Todos.dueKey(state.todayShownDay)) week=\(strip.debugWeek)")
            }
        case "day-picker":
            // `day-picker open|pick <yyyy-MM-dd>|today|close`: Today's day picker (the calendar of the head's control).
            let header = controller.split.content.notes.headerView
            let words = argument.split(separator: " ").map(String.init)
            switch words.first ?? "" {
            case "open": header.showDayPicker()
            case "pick":
                guard words.count > 1, let day = Todos.dueDate(words[1]), let picker = header.dayPicker else { log("day-picker: open it, then pick <yyyy-MM-dd>"); return }
                picker.choose(day)
            case "today":
                guard let picker = header.dayPicker else { log("day-picker: not open"); return }
                picker.goToday()
            default:
                header.dayPicker?.view.window?.close()
            }
            DispatchQueue.main.async {
                log("day-picker: open=\(header.dayPicker != nil) shown=\(Todos.dueKey(state.todayShownDay)) strip=\(controller.split.content.notes.dayStrip.debugDayCount)")
            }
        case "today-card":
            // `today-card move|pick <yyyy-MM-dd>|hide|unhide`: the buttons of Today's card (`unhide` brings both cards
            // back today).
            let words = argument.split(separator: " ").map(String.init)
            switch words.first ?? "" {
            case "move": controller.split.content.notes.moveTodayCard()
            case "pick" where words.count > 1 && Todos.isDueKey(words[1]): controller.split.content.notes.moveTodayCard(to: words[1])
            case "hide": controller.split.content.notes.hideTodayCard()
            case "unhide":
                for key in [TodaySettings.hiddenLeftoverKey, TodaySettings.hiddenEveningKey] { UserDefaults.standard.removeObject(forKey: key) }
                NotificationCenter.default.post(name: TodaySettings.changedNotification, object: nil)
            default: log("today-card: move|pick <yyyy-MM-dd>|hide|unhide")
            }
        case "open-appointment":
            // `open-appointment <title>`: what a click on the appointment's row in the list does
            // (`NoteListViewController.rowClicked`): no entry chosen, the appointment in the detail column. Of the
            // day Today shows, else of the bowls' window; then `appointment-dump`.
            let calendar = TodayCalendar.shared
            let candidates = calendar.appointments(on: state.todayShownDay) + calendar.windowAppointments()
            guard let appointment = candidates.first(where: { $0.title == argument }) else {
                log("open-appointment: not found \(argument)")
                return
            }
            state.selection = []
            state.openAppointment = appointment
            DispatchQueue.main.async { appointmentDump(controller) }
        case "appointment-dump":
            appointmentDump(controller)
        case "link-entry":
            // `link-entry <query>|<title>` on the appointment open: "Link Entry" (its sheet), the search typed, the
            // rows offered logged, then the row titled so chosen (none: the sheet stays); `link-entry-close` closes it.
            guard let appointment = controller.state.openAppointment else { log("link-entry: no appointment open"); return }
            let pieces = argument.components(separatedBy: "|")
            controller.chooseEntry(for: appointment)
            DispatchQueue.main.async {
                guard let sheet = controller.window?.contentViewController?.presentedViewControllers?
                    .compactMap({ $0 as? AppointmentEntryPickerController }).first else { log("link-entry: no sheet"); return }
                let rows = sheet.debugChoose(query: pieces[0], title: pieces.count > 1 ? pieces[1] : nil)
                log("link-entry: " + (rows.isEmpty ? "none" : rows.joined(separator: "\n  ")) + "\n  links=\(AppointmentLinks.shared.ledger.notes.count)")
                DispatchQueue.main.async { appointmentDump(controller) }
            }
        case "prepare-briefing":
            // On the appointment open, its section "Briefing" (`AppointmentBriefingSectionView`; the model's stand-in
            // with `-chatStub YES`): `prepare-briefing` is its button (the question first where invited people may see
            // the notes: logged, answered by `prepare-briefing confirm`), `menu` the appointment's menu item (opens the
            // page and starts there), `cancel` its Cancel, `copy` / `note` its Copy and Save as Note, `dump` logs it.
            // Each logs the run's state and the appointment's notes. Test data only.
            guard DataLocation.testFolder != nil else { log("prepare-briefing: test data only"); return }
            guard let appointment = controller.state.openAppointment else { log("prepare-briefing: no appointment open"); return }
            guard let page = controller.split.detail.children.compactMap({ $0 as? AppointmentDetailViewController }).first else {
                log("prepare-briefing: no page")
                return
            }
            let run = page.briefingRun
            switch argument {
            case "":
                if AppointmentBriefing.asksBeforeSaving(appointment, editability: AppointmentEditing.editor.editability(of: appointment)) {
                    log("prepare-briefing: asks first")
                }
                page.requestBriefing()
            case "confirm":
                for sheet in controller.window?.sheets ?? [] { controller.window?.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                page.startBriefing()
            case "menu": controller.prepareBriefing(for: appointment)
            case "cancel": run.cancel()
            case "copy": if let text = run.result?.text { AppointmentBriefingSectionView.copy(text) }
            case "note": if let text = run.result?.text { page.saveBriefingAsNote(text) }
            default: break
            }
            let state: String = switch run.phase {
            case .idle: "idle" + (run.failure.map { " failed: \($0)" } ?? "")
            case .writing(let status): "writing \(status ?? "")"
            case .done(let result): "done saved=\(result.isSaved) reason=\(result.reason ?? "-")\n\(result.text)"
            }
            let notes = AppointmentEditing.editor.draft(for: appointment)?.notes ?? "-"
            log("prepare-briefing \(argument): \(state)\n  notes:\n\(notes)")
        case "link-entry-close":
            for sheet in controller.window?.contentViewController?.presentedViewControllers ?? [] where sheet is AppointmentEntryPickerController {
                sheet.dismiss(nil)
            }
        case "edit-appointment", "new-appointment", "delete-appointment", "edit-appointment-close":
            // Edit Appointment's form (`AppointmentEditDriver`): on the appointment open, or a new one; fields set,
            // saved or deleted; the appointment open is logged after.
            AppointmentEditDriver.run(parts[0], argument, controller: controller)
            DispatchQueue.main.async { appointmentDump(controller) }
        case "fake-appointment-clear":
            // Takes the links of `fake-appointment` away again.
            for note in library.notes where AppointmentLinks.shared.appointment(for: note.id)?.seriesID.hasPrefix("debug-") == true {
                AppointmentLinks.shared.link(note, to: nil, in: nil)
            }
        case "find-replace-all":
            findReplaceAll(argument, controller: controller)
        case let name where name.hasPrefix("ed-"):
            DebugEditorDriver.run(name, argument, controller: controller)
        case "dump":
            dump()
        case "shot":
            // `shot <path.png>`: the front window as the app draws it, without asking for screen recording; an open
            // sheet goes to `<path>-sheet.png`.
            func shoot(_ window: NSWindow?, _ path: String) {
                guard let content = window?.contentView?.superview ?? window?.contentView,
                      let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { log("shot: no window"); return }
                content.cacheDisplay(in: content.bounds, to: bitmap)
                do {
                    try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    log("shot: \(path)")
                } catch {
                    log("shot: \(error.localizedDescription)")
                }
            }
            shoot(controller.window, argument)
            if let sheet = controller.window?.attachedSheet { shoot(sheet, (argument as NSString).deletingPathExtension + "-sheet.png") }
        case "shot-settings":
            // `shot-settings <path.png>`: the Settings window (open it first with `settings <tab>`).
            let window = SettingsWindowController.shared.window
            guard let content = window?.contentView?.superview ?? window?.contentView,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { log("shot-settings: no window"); break }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
            log("shot-settings: \(argument)")
            // An open sheet (and a sheet on it) goes to `<path>-sheet.png` (`-sheet2.png`).
            var sheet = window?.attachedSheet
            var suffix = "-sheet"
            while let current = sheet, let view = current.contentView?.superview ?? current.contentView,
                  let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                let path = (argument as NSString).deletingPathExtension + suffix + ".png"
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                log("shot-settings: \(path) \(current.frame.size) fitting=\(current.contentViewController?.view.fittingSize ?? .zero)")
                sheet = current.attachedSheet
                suffix = "-sheet2"
            }
        case "settings-sheet":
            // `settings-sheet <name>`: a sheet of Settings over the Settings window (open it first): voices, templates,
            // template-editor, note-templates, note-template-editor, add-model, add-model-<provider>, acknowledgements,
            // export, reminder-import. A sheet already open gets the new one on top of it.
            guard let window = SettingsWindowController.shared.window else { log("settings-sheet: no window"); break }
            let host = window.attachedSheet?.contentViewController ?? window.contentViewController
            let sheet: NSViewController? = switch argument {
            case "voices": VoicesSheetController()
            case "templates": TemplatesSheetController()
            case "template-editor": TemplateEditorController(template: SummaryTemplate(id: UUID().uuidString, name: "", focus: "", sections: nil), isNew: true) { _ in }
            case "note-templates": NoteTemplatesSheetController()
            case "note-template-editor": NoteTemplateEditorController(template: NoteTemplate(name: ""), isNew: true)
            case "add-model": AddModelSheetController {}
            case "acknowledgements": AcknowledgementsSheetController()
            case "export": ExportSheetController(run: ExportRun(scope: .everything, title: String(localized: "Export Everything")))
            default:
                if argument.hasPrefix("add-model-"), let provider = AIProvider.allCases.first(where: { "add-model-\($0.rawValue)" == argument }) {
                    AddModelSheetController.debugProvider(provider)
                } else {
                    nil
                }
            }
            guard let sheet, let host else { log("settings-sheet: unknown \(argument)"); break }
            host.presentAsSheet(sheet)
            log("settings-sheet: \(argument)")
        case "settings-sheet-close":
            // Closes the top sheet over the Settings window.
            guard var top = SettingsWindowController.shared.window?.attachedSheet else { break }
            while let next = top.attachedSheet { top = next }
            top.contentViewController?.dismiss(nil)
            log("settings-sheet-close")
        case "settings-rows":
            // The open Settings tab's form: every row's frame (hidden ones marked), to check its spacing.
            guard let pane = (SettingsWindowController.shared.contentViewController as? NSTabViewController).flatMap({
                $0.selectedTabViewItemIndex >= 0 ? $0.tabViewItems[$0.selectedTabViewItemIndex].viewController as? SettingsPane : nil
            }) else { log("settings-rows: none"); break }
            let grid = pane.form.grid
            log("settings-rows: grid=\(grid.frame) fitting=\(grid.fittingSize) ambiguous=\(grid.hasAmbiguousLayout)")
            for index in 0..<grid.numberOfRows {
                let row = grid.row(at: index)
                let views = (0..<grid.numberOfColumns).compactMap { row.cell(at: $0).contentView }
                let text = views.flatMap(texts).first ?? String(describing: type(of: views.last ?? NSView()))
                log("  \(index)\(row.isHidden ? " (hidden)" : "") \(text): \(views.map { "\($0.frame.integral)" }.joined(separator: " "))")
            }
        case "search-ask":
            // `search-ask <text>`: ⌘K, then the text typed into the Search place's field; the results stand below it.
            controller.debugSearchAsk(argument)
            DispatchQueue.main.async { log((controller.split.content.search.bar?.dump ?? ["search-ask: no results"]).joined(separator: "\n")) }
        case "search-ask-floating":
            // The floating panel (the global shortcut).
            CommandBarController.show(for: controller)
            log((CommandBarController.current?.dump ?? []).joined(separator: "\n"))
        case "search-ask-dump":
            log(((CommandBarController.current ?? controller.split.content.search.bar)?.dump ?? ["search-ask-dump: closed"]).joined(separator: "\n"))
        case "search-ask-key":
            // `search-ask-key return|ask|all|down|up|escape`: ↩, ⌘↩, ⇧↩, the arrows and Escape in the field.
            guard let bar = CommandBarController.current ?? controller.split.content.search.bar else { log("search-ask-key: closed"); return }
            switch argument {
            case "ask": bar.ask()
            case "all": bar.showAll()
            case "down": _ = bar.handle(#selector(NSResponder.moveDown(_:)))
            case "up": _ = bar.handle(#selector(NSResponder.moveUp(_:)))
            case "escape": _ = bar.handle(#selector(NSResponder.cancelOperation(_:)))
            default: bar.runSelected()
            }
        case "windows":
            // The window's number and frame and those of its child panels, for `screencapture -l`.
            guard let window = controller.window else { return }
            log("window \(window.windowNumber) \(Int(window.frame.minX)) \(Int(window.frame.minY)) \(Int(window.frame.width)) \(Int(window.frame.height))")
            for child in window.childWindows ?? [] where child.isVisible {
                log("child \(child.windowNumber) \(Int(child.frame.minX)) \(Int(child.frame.minY)) \(Int(child.frame.width)) \(Int(child.frame.height))")
            }
        case "shot-ask":
            // `shot-ask <path.png>`: the window with the results of Search or Ask drawn where they hang.
            shotWithPanels(controller.window, argument)
        case "select-all":
            // Every row of the list, as Command-A does.
            state.selection = NoteListContent.build(for: state, library: library).sections.flatMap(\.1).compactMap {
                if case .note(let id) = $0 { id } else { nil }
            }
        case "context-menu":
            // The context menu of the selected notes, as titles (submenus indented).
            let menu = NSMenu()
            NoteOperations.addItems(for: state.selection.compactMap(library.note), to: menu, state: state, window: controller.window)
            func list(_ menu: NSMenu, _ indent: String) {
                for item in menu.items where !item.isSeparatorItem {
                    log(indent + item.title + (item.state == .on ? " ✓" : ""))
                    if let sub = item.submenu { list(sub, indent + "  ") }
                }
            }
            list(menu, "")
            log("--")
        case "pages":
            // The page editor of the open note's PDF.
            if let note = controller.openNote { PDFPageEditorController.open(note, in: controller.window) } else { log("pages: no note") }
        case "drop", "hover":
            // `drop list|detail <path>|text:<words>[|<path>…]`: a drop from outside through the column's own drop
            // methods (`ImportDropView`); `hover` stops before the drop and leaves the highlight showing.
            let bits = argument.split(separator: " ", maxSplits: 1).map(String.init)
            guard bits.count == 2 else { log("drop: pane and items needed"); return }
            // `editor` is the open note's text, which hands files on to the column around it.
            func editor(in view: NSView) -> NSView? {
                if view is NotePlatformTextView { return view }
                for sub in view.subviews { if let found = editor(in: sub) { return found } }
                return nil
            }
            let target: NSView
            switch bits[0] {
            case "detail": target = controller.split.detail.view
            case "editor":
                guard let found = editor(in: controller.split.detail.view) else { log("drop: no editor"); return }
                target = found
            default: target = controller.split.content.view
            }
            let pasteboard = NSPasteboard(name: .init("PorridgeDebugDrop"))
            pasteboard.clearContents()
            let items = bits[1].split(separator: "|").map(String.init)
            if let text = items.first, text.hasPrefix("text:") {
                pasteboard.setString(String(text.dropFirst(5)), forType: .string)
            } else {
                pasteboard.writeObjects(items.map { URL(fileURLWithPath: $0) as NSURL })
            }
            let info = DebugDraggingInfo(pasteboard: pasteboard, window: controller.window, location: target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil))
            guard let destination = target as? NSDraggingDestination else { return }
            let operation = destination.draggingEntered?(info) ?? []
            log("drop entered: operation=\(operation.rawValue)")
            guard parts.first == "drop" else { return }
            if destination.prepareForDragOperation?(info) == true {
                log("drop performed: \(destination.performDragOperation?(info) ?? false)")
            } else {
                destination.draggingExited?(info)
                log("drop refused")
            }
            destination.draggingEnded?(info)
        case "chat-thread":
            // A chat with a question and an answer (only on test data), for `chat-delete`.
            guard DataLocation.testFolder != nil else { log("chat-thread: test data only"); return }
            let thread = ChatThread()
            thread.title = argument.isEmpty ? "Open invoices" : argument
            library.context.insert(thread)
            library.context.insert(ChatEntry(threadID: thread.id, role: .user, text: "Which invoices are open?"))
            library.context.insert(ChatEntry(threadID: thread.id, role: .assistant, text: "Two, both from Telekom."))
            library.save()
        case "chat-delete":
            // "Delete Chat" on a row of the chat list (0 = first), with its question.
            state.page = .chat
            controller.split.content.chats.debugDelete(row: Int(argument) ?? 0)
        case "chat-count":
            log("chats: \(((try? library.context.fetch(FetchDescriptor<ChatThread>())) ?? []).map(\.title))")
        case "toast":
            // The undo toast with a message of its own, as any action offers it.
            UndoToast.shared.offer(argument.isEmpty ? "Moved to “Kitchen Renovation”" : argument, systemImage: "folder") { log("toast: undone") }
        case "toast-state":
            log("toast: \(UndoToast.shared.current?.message ?? "none")")
        case "shot-toast":
            // The undo toast's own window (a child of the main window, outside `shot`).
            guard let panel = UndoToastPanel.shared.debugWindow, let content = panel.contentView,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { log("shot-toast: no toast"); return }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
            log("shot-toast: \(argument)")
        case "seed-chat":
            // The chat test entries (`TestSeed.seedChat`); only on test data.
            TestSeed.seedChat(library.context)
            library.setNeedsReload()
        case "ask":
            // Asks as ⌘Return in Search or Ask does (a new chat, or the card's on Follow-up); the answer goes on the
            // card, and the Chat place shows that chat (`chat-dump`).
            controller.askInBar(argument)
            state.chatID = state.answerID
            log("model: \(SummaryModel.chat)")
        case "chat-model":
            // `chat-model <SummaryModel.id>|default`: the chat's own model, as the menu in the chat sets it; logs the list.
            SummaryModel.chatChoice = SummaryModel.available.first { $0.id == argument }
            log("models: \(SummaryModel.available.map(\.id).joined(separator: ", "))")
            log("default: \(SummaryModel.current.id) chat: \(SummaryModel.chat.id)")
        case "new-chat":
            state.chatID = nil
            state.answerID = nil
            state.answerFollowsUp = false
        case "chat-dump":
            // The open chat's questions and answers with their sources, in order.
            guard let id = state.chatID else { log("chat-dump: no chat"); return }
            let entries = ((try? library.context.fetch(FetchDescriptor<ChatEntry>())) ?? [])
                .filter { $0.threadID == id }.sorted { $0.createdAt < $1.createdAt }
            for entry in entries {
                log("[\(entry.role.rawValue)\(entry.isError ? " ERROR" : "")] \(entry.text)")
                for source in entry.sources { log("   source: \(source.title) \(source.noteID)") }
            }
            log("--")
        case "chat-source":
            // Clicks the n-th source button (0 = first) of the open chat, as a click on it does.
            func buttons(in view: NSView) -> [NSButton] {
                var found: [NSButton] = []
                if let button = view as? NSButton, button.identifier.flatMap({ UUID(uuidString: $0.rawValue) }) != nil { found.append(button) }
                for sub in view.subviews { found += buttons(in: sub) }
                return found
            }
            let all = buttons(in: controller.split.detail.view)
            let index = Int(argument) ?? 0
            guard index < all.count else { log("chat-source: \(all.count) sources"); return }
            log("chat-source: \(all[index].title)")
            all[index].performClick(nil)
            DispatchQueue.main.async { log("page=\(state.page) open=\(state.openNoteID.flatMap { library.note($0)?.title } ?? "none")") }
        case "dismiss":
            // Closes the sheet on the window (a notice) with its first button (`dismiss <n>`: its n-th), and an alert
            // running modally.
            let button = NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + max(0, (Int(argument) ?? 1) - 1))
            if let window = controller.window, let sheet = window.attachedSheet {
                log("dismiss: \(sheet.title.isEmpty ? (sheet.contentView.map(texts).map { $0.prefix(3).joined(separator: " · ") } ?? "sheet") : sheet.title)")
                window.endSheet(sheet, returnCode: button)
            }
            if NSApp.modalWindow != nil {
                log("dismiss: modal \(NSApp.modalWindow?.title ?? "")")
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
        case "rewrite-bar":
            // ✦ of the open entry's format bar, as a click on it does; logs what it showed ("ask: …" is a sheet on
            // the window, closed with `dismiss`).
            guard let detail = controller.split.detail.noteDetail else { log("rewrite-bar: no entry"); return }
            log("rewrite-bar: \(detail.debugRewriteFromBar())")
        case "seed-old-recording":
            // "Old Recording": transcribed three days ago, its recording still here (`TestSeed.seedOldRecording`).
            guard DataLocation.testFolder != nil else { log("seed-old-recording: test data only"); return }
            TestSeed.seedOldRecording(library.context)
            library.setNeedsReload()
        case "ask-recording-cleanup":
            // The question about the recordings from before, as at launch (`RecordingCleanup`); answered by hand.
            guard DataLocation.testFolder != nil else { log("ask-recording-cleanup: test data only"); return }
            Task { @MainActor in
                let count = await RecordingCleanup.countForSettings()
                log("ask-recording-cleanup: \(count)")
                if count > 0 { RecordingCleanupOffer.shared.asking = count }
            }
        case "seed-kinds":
            // One entry of every kind (`TestSeed.seedEntryKinds`); only on test data.
            guard DataLocation.testFolder != nil else { log("seed-kinds: test data only"); return }
            TestSeed.seedEntryKinds(library.context)
            library.setNeedsReload()
        case "seed-appointment-kinds":
            // One entry of every kind linked to "Kickoff with Studio North" (`TestSeed.seedAppointmentKinds`), in
            // memory only as far as the calendar goes; only on test data.
            guard DataLocation.testFolder != nil else { log("seed-appointment-kinds: test data only"); return }
            TestSeed.seedAppointmentKinds(library.context)
            library.setNeedsReload()
        case "tick":
            // `tick <title>`: the box of that to-do's row, as a click on it does (in Today it leaves with Undo).
            guard let note = library.notes.first(where: { $0.title == argument }) else { log("tick: none"); return }
            Todos.tick(note, leavesList: state.page == .today, in: library.context)
        case "seed-inbox":
            // The Inbox of the mockups (`TestSeed.seedInbox`); only on test data.
            guard DataLocation.testFolder != nil else { log("seed-inbox: test data only"); return }
            TestSeed.seedInbox(library.context)
            library.setNeedsReload()
        case "scroll-end":
            // The end of the middle column.
            let table = controller.split.content.notes.table
            if table.numberOfRows > 0 { table.scrollRowToVisible(table.numberOfRows - 1) }
        case "triage":
            // Triage on or off (the Inbox's "Triage"); `triage-key f|l|d|j|k|delete|escape` presses a key.
            controller.split.content.notes.toggleTriage()
        case "triage-key":
            let codes: [String: (UInt16, String)] = [
                "f": (3, "f"), "l": (37, "l"), "d": (2, "d"), "j": (38, "j"), "k": (40, "k"), "delete": (51, "\u{7f}"), "escape": (53, "\u{1b}"),
            ]
            guard let (code, chars) = codes[argument],
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0,
                                               context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { log("triage-key: ?"); return }
            controller.split.content.notes.table.keyDown(with: event)
            DispatchQueue.main.async { log("triage-key: selection=\(state.selection.compactMap { library.note($0)?.title })") }
        case "open-kind":
            // `open-kind meeting|todo|pdf|link|note|image`: opens that entry of `seed-kinds`.
            guard let id = TestSeed.KindID.named(argument), let note = library.note(id) else { log("open-kind: none"); return }
            state.reveal(note)
        case "inspector":
            // `inspector details|record|close|toggle`.
            switch argument {
            case "record": controller.split.show(.record)
            case "close": if controller.split.isInspectorOpen { controller.split.toggleInspector(nil) }
            case "toggle": controller.split.toggleInspector(nil)
            default: controller.split.show(.details)
            }
        case "details":
            // `details <section>`: Details at a section, as a click on a value of the meta line does.
            controller.split.showDetails(at: EntryDetails.Section.Kind(rawValue: argument))
        case "toggle-sidebar":
            controller.split.toggleSidebar(nil)
        case "window-width":
            // `window-width <pt>`: the front window this wide (the height stays).
            guard let window = controller.window, let width = Double(argument) else { return }
            var frame = window.frame
            frame.size.width = max(CGFloat(width), window.minSize.width)
            window.setFrame(frame, display: true)
        case "list-width":
            // `list-width <pt>`: the list column this wide (its narrowest, 260, and up), the sidebar as it is.
            guard let width = Double(argument), let list = setListWidth(CGFloat(width), controller: controller) else { return }
            log("list-width: \(Int(list))")
        case "layout-watch":
            // `layout-watch [reset]`: how often the list's cells were laid out, by class, and the alarms (`LayoutWatch`).
            if argument == "reset" { LayoutWatch.reset() } else { log("layout-watch:\n" + LayoutWatch.summary) }
        case "row-explain":
            // `row-explain <row>`: the list's row as a tree of views (frame, intrinsic width, how hard it resists being
            // cut and hugs), and the constraints holding the cell's width.
            guard let row = Int(argument), row < controller.split.content.notes.table.numberOfRows else { return }
            let table = controller.split.content.notes.table
            table.scrollRowToVisible(row)
            table.enclosingScrollView?.layoutSubtreeIfNeeded()
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) else { log("row-explain: none"); return }
            func walk(_ view: NSView, _ indent: String) {
                let text = (view as? NSTextField).map { " “\($0.stringValue.prefix(20))”" } ?? ""
                log("\(indent)\(type(of: view))\(text) x=\(Int(view.frame.minX)) w=\(Int(view.frame.width)) y=\(Int(view.frame.minY)) h=\(Int(view.frame.height)) ih=\(Int(view.intrinsicContentSize.height)) iw=\(Int(view.intrinsicContentSize.width)) cr=\(Int(view.contentCompressionResistancePriority(for: .horizontal).rawValue)) hug=\(Int(view.contentHuggingPriority(for: .horizontal).rawValue))\((view as? NSStackView).map { " clip=\(Int($0.clippingResistancePriority(for: .horizontal).rawValue))" } ?? "")")
                for sub in view.subviews where !sub.isHidden { walk(sub, indent + "  ") }
            }
            walk(cell, "")
            let ids = (cell.constraints + (cell.superview?.constraints ?? [])).compactMap(\.identifier)
            log("placement=\((cell as? NSTableCellView).map { "\($0.rowPlacement)" } ?? "-") superview=\(cell.superview.map { "\(type(of: $0))" } ?? "nil") ids=\(ids)")
            for constraint in cell.constraintsAffectingLayout(for: .horizontal) { log("  c: \(constraint)") }
        case "row-check":
            // `row-check [<pt>,<pt>,…] [rail]`: every row of the list (or the Inbox rail) inside its column, nothing over
            // another, none cut (`RowCheck`); with widths, the list column set to each in turn, checked once it rests,
            // and how often the cells were laid out meanwhile. Ends with "row-check: ok" or "row-check: FAIL n".
            let words = argument.split(separator: " ").map(String.init)
            let widths = (words.first { $0.first?.isNumber == true } ?? "").split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }
            rowCheck(widths, rail: words.contains("rail"), controller: controller, failures: 0)
        case "layout":
            let views = controller.split.splitView.arrangedSubviews.map { "\(Int($0.frame.width))\($0.isHidden ? "(hidden)" : "")" }
            log("layout: window=\(Int(controller.window?.frame.width ?? 0)) columns=\(views) inspector=\(controller.split.isInspectorOpen ? "\(controller.split.inspector.mode)" : "closed")")
        case "meta":
            func find(_ view: NSView) -> MetaLineView? {
                if let meta = view as? MetaLineView { return meta }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            log("meta: " + (find(controller.split.detail.view)?.debugText ?? "none"))
        case "select-many":
            // The first n rows of the list, as ⌘-clicks do.
            let ids = NoteListContent.build(for: state, library: library).sections.flatMap(\.1).compactMap { item -> UUID? in
                if case .note(let id) = item { return id }
                return nil
            }
            state.selection = Array(ids.prefix(Int(argument) ?? 2))
        case "menu-dump":
            // `menu-dump Entry|AI|File|Format`: the menu bar menu as titles, validated for the open entry (dimmed
            // rows marked "(off)", hidden ones left out), submenus indented.
            guard let menu = NSApp.mainMenu?.items.first(where: { isTitled($0, argument) })?.submenu else { log("menu-dump: none"); return }
            log("== \(argument) ==")
            dumpMenu(menu, controller: controller, indent: "")
            log("--")
        case "toolbar-menu":
            // `toolbar-menu ai|more`: the toolbar's ✦ AI or ⋯ for the open entry, as titles.
            guard let note = controller.openNote else { log("toolbar-menu: no entry"); return }
            let menu = NSMenu()
            EntryToolbarMenu.items(argument == "ai" ? .ai : .more, for: note, in: controller).forEach(menu.addItem)
            log("== toolbar \(argument) · \(EntryKind(note)) \(note.isDeleted ? "deleted" : "") ==")
            dumpMenu(menu, controller: controller, indent: "")
            log("share: \(EntryMenus.share(for: note).map { "\($0)" } ?? "none")")
            log("--")
        case "toolbar-run":
            // `toolbar-run ai|more <title>`: runs a row of the toolbar's ✦ AI or ⋯ as a click on it does.
            let bits = argument.split(separator: " ", maxSplits: 1).map(String.init)
            guard bits.count == 2, let note = controller.openNote else { log("toolbar-run: kind and title needed"); return }
            let rows = EntryToolbarMenu.items(bits[0] == "ai" ? .ai : .more, for: note, in: controller)
            guard let row = rows.first(where: { isTitled($0, bits[1]) }), let action = row.action else { log("toolbar-run: no row \(bits[1])"); return }
            let enabled = isEnabled(row, controller: controller)
            log("toolbar-run \(bits[1]) enabled=\(enabled)")
            guard enabled else { return }
            if !NSApp.sendAction(action, to: nil, from: row) { _ = controller.tryToPerform(action, with: row) }
            DispatchQueue.main.async {
                log("after: page=\(state.page) open=\(controller.openNote?.title ?? "none") pinned=\(controller.openNote?.isPinned ?? false)")
            }
        case "shared-bowls":
            // `shared-bowls on|off <mine>|<shared with me>|<view only>` (bowl names, test data only): those bowls shown
            // as shared, iCloud Sync counting as on or off (`BowlSharing.debugShare`); nothing of the real sharing runs.
            let bits = argument.split(separator: " ", maxSplits: 1).map(String.init)
            guard DataLocation.testFolder != nil, bits.count == 2 else { log("shared-bowls: test data and names needed"); return }
            let ids = bits[1].split(separator: "|", omittingEmptySubsequences: false).map { name in
                library.projects.first { $0.name == String(name) }?.id
            }
            BowlSharing.shared.debugShare(mine: ids.first ?? nil, withMe: ids.count > 1 ? ids[1] : nil,
                                          viewOnly: ids.count > 2 ? ids[2] : nil, available: bits[0] == "on")
            log("shared-bowls \(bits[0]): \(ids.map { $0?.uuidString ?? "-" })")
        case "bowl-menu":
            // `bowl-menu <name>`: the bowl's menu (`BucketActions.addItems`) as titles.
            guard let project = library.projects.first(where: { $0.name == argument }) else { log("bowl-menu: no bowl \(argument)"); return }
            let menu = NSMenu()
            BucketActions.addItems(for: project, to: menu, state: state, window: controller.window)
            log("== bowl \(argument) ==")
            dumpMenu(menu, controller: controller, indent: "")
            log("--")
        case "view-only":
            // `view-only on|off`: the open entry's bowl is treated as shared with me to view only (in memory).
            BowlSharing.shared.debugReadOnly = argument == "on" ? controller.openNote?.projectIDs.first : nil
        case "trash-open":
            // Moves the open entry to Recently Deleted and keeps it open there (test data only).
            guard DataLocation.testFolder != nil, let note = controller.openNote else { log("trash-open: test data only"); return }
            NoteStore.trash(note, in: library.context)
            state.page = .trash
            state.selection = [note.id]
        case "recover-open":
            guard let note = controller.openNote else { return }
            NoteStore.restore(note, in: library.context)
            state.reveal(note)
        case "import-meeting":
            // `import-meeting <file>`: a stereo audio file as a meeting recorded on the Mac with its sound (left the
            // microphone, the user; right the Mac's sound, the others), transcribed the way such a recording is.
            // `scripts/make-meeting-fixture.sh` makes one.
            let url = URL(fileURLWithPath: argument)
            do {
                let fileName = try AudioStore.importFile(from: url)
                let note = Note()
                note.source = .meeting
                note.title = url.deletingPathExtension().lastPathComponent
                note.titleIsCustom = true
                note.statusRaw = ProcessingStatus.recorded.rawValue
                note.audioFileName = fileName
                note.inputName = SystemAudioMix.inputName
                if let info = AudioStore.audioInfo(for: fileName) {
                    note.duration = info.duration
                    note.channelCount = info.channels
                }
                note.speakerMode = .channels
                note.speakers = [
                    Speaker(id: SpeakerAssigner.leftChannelID, name: AppSettings.myName ?? SpeakerName.me, colorIndex: 0),
                    Speaker(id: SpeakerAssigner.rightChannelID, name: SpeakerName.others, colorIndex: 1),
                ]
                library.context.insert(note)
                library.save()
                library.processing.enqueue(.transcript(note.id))
                state.reveal(note)
                log("import-meeting: \(note.title) \(note.id) channels=\(note.channelCount)")
            } catch {
                log("import-meeting: \(error.localizedDescription)")
            }
        case "speakers":
            // `speakers <title>`: the meeting's state, speakers (id, name, seconds of voice) and transcript by speaker.
            // The newest of that title (a replay repeated), also while it is processed (the live transcript then).
            guard let note = library.notes.filter({ $0.title == argument && !$0.isDeleted }).max(by: { $0.createdAt < $1.createdAt })
            else { log("speakers: none"); return }
            log("speakers: \(note.title) status=\(note.status.rawValue) stage=\(library.processing.stages[note.id] ?? "none") mode=\(note.speakerMode.rawValue) error=\(note.errorMessage ?? "none")")
            // The recording after the transcript (`AudioRetention`): its name and whether the file is here.
            log("  audio=\(note.audioFileName ?? "none") here=\(note.hasLocalAudio) elsewhere=\(note.recordingIsElsewhere)")
            for speaker in note.speakers {
                log("  \(speaker.id) \(speaker.name) voice=\(String(format: "%.1f", speaker.voiceSeconds ?? 0))s profile=\(speaker.profileID == nil ? "no" : "yes")")
            }
            for segment in note.segments {
                log("  [\(segment.speakerId ?? "-")] \(String(format: "%.1f–%.1f", segment.start, segment.end)) \(segment.text)")
            }
            log("--")
        case "drag-begin":
            // The agenda as while a to-do is dragged: its empty days of the week as places (`drop-day` on one of them).
            controller.split.content.notes.debugBeginDayDrag()
        case "drop-day", "drop-sidebar":
            // `drop-day <yyyy-MM-dd|nodate|later> <title>[|<title>…]`: the entries of those titles dropped on a day
            // (woday stage 5): on Today on the strip's day, on a bowl's To-dos on the agenda's block.
            // `drop-sidebar today <title>[|…]`: dropped on the sidebar's Today. Both go through the views' own
            // dragging methods (`draggingEntered`, `prepareForDragOperation`, `performDragOperation`), so through the
            // same validate and accept code a drag with the mouse takes (the table and the outline: their data source's
            // validateDrop and acceptDrop, which AppKit calls).
            dropOnDay(parts.first ?? "", argument, controller: controller)
        case "rail":
            // `rail open|close|inbox|todos|nodue|captured|bowl <name>|smart <name>|filter <kind|all>|focus`: the Inbox
            // rail (woday stage 6) as its menu and buttons set it.
            railCommand(argument, controller: controller)
        case "rail-add", "rail-add-todo":
            // `rail-add <text>` (Return) / `rail-add-todo <text>` (⌘Return): typed into "New in Inbox" and sent with
            // that key, through the field's own key handling.
            railAdd(argument, todo: parts.first == "rail-add-todo", controller: controller)
        case "list-views":
            // The list's row views as they are in the table (left from an update too): how many, against its rows, and
            // which stand where another one stands.
            let table = controller.split.content.notes.table
            let rowViews = table.subviews.compactMap { $0 as? NSTableRowView }
            var seen: [Int: Int] = [:]
            for view in rowViews { seen[Int(view.frame.minY), default: 0] += 1 }
            let doubled = seen.filter { $0.value > 1 }.keys.sorted()
            let texts = rowViews.sorted { $0.frame.minY < $1.frame.minY }.map { view in
                "\(Int(view.frame.minY))\(view.isHidden ? "h" : "")\(view.alphaValue < 1 ? "a\(String(format: "%.1f", view.alphaValue))" : ""):" + (texts(view).first ?? "-")
            }
            log("list-views: rows=\(table.numberOfRows) rowViews=\(rowViews.count) doubled=\(doubled) | " + texts.joined(separator: " | "))
        case "rail-rows", "list-rows":
            // Each row's height against what its cell asks for at its width (a cut row: "cut").
            let table = parts.first == "rail-rows" ? controller.split.inspector.rail.table : controller.split.content.notes.table
            var lines: [String] = []
            for row in 0..<table.numberOfRows {
                guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView else { continue }
                let height = table.rect(ofRow: row).height
                let fitting = cell.fittingSize.height
                let title = (cell as? NoteCellView)?.noteID.flatMap { library.note($0)?.displayTitle } ?? "\(type(of: cell))"
                lines.append("\(row) \(title) h=\(Int(height)) fit=\(Int(fitting)) w=\(Int(cell.frame.width))" + (fitting > height + 1 ? " CUT" : ""))
            }
            log("\(parts.first ?? ""): " + lines.joined(separator: " | "))
        case "rail-dump":
            log(controller.split.inspector.rail.debugDump)
            log("rail lit rows=\(controller.split.inspector.rail.table.selectedRowIndexes.map { $0 }) list lit rows=\(controller.split.content.notes.table.selectedRowIndexes.map { $0 }) open=\(controller.openNote?.displayTitle ?? "none")")
        case "rail-select":
            // `rail-select <title>`: a click on that row of the rail.
            let rail = controller.split.inspector.rail
            guard let row = rail.debugRow(titled: argument) else { log("rail-select: no row \(argument)"); return }
            rail.table.selectRowIndexes([row], byExtendingSelection: false)
            DispatchQueue.main.async {
                log("rail-select: open=\(controller.openNote?.displayTitle ?? "none") railRows=\(rail.table.selectedRowIndexes.map { $0 }) listRows=\(controller.split.content.notes.table.selectedRowIndexes.map { $0 })")
            }
        case "rail-drop":
            // `rail-drop <yyyy-MM-dd|nodate|later|sidebar> <title>[|<title>…]`: those rows of the rail dragged (their
            // pasteboard as the rail's table writes it) and dropped on a day: the strip (Today), the agenda's block
            // (To-dos, a bowl's To-dos) or the sidebar's Today, through the same code as `drop-day`/`drop-sidebar`.
            let bits = argument.split(separator: " ", maxSplits: 1).map(String.init)
            guard bits.count == 2 else { log("rail-drop: day and titles needed"); return }
            let rail = controller.split.inspector.rail
            let titles = bits[1].split(separator: "|").map(String.init)
            let rows = titles.compactMap { rail.debugRow(titled: $0) }
            guard rows.count == titles.count else { log("rail-drop: not in the rail \(titles)"); return }
            let sidebar = bits[0] == "sidebar"
            dropOnDay(sidebar ? "drop-sidebar" : "drop-day", (sidebar ? "today" : bits[0]) + " " + bits[1], controller: controller) { pasteboard in
                rail.debugWriteDrag(rows: rows, to: pasteboard)
            }
            rail.onDragEnded?()
        case "hover-end":
            for view in [controller.split.content.view, controller.split.detail.view] {
                (view as? NSDraggingDestination)?.draggingExited?(nil)
            }
        default:
            log("unknown command \(command)")
        }
    }

    /// Sets the list column's width (the sidebar as it is); the width it has then.
    @discardableResult
    private static func setListWidth(_ width: CGFloat, controller: MainWindowController) -> CGFloat? {
        guard let list = controller.split.splitView.arrangedSubviews.dropFirst().first,
              let sidebar = controller.split.splitView.arrangedSubviews.first else { return nil }
        let start = sidebar.isHidden ? 0 : sidebar.frame.maxX + controller.split.splitView.dividerThickness
        controller.split.splitView.setPosition(start + width, ofDividerAt: 1)
        controller.split.splitView.layoutSubtreeIfNeeded()
        return list.frame.width
    }

    /// `row-check`: the widths one after the other. At each, after 0.6 s every row is scrolled into view, one a turn
    /// of the run loop (as a scroll does, so reused cells count once a turn), then, once the heights measured again
    /// are in, the layout passes are read and every row checked (`RowCheck`).
    private static func rowCheck(_ widths: [CGFloat], rail: Bool, controller: MainWindowController, failures: Int) {
        var widths = widths
        let width = widths.isEmpty ? nil : widths.removeFirst()
        let table = rail ? controller.split.inspector.rail.table : controller.split.content.notes.table
        LayoutWatch.reset()
        if let width { setListWidth(width, controller: controller) }
        func visit(_ row: Int) {
            guard row < table.numberOfRows else {
                table.scrollRowToVisible(0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { report() } }
                return
            }
            table.scrollRowToVisible(row)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { MainActor.assumeIsolated { visit(row + 1) } }
        }
        func report() {
            let alarms = LayoutWatch.alarms
            let peak = LayoutWatch.tallies.values.map(\.peakTurn).max() ?? 0
            let peakSecond = LayoutWatch.tallies.values.map(\.peakSecond).max() ?? 0
            let layouts = LayoutWatch.tallies.values.map(\.layouts).reduce(0, +)
            let refits = LayoutWatch.tallies.values.map(\.refits).reduce(0, +)
            let recent = LayoutWatch.recent
            let result = RowCheck.problems(in: table) { cell in
                (cell as? NoteCellView)?.noteID.flatMap { Library.shared.note($0)?.displayTitle } ?? (DebugDriver.texts(cell).first ?? "\(type(of: cell))")
            }
            let column = Int(table.tableColumns.first?.width ?? 0)
            log("row-check list=\(Int(table.enclosingScrollView?.frame.width ?? 0)) column=\(column) rows=\(result.rows) layouts=\(layouts) refits=\(refits) peakTurn=\(peak) peakSecond=\(peakSecond) problems=\(result.problems.count) alarms=\(alarms.count)")
            for problem in result.problems { log("  " + problem) }
            for alarm in alarms { log("  ALARM " + alarm) }
            if !alarms.isEmpty { log("  last refits: " + recent.joined(separator: ", ")) }
            let total = failures + result.problems.count + alarms.count
            if widths.isEmpty {
                log(total == 0 ? "row-check: ok" : "row-check: FAIL \(total)")
            } else {
                rowCheck(widths, rail: rail, controller: controller, failures: total)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { visit(0) } }
    }

    /// Writes a menu's rows: dimmed ones "(off)", hidden ones left out, ticks "✓", key equivalents in brackets.
    /// Whether a menu item is the one the script names: by what it shows, or by the English text in another language.
    private static func isTitled(_ item: NSMenuItem, _ name: String) -> Bool {
        // A word with two meanings has keys of its own ("menu.file", "action.file"), named after the English text.
        ([name] + ["menu.", "action.", "style."].map { $0 + name.lowercased() })
            .contains { item.title == Bundle.main.localizedString(forKey: $0, value: name, table: nil) } || item.title == name
    }

    private static func dumpMenu(_ menu: NSMenu, controller: MainWindowController, indent: String) {
        menu.delegate?.menuNeedsUpdate?(menu)
        for item in menu.items {
            if item.isSeparatorItem { log(indent + "———"); continue }
            let enabled = isEnabled(item, controller: controller)
            if item.isHidden { continue }
            var key = ""
            if !item.keyEquivalent.isEmpty {
                let mods = item.keyEquivalentModifierMask
                key = (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "") + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.command) ? "⌘" : "")
                key += item.keyEquivalent == "\u{8}" ? "⌫" : item.keyEquivalent.uppercased()
                key = " [\(key)]"
            }
            log(indent + item.title + key + (item.state == .on ? " ✓" : "") + (enabled ? "" : " (off)") + (item.submenu != nil ? " ▸" : ""))
            if let sub = item.submenu, enabled { dumpMenu(sub, controller: controller, indent: indent + "    ") }
        }
    }

    /// Whether a row is enabled as the menu bar would show it: its own target, else the first responder of the window
    /// that answers its action.
    private static func isEnabled(_ item: NSMenuItem, controller: MainWindowController) -> Bool {
        guard let action = item.action else { return item.submenu != nil || item.isEnabled }
        if let target = item.target as AnyObject? {
            if let validating = target as? NSMenuItemValidation { return validating.validateMenuItem(item) }
            return item.isEnabled
        }
        var responder: NSResponder? = controller.window?.firstResponder
        while let current = responder {
            if current.responds(to: action) {
                if let validating = current as? NSMenuItemValidation { return validating.validateMenuItem(item) }
                return true
            }
            responder = current.nextResponder
        }
        if controller.responds(to: action) { return controller.validateMenuItem(item) }
        if NSApp.delegate?.responds(to: action) == true { return true }
        return false
    }

    private static var nextSequence = 1000

    /// `write`: puts the drag on the pasteboard as its source does (the rail's table); nil: the notes of the titles.
    private static func dropOnDay(_ command: String, _ argument: String, controller: MainWindowController,
                                  write: ((NSPasteboard) -> Bool)? = nil) {
        let bits = argument.split(separator: " ", maxSplits: 1).map(String.init)
        guard bits.count == 2 else { log("\(command): day and titles needed"); return }
        let library = Library.shared
        let titles = bits[1].split(separator: "|").map(String.init)
        let notes = titles.compactMap { title in library.notes.first { !$0.isDeleted && $0.displayTitle == title } }
        guard notes.count == titles.count else { log("\(command): not found \(titles)"); return }
        let pasteboard = NSPasteboard(name: .init("PorridgeDebugDayDrop"))
        if let write {
            guard write(pasteboard) else { log("\(command): the source wrote nothing"); return }
        } else {
            NotePasteboard.write(notes, to: pasteboard)
        }
        func info(at point: NSPoint) -> DebugDraggingInfo {
            DebugDraggingInfo(pasteboard: pasteboard, window: controller.window, location: point, mask: [.move, .copy])
        }
        if command == "drop-sidebar" {
            // The outline's own data source methods, as AppKit calls them (its drag machinery wants a real drag).
            let sidebar = controller.split.sidebar
            guard bits[0] == "today", let (outline, point, item) = sidebar.debugDropPoint(for: .today) else { log("drop-sidebar: today only"); return }
            let drag = info(at: point)
            let operation = sidebar.outlineView(outline, validateDrop: drag, proposedItem: item, proposedChildIndex: NSOutlineViewDropOnItemIndex)
            log("drop-sidebar today: operation=\(operation.rawValue) hint=\(DayDropHint.lastShown ?? "none")")
            if !operation.isEmpty {
                log("drop-sidebar performed: \(sidebar.outlineView(outline, acceptDrop: drag, item: item, childIndex: NSOutlineViewDropOnItemIndex)) toast=\(UndoToast.shared.current?.message ?? "none")")
            } else {
                log("drop-sidebar refused")
            }
        } else if controller.state.page == .today {
            // The strip's own dragging methods.
            let strip = controller.split.content.notes.dayStrip
            strip.superview?.layoutSubtreeIfNeeded()
            guard let cell = strip.cell(for: bits[0]) else { log("drop-day: \(bits[0]) not in the strip"); return }
            let drag = info(at: cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil))
            let operation = strip.draggingEntered(drag)
            log("drop-day \(bits[0]): operation=\(operation.rawValue) hint=\(DayDropHint.lastShown ?? "none")")
            if !operation.isEmpty, strip.prepareForDragOperation(drag) {
                log("drop-day performed: \(strip.performDragOperation(drag)) toast=\(UndoToast.shared.current?.message ?? "none")")
            } else {
                strip.draggingExited(drag)
                log("drop-day refused")
            }
        } else {
            // The table's data source methods, as AppKit calls them while a drag is over a row and on the drop.
            let list = controller.split.content.notes
            guard let row = list.debugRow(ofBlock: bits[0]) else { log("drop-day: no block \(bits[0])"); return }
            let table = list.table
            let rect = table.rect(ofRow: row)
            let drag = info(at: table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
            guard let source = table.dataSource as? NoteListDataSource else { return }
            let operation = source.tableView(table, validateDrop: drag, proposedRow: row, proposedDropOperation: .on)
            log("drop-day \(bits[0]): operation=\(operation.rawValue) hint=\(DayDropHint.lastShown ?? "none")")
            if !operation.isEmpty {
                log("drop-day performed: \(source.tableView(table, acceptDrop: drag, row: row, dropOperation: .on)) toast=\(UndoToast.shared.current?.message ?? "none")")
            } else {
                log("drop-day refused")
            }
            source.onDragEnded?()
        }
        log("\(command) due: " + notes.map { "\($0.displayTitle)=\($0.todoDue ?? "none") todo=\($0.isTodo)" }.joined(separator: ", "))
    }

    private static func railCommand(_ argument: String, controller: MainWindowController) {
        let words = argument.split(separator: " ", maxSplits: 1).map(String.init)
        let state = controller.state
        let library = Library.shared
        let rest = words.count > 1 ? words[1] : ""
        switch words.first ?? "" {
        case "open": controller.split.show(.inbox)
        case "close": if controller.split.isInspectorOpen { controller.split.toggleInspector(nil) }
        case "focus": controller.split.inspector.rail.focusField()
        case "inbox": state.railScope = .inbox
        case "todos": state.railScope = .todos
        case "nodue": state.railScope = .noDueDate
        case "captured": state.railScope = .capturedToday
        case "bowl":
            guard let bowl = library.projects.first(where: { $0.name == rest }) else { log("rail: no bowl \(rest)"); return }
            state.railScope = .bowl(bowl.id)
        case "smart":
            guard let filter = SmartFilterStore.shared.filters.first(where: { $0.name == rest }) else { log("rail: no smart filter \(rest)"); return }
            state.railScope = .smartFilter(filter.id)
        case "filter":
            state.railKind = InboxRail.kinds.first { $0.rawValue == rest || $0.title.lowercased() == rest.lowercased() }
        case "menu":
            // The scope menu as titles (ticked "✓", counts in brackets).
            func lines(_ menu: NSMenu, _ indent: String) -> [String] {
                menu.items.flatMap { item -> [String] in
                    if item.isSeparatorItem { return [indent + "———"] }
                    let line = indent + item.title + (item.badge.map { " (\($0.stringValue ?? ""))" } ?? "") + (item.state == .on ? " ✓" : "") + (item.submenu != nil ? " ▸" : "")
                    return [line] + (item.submenu.map { lines($0, indent + "    ") } ?? [])
                }
            }
            log("rail menu: " + lines(controller.split.inspector.rail.scopeMenu(), "").joined(separator: " | "))
            return
        default:
            log("rail: open|close|focus|inbox|todos|nodue|captured|bowl <name>|smart <name>|filter <kind|all>|menu")
            return
        }
        DispatchQueue.main.async {
            log("rail: inspector=\(controller.split.isInspectorOpen ? "\(controller.split.inspector.mode)" : "closed") scope=\(state.railScope) kind=\(state.railKind?.rawValue ?? "all") responder=\(controller.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
        }
    }

    /// Types into the rail's capture line and sends Return (or ⌘Return) through the field: Return as the field
    /// editor's newline command, ⌘Return as the key event the field takes before its editor.
    private static func railAdd(_ text: String, todo: Bool, controller: MainWindowController) {
        let rail = controller.split.inspector.rail
        let field = rail.field
        guard controller.window?.makeFirstResponder(field) == true, let editor = field.currentEditor() as? NSTextView else {
            log("rail-add: the field takes no keyboard (rail closed?)"); return
        }
        field.stringValue = text
        let before = Set(Library.shared.notes.map(\.id))
        if todo {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                               windowNumber: controller.window?.windowNumber ?? 0, context: nil, characters: "\r",
                                               charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { return }
            log("rail-add-todo: taken=\(field.performKeyEquivalent(with: event))")
        } else {
            _ = rail.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let made = Library.shared.notes.filter { !before.contains($0.id) }
            log("rail-add: field=\"\(field.stringValue)\" made=" + made.map { note in
                "\(note.isTodo ? "todo" : note.isLink ? "link" : "note") \(note.displayTitle) due=\(note.todoDue ?? "none") bowl=\(note.projectIDs.first.flatMap { UUID(uuidString: $0) }.flatMap { Library.shared.project($0)?.name } ?? "Inbox")"
            }.joined(separator: ", ") + " toast=\(UndoToast.shared.current?.message ?? "none") responder=\(controller.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
        }
    }

    /// A drag that did not come from the mouse, for `drop`.
    final class DebugDraggingInfo: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingDestinationWindow: NSWindow?
        let draggingLocation: NSPoint
        let draggingSequenceNumber: Int
        let draggingSourceOperationMask: NSDragOperation
        @MainActor init(pasteboard: NSPasteboard, window: NSWindow?, location: NSPoint, mask: NSDragOperation = .copy) {
            draggingSourceOperationMask = mask
            draggingPasteboard = pasteboard
            draggingDestinationWindow = window
            draggingLocation = location
            DebugDriver.nextSequence += 1
            draggingSequenceNumber = DebugDriver.nextSequence
        }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// The find bar of the open note as the user works it: Replace All with the bar's own fields and action.
    private static func findReplaceAll(_ argument: String, controller: MainWindowController) {
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let pieces = argument.components(separatedBy: "|")
        guard pieces.count == 2, let root = controller.window?.contentView,
              let textView = views(root).lazy.compactMap({ $0 as? NotePlatformTextView }).first,
              let scroll = textView.enclosingScrollView else { log("find-replace-all: no editor"); return }
        controller.window?.makeFirstResponder(textView)
        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        textView.performTextFinderAction(show)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let fields = views(scroll).compactMap { $0 as? NSTextField }.filter(\.isEditable)
            guard let search = fields.first(where: { $0 is NSSearchField }),
                  let replace = fields.first(where: { !($0 is NSSearchField) }) else { log("find-replace-all: no find bar"); return }
            search.stringValue = pieces[0]
            if let action = search.action { NSApp.sendAction(action, to: search.target, from: search) }
            replace.stringValue = pieces[1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let all = NSMenuItem()
                all.tag = NSTextFinder.Action.replaceAll.rawValue
                textView.performTextFinderAction(all)
                let note = controller.split.detail.noteDetail?.note
                log("replaced: \(note?.text.debugDescription ?? "-") undo=\(textView.undoManager?.undoActionName ?? "-")")
                textView.undoManager?.undo()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    log("undone: \(note?.text.debugDescription ?? "-") canUndo=\(textView.undoManager?.canUndo == true)")
                }
            }
        }
    }

    /// The appointment in the detail column (`AppointmentDetailViewController`), one line per part of its page:
    /// `title`, `meta` (the meta line's text), `heading`, `linked` (a linked entry's button), `buttons` (the row of
    /// Record Meeting, New Note and New To-do), each with its frame's width and height.
    private static func appointmentDump(_ controller: MainWindowController) {
        guard let page = controller.split.detail.children.first(where: { $0 is AppointmentDetailViewController }) else {
            log("appointment-dump: no appointment open")
            return
        }
        page.view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSStackView? {
            if let stack = view as? NSStackView, stack.accessibilityIdentifier() == "AppointmentPage" { return stack }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        func textViews(_ view: NSView) -> [String] {
            var found: [String] = []
            if let text = view as? NSTextView, !text.string.isEmpty { found.append(text.string) }
            for sub in view.subviews where !sub.isHidden { found += textViews(sub) }
            return found
        }
        guard let stack = find(page.view) else { log("appointment-dump: no page"); return }
        var lines = ["appointment-dump: \(controller.state.openAppointment?.title ?? "-") width=\(Int(stack.bounds.width))"]
        var seenHeading = false
        for (index, view) in stack.arrangedSubviews.enumerated() where !view.isHidden {
            let size = "\(Int(view.frame.width))x\(Int(view.frame.height))"
            switch view {
            case is MetaLineView:
                lines.append("meta [\(size)]: " + textViews(view).joined(separator: " "))
            case let list as LinkedEntriesList:
                // Each linked entry's row: its symbol (the kind), title and day.
                for row in list.arrangedSubviews where row is NSButton {
                    let symbol = Self.firstImage(in: row)?.accessibilityDescription ?? "-"
                    lines.append("linked [\(Int(row.frame.width))x\(Int(row.frame.height))]: \(symbol) | " + texts(row).joined(separator: " | "))
                }
            case let button as NSButton:
                lines.append("linked [\(size)]: \(button.title)")
            case let field as NSTextField:
                let kind = index == 0 ? "title" : (seenHeading ? "text" : "heading")
                if kind == "heading" { seenHeading = true }
                lines.append("\(kind) [\(size)]: \(field.stringValue)")
            case let row as NSStackView:
                let titles = row.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
                lines.append("buttons [\(size)]: " + titles.joined(separator: " | "))
            case let flow as FlowView:
                // The actions, each with the line it stands on (its top).
                let titles = flow.subviews.compactMap { view in (view as? NSButton).map { "\($0.title)@\(Int(view.frame.minY))" } }
                lines.append("buttons [\(size)]: " + titles.joined(separator: " | "))
            default:
                lines.append("\(type(of: view)) [\(size)]: " + (texts(view) + textViews(view)).joined(separator: " "))
            }
        }
        log(lines.joined(separator: "\n"))
    }

    private static func dump() {
        for window in NSApp.windows {
            log("window \(window.title) visible=\(window.isVisible) frame=\(window.frame) toolbar=\(window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])")
        }
        log("notes=\(Library.shared.notes.count) projects=\(Library.shared.projects.count)")
        let today = TodayCalendar.shared
        log("calendar=\(today.status) appointments=\(today.appointments.map(\.title)) todos=\(TodayTodos.open(Library.shared.notes).count) links=\(AppointmentLinks.shared.ledger.notes.count)")
    }
}
#endif
