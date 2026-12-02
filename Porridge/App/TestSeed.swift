#if DEBUG
import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Data for the UI tests, only in debug builds: `-seedMeetingWithTasks <title>` adds a summarized meeting whose
/// summary has three tasks (the user's, somebody else's with a date, nobody's), in a new bowl of the same name.
/// `-seedTodos <prefix>` adds four open to-dos: "<prefix> long overdue" (due 1 January 2000, in a new bowl named
/// <prefix>), "<prefix> today", "<prefix> upcoming" (in five days) and "<prefix> no date"; with `-seedTodoCount <n>`
/// n more without a due day. `-seedTodoRounds <prefix>` (with `-emptyStore YES`) adds "<prefix> subtasks" (one of its
/// two subtasks ticked, the ring) and "<prefix> repeating" (due today, daily), both due today.
enum TestSeed {
    /// Also the Mac driver's `seed-plan`.
    @MainActor @discardableResult
    static func seedAppointmentPlan(_ context: ModelContext) -> Note {
        let plan = Note()
        plan.title = "Club Plan 2027"
        plan.titleIsCustom = true
        plan.source = .share
        plan.text = "Plan 2027 (as of 29.11.2026)"
        plan.summary = """
        ## Summary
        The club's dates for 2027: training days, courses and a camp.

        ## Appointments
        - New Year Training | 2027-01-03 10:00–13:00 | Hall West |
        - Starter Cup | 2027-02-06 | Nordenham |
        - Easter Camp | 2027-04-03 09:00 – 2027-04-04 16:00 | Westerstede |
        - Summer Course | 2027-07-10 09:00–19:00 | Hall West |
        - Outing | 2027-07-04 10:00–13:00 | Remels | with picnic
        """
        plan.summaryModel = "Test"
        plan.summarizedAt = Date()
        context.insert(plan)
        try? context.save()
        return plan
    }

    @MainActor
    static func run(_ container: ModelContainer) {
        // `-resetWhatsNew YES`: the What's New card shows again (a launch argument would override what "Got It" sets).
        if UserDefaults.standard.bool(forKey: "resetWhatsNew") { UserDefaults.standard.removeObject(forKey: WhatsNew.seenKey) }
        seedTodos(container)
        seedTodoRounds(container.mainContext)
        seedReminderTodos(container.mainContext)
        runAddTodoIntent()
        seedAppointment(container)
        if UserDefaults.standard.bool(forKey: "seedTimeline"), UserDefaults.standard.bool(forKey: "emptyStore") { seedTimeline(container.mainContext) }
        if UserDefaults.standard.bool(forKey: "seedEntryKinds") { seedEntryKinds(container.mainContext) }
        if UserDefaults.standard.bool(forKey: "seedAppointmentKinds"), UserDefaults.standard.bool(forKey: "emptyStore") {
            seedAppointmentKinds(container.mainContext)
        }
        if UserDefaults.standard.bool(forKey: "seedTodoKinds"), UserDefaults.standard.bool(forKey: "emptyStore") { seedTodoKinds(container.mainContext) }
        // Only on the store in memory: added on every launch, it would pile up in a real one.
        if UserDefaults.standard.bool(forKey: "seedInbox"), UserDefaults.standard.bool(forKey: "emptyStore") { seedInbox(container.mainContext) }
        if UserDefaults.standard.bool(forKey: "seedDomainLinks"), UserDefaults.standard.bool(forKey: "emptyStore") { seedDomainLinks(container.mainContext) }
        // `-seedInboxCount <n>` (with `-emptyStore YES`): n plain notes in the Inbox, for a badge with three digits.
        let count = UserDefaults.standard.integer(forKey: "seedInboxCount")
        if count > 0, UserDefaults.standard.bool(forKey: "emptyStore") {
            for index in 1...count {
                let note = Note()
                note.source = .note
                note.title = "Inbox note \(index)"
                container.mainContext.insert(note)
            }
            try? container.mainContext.save()
        }
        // `-seedAppointmentPlan YES` (with `-emptyStore YES`): shared text "Club Plan 2027" whose summary lists five
        // appointments (`SummaryEvents`), as a date plan shared from a PDF gives them.
        if UserDefaults.standard.bool(forKey: "seedAppointmentPlan"), UserDefaults.standard.bool(forKey: "emptyStore") {
            seedAppointmentPlan(container.mainContext)
        }
        // `-seedMultipagePDF YES` (with `-emptyStore YES`): a PDF of three pages in the Inbox, "Lease Agreement", for
        // the page editor's Split Every Page (test run on afc0fe8: there was no seed with more than one page).
        if UserDefaults.standard.bool(forKey: "seedMultipagePDF"), UserDefaults.standard.bool(forKey: "emptyStore") {
            let note = Note()
            note.title = "Lease Agreement"
            note.titleIsCustom = true
            note.source = .share
            note.attachments = [Attachment(fileName: "seed-lease.pdf", name: "Lease Agreement.pdf", kindRaw: Attachment.Kind.pdf.rawValue)]
            SeedFiles.pages("seed-lease.pdf", title: "Lease Agreement", count: 3)
            note.pageText = "Lease Agreement. Page 1 of 3. Page 2 of 3. Page 3 of 3."
            note.statusRaw = ProcessingStatus.ready.rawValue
            container.mainContext.insert(note)
            try? container.mainContext.save()
        }
        // `-seedSharedBowls on|off` (with `-emptyStore YES`): three bowls shown as shared (`BowlSharing.debugShare`),
        // "Garden" mine, "Book Club" shared with me, "Recipes" shared with me to view only, each with two entries;
        // `on`/`off` stands for iCloud Sync. Nothing of the real sharing runs.
        if let mode = UserDefaults.standard.string(forKey: "seedSharedBowls"), UserDefaults.standard.bool(forKey: "emptyStore") {
            seedSharedBowls(container.mainContext, available: mode == "on")
        }
        // `-seedRecordingToTranscribe YES` (with `-emptyStore YES`): "Stub Recording", a recorded meeting with a short
        // silent file on this device, waiting for its transcript; with `-transcriptStub YES` it gets a stand-in
        // transcript at launch (`resumePending`), then `AudioRetention` deletes the file unless `-keepAudio YES`.
        if UserDefaults.standard.bool(forKey: "seedRecordingToTranscribe"), UserDefaults.standard.bool(forKey: "emptyStore") {
            seedRecordingToTranscribe(container.mainContext)
        }
        if UserDefaults.standard.bool(forKey: "seedOldRecording"), UserDefaults.standard.bool(forKey: "emptyStore") {
            seedOldRecording(container.mainContext)
        }
        guard let title = UserDefaults.standard.string(forKey: "seedMeetingWithTasks"), !title.isEmpty else { return }
        let context = container.mainContext
        // Made again on every launch (the launch argument stays set): what an earlier launch left goes first.
        let earlier = notes(in: context) { $0.title == title && $0.source == .meeting }
        let earlierIDs = Set(earlier.map(\.id.uuidString))
        removeSeeded(earlier + notes(in: context) { $0.todoSourceID.map(earlierIDs.contains) ?? false }, bowlsNamed: [title], in: context)
        let bucket = NoteFolder(name: title)
        context.insert(bucket)
        let meeting = Note()
        meeting.title = title
        meeting.titleIsCustom = true
        meeting.source = .meeting
        meeting.segments = [TranscriptSegment(start: 0, end: 5, text: "Let's wrap up.")]
        meeting.projectIDs = [Projects.key(bucket)]
        meeting.filedAt = Date()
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
        context.insert(meeting)
        try? context.save()
        UserDefaults.standard.removeObject(forKey: "seedMeetingWithTasks")
    }

    /// A short silent recording in the folder on this device; nil when it could not be written.
    private static func silentRecording() -> String? {
        let name = AudioStore.newFileName(extension: "caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        guard let file = try? AVAudioFile(forWriting: AudioStore.localURL(for: name), settings: format.settings),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000) else { return nil }
        buffer.frameLength = 32_000
        try? file.write(from: buffer)
        return name
    }

    /// `-seedOldRecording YES` (with `-emptyStore YES`; Mac: the driver's `seed-old-recording`): "Old Recording", a
    /// meeting transcribed three days ago whose recording is still on this device, as the recordings from before
    /// `AudioRetention` are; with `-askRecordingCleanup YES` the question about them comes a few seconds after launch.
    @MainActor
    static func seedOldRecording(_ context: ModelContext) {
        guard let name = silentRecording() else { return }
        let note = Note()
        note.title = "Old Recording"
        note.titleIsCustom = true
        note.source = .meeting
        note.audioFileName = name
        note.duration = 2
        note.segments = [TranscriptSegment(start: 0, end: 2, text: "A meeting from before, transcribed long ago.")]
        note.statusRaw = ProcessingStatus.ready.rawValue
        note.createdAt = Date().addingTimeInterval(-3 * 86_400)
        note.updatedAt = note.createdAt
        context.insert(note)
        try? context.save()
    }

    @MainActor
    private static func seedRecordingToTranscribe(_ context: ModelContext) {
        guard let name = silentRecording() else { return }
        let note = Note()
        note.title = "Stub Recording"
        note.titleIsCustom = true
        note.source = .meeting
        note.audioFileName = name
        note.duration = 2
        note.statusRaw = ProcessingStatus.recorded.rawValue
        context.insert(note)
        try? context.save()
    }

    /// `-seedAppointment <bowl>`: an appointment today 18:00–22:00 ("Board Meeting", only in memory, no calendar
    /// touched) filed into a new bowl of that name, for looking at the Today page's appointment row.
    @MainActor
    private static func seedAppointment(_ container: ModelContainer) {
        guard let name = UserDefaults.standard.string(forKey: "seedAppointment"), !name.isEmpty else { return }
        let context = container.mainContext
        removeSeeded([], bowlsNamed: [name], in: context)
        let bowl = NoteFolder(name: name)
        context.insert(bowl)
        try? context.save()
        let day = Calendar.current.startOfDay(for: TodayClock.now)
        let start = Calendar.current.date(byAdding: .hour, value: 18, to: day) ?? day
        let end = Calendar.current.date(byAdding: .hour, value: 22, to: day) ?? day
        let appointment = CalendarAppointment(id: "seeded-appointment", title: "Board Meeting", start: start, end: end, isAllDay: false, calendarName: "Work",
                                              calendarID: "cal-work")
        TodayCalendar.shared.addForTesting(appointment)
        AppointmentLinks.shared.setBowl(Projects.key(bowl), for: appointment, notes: [], in: context)
    }

    /// `-seedTimeline YES` (with `-emptyStore YES`; the Mac driver's `seed-timeline`): a day for Today's timeline, only
    /// in memory as far as the calendar goes: "Mia's birthday" all day, "Standup" 8:00–8:15, "Design Sync" 9:00–9:30,
    /// "Sprint Planning" 10:00–11:00 and "1:1 with Sam" 11:00–11:30 (one right after the other), "Lunch with Jonas"
    /// 12:30–13:30 with the note "Questions for Jonas" and the to-do "Book table for Friday" (due the coming Friday)
    /// linked under it, filed with both into the bowl "Jonas" (which also has "Ideas for the trip" and the to-do "Send
    /// photos from the hike"), "Dentist" 15:30–16:15 and "Westerstede: Sitzung
    /// des Bauausschusses im Rathaus" 17:30–18:30 (a title of two lines) today, in the colors of a work calendar (sky),
    /// a personal one (green) and one of the council (violet) for the bars of the timeline; and three to-dos due today:
    /// "Pick up passport photos" with a reminder at 17:00, "Send offsite agenda to Mia" (high priority) and "Call plumber
    /// about the leak"
    /// (due yesterday, for the card "From Yesterday"); for "Done Today", today's ring and "Captured Today" also "Book the
    /// venue" (done today), the note "Gift ideas for Lena" and the link "Best induction hobs 2026", made today; for the week
    /// strip "Return library books", due in two days.
    @MainActor
    static func seedTimeline(_ context: ModelContext, now: Date = TodayClock.now) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        let work = "#1BADF8", home = "#63DA38", council = "#CC73E1"
        // The calendars they are in ("Work", "Home", "Council"), so Settings' "Show" switches act on them in test runs.
        func calendarOf(_ color: String) -> (id: String, name: String) {
            color == work ? ("cal-work", "Work") : color == home ? ("cal-home", "Home") : ("cal-council", "Council")
        }
        func appointment(_ id: String, _ title: String, _ start: Date, _ end: Date, _ color: String, location: String? = nil) -> CalendarAppointment {
            CalendarAppointment(id: id, title: title, start: start, end: end, isAllDay: false, calendarName: calendarOf(color).name,
                                calendarID: calendarOf(color).id, location: location, calendarColor: color)
        }
        let lunch = appointment("seeded-lunch", "Lunch with Jonas", at(12, 30), at(13, 30), home, location: "Café Laurin")
        let appointments = [
            CalendarAppointment(id: "seeded-birthday", title: "Mia's birthday", start: day, end: TodayDay.step(day, by: 1), isAllDay: true,
                                calendarName: "Home", calendarID: "cal-home", calendarColor: home),
            appointment("seeded-standup", "Standup", at(8, 0), at(8, 15), work),
            appointment("seeded-sync", "Design Sync", at(9, 0), at(9, 30), work),
            appointment("seeded-planning", "Sprint Planning", at(10, 0), at(11, 0), work),
            appointment("seeded-one-on-one", "1:1 with Sam", at(11, 0), at(11, 30), work),
            lunch,
            appointment("seeded-dentist", "Dentist", at(15, 30), at(16, 15), home),
            appointment("seeded-council", "Westerstede: Sitzung des Bauausschusses im Rathaus", at(17, 30), at(18, 30), council),
        ]
        for appointment in appointments { TodayCalendar.shared.addForTesting(appointment) }
        let today = Todos.dueKey(day)
        let yesterday = Todos.dueKey(TodayDay.step(day, by: -1))
        let titles = ["Pick up passport photos", "Send offsite agenda to Mia", "Call plumber about the leak"]
        let extras = ["Book the venue", "Gift ideas for Lena", "Best induction hobs 2026", "Return library books", "Questions for Jonas",
                      "Book table for Friday", "Ideas for the trip", "Send photos from the hike"]
        removeSeeded(notes(in: context) { titles.contains($0.title) || extras.contains($0.title) }, bowlsNamed: ["Jonas"], in: context)
        // Made earlier today (at most at the clock's time, so they count as today's at any hour).
        func earlier(_ hour: Int, _ minute: Int) -> Date { min(at(hour, minute), now) }
        let done = Note()
        done.title = extras[0]
        done.titleIsCustom = true
        done.source = .note
        done.todoState = .done
        done.todoDueDay = today
        done.todoDoneAt = earlier(7, 40)
        done.createdAt = earlier(7, 30)
        context.insert(done)
        let idea = Note()
        idea.title = extras[1]
        idea.titleIsCustom = true
        idea.source = .note
        idea.createdAt = earlier(7, 55)
        context.insert(idea)
        let link = Note()
        link.title = extras[2]
        link.titleIsCustom = true
        link.source = .link
        link.url = "https://example.com/induction-hobs"
        link.createdAt = earlier(7, 45)
        context.insert(link)
        // Due in two days, for a green dot further along the week strip; made long before, so not captured today.
        let later = Note()
        later.title = extras[3]
        later.titleIsCustom = true
        later.source = .note
        later.todoState = .open
        later.todoDueDay = Todos.dueKey(TodayDay.step(day, by: 2))
        later.createdAt = TodayDay.step(day, by: -10)
        context.insert(later)
        // Linked under the lunch: its bar runs on beside it.
        let questions = Note()
        questions.title = extras[4]
        questions.titleIsCustom = true
        questions.source = .note
        questions.createdAt = earlier(7, 50)
        context.insert(questions)
        AppointmentLinks.shared.link(questions, to: lunch, in: context)
        // And a to-do due on the coming Friday, for the box of an entry under its appointment.
        let table = Note()
        table.title = extras[5]
        table.titleIsCustom = true
        table.source = .note
        table.todoState = .open
        let toFriday = (6 - calendar.component(.weekday, from: day) + 7) % 7
        table.todoDueDay = Todos.dueKey(TodayDay.step(day, by: toFriday == 0 ? 7 : toFriday))
        table.createdAt = earlier(8, 5)
        context.insert(table)
        AppointmentLinks.shared.link(table, to: lunch, in: context)
        // The lunch filed into the bowl "Jonas", which takes the two entries linked to it.
        let bowl = NoteFolder(name: "Jonas")
        context.insert(bowl)
        try? context.save()
        AppointmentLinks.shared.setBowl(Projects.key(bowl), for: lunch, notes: [questions, table], in: context)
        // Two more of the bowl's own, one changed after the lunch's place in its list and one before.
        for (title, isTodo, daysAgo) in [(extras[6], false, 0), (extras[7], true, 3)] {
            let entry = Note()
            entry.title = title
            entry.titleIsCustom = true
            entry.source = .note
            if isTodo { entry.todoState = .open }
            entry.createdAt = TodayDay.step(day, by: -3 - daysAgo)
            entry.updatedAt = daysAgo == 0 ? now : TodayDay.step(day, by: -daysAgo)
            entry.projectIDs = [Projects.key(bowl)]
            entry.filedAt = entry.createdAt
            context.insert(entry)
        }
        for title in titles {
            let todo = Note()
            todo.title = title
            todo.titleIsCustom = true
            todo.source = .note
            todo.todoState = .open
            todo.todoDueDay = title == titles[2] ? yesterday : today
            if title == titles[0] { todo.setMark(.remind, TodoReminder(day: today, hour: 17, minute: 0).raw) }
            if title == titles[1] { todo.todoPriority = .high }
            context.insert(todo)
        }
        try? context.save()
    }

    @MainActor
    private static func seedSharedBowls(_ context: ModelContext, available: Bool) {
        var ids: [UUID] = []
        for (name, entries) in [("Garden", ["Plant tulips", "Fix the fence"]), ("Book Club", ["Next book", "Meeting notes"]),
                                ("Recipes", ["Lentil soup", "Pancakes"])] {
            let bowl = NoteFolder(name: name)
            context.insert(bowl)
            ids.append(bowl.id)
            for title in entries {
                let note = Note()
                note.title = title
                note.titleIsCustom = true
                note.source = .note
                note.text = "Some text about \(title.lowercased())."
                note.projectIDs = [bowl.id.uuidString]
                context.insert(note)
            }
        }
        try? context.save()
        BowlSharing.shared.debugShare(mine: ids[0], withMe: ids[1], viewOnly: ids[2], available: available)
    }

    @MainActor
    private static func seedTodos(_ container: ModelContainer) {
        guard let prefix = UserDefaults.standard.string(forKey: "seedTodos"), !prefix.isEmpty else { return }
        let context = container.mainContext
        // Made again on every launch (a ticked one is open again), never twice: what an earlier launch left goes first.
        // `-seedTodoCount <n>`: n more open to-dos without a due day ("<prefix> task 1"…, every third in the bowl), for
        // ticking many in a row.
        let extra = max(0, min(UserDefaults.standard.integer(forKey: "seedTodoCount"), 200))
        let extraNames = extra > 0 ? (1...extra).map { "task \($0)" } : []
        let names = (["long overdue", "today", "upcoming", "no date"] + extraNames).map { "\(prefix) \($0)" }
        removeSeeded(notes(in: context) { names.contains($0.title) || $0.title.hasPrefix("\(prefix) task ") }, bowlsNamed: [prefix], in: context)
        let bucket = NoteFolder(name: prefix)
        context.insert(bucket)
        let today = TodayClock.now
        let soon = Calendar.current.date(byAdding: .day, value: 5, to: today) ?? today
        for (index, name) in extraNames.enumerated() {
            let todo = Note()
            todo.title = "\(prefix) \(name)"
            todo.titleIsCustom = true
            todo.source = .note
            todo.todoState = .open
            if index % 3 == 0 {
                todo.projectIDs = [Projects.key(bucket)]
                todo.filedAt = today
            }
            context.insert(todo)
        }
        for (name, due) in [("long overdue", "2000-01-01"), ("today", Todos.dueKey(today)), ("upcoming", Todos.dueKey(soon)), ("no date", nil)] {
            let todo = Note()
            todo.title = "\(prefix) \(name)"
            todo.titleIsCustom = true
            todo.source = .note
            todo.todoState = .open
            todo.todoDueDay = due
            if due == "2000-01-01" {
                todo.projectIDs = [Projects.key(bucket)]
                todo.filedAt = today
            }
            context.insert(todo)
        }
        try? context.save()
    }

    /// `-seedTodoRounds <prefix>`: a to-do with two subtasks, one ticked, and a repeating one, both due today.
    @MainActor
    private static func seedTodoRounds(_ context: ModelContext) {
        guard let prefix = UserDefaults.standard.string(forKey: "seedTodoRounds"), !prefix.isEmpty,
              UserDefaults.standard.bool(forKey: "emptyStore") else { return }
        let today = Todos.dueKey(Date())
        for (name, text) in [("subtasks", "- [x] First step\n- [ ] Second step"), ("repeating", "")] {
            let todo = Note()
            todo.title = "\(prefix) \(name)"
            todo.titleIsCustom = true
            todo.source = .note
            todo.text = text
            todo.todoState = .open
            todo.todoDueDay = today
            if name == "repeating" { todo.todoRepeat = TodoRepeat(unit: .day, interval: 1) }
            context.insert(todo)
        }
        try? context.save()
    }

    /// `-seedReminderTodos <prefix>` (with `-emptyStore YES`): "<prefix> tap" with a reminder `-seedReminderMinutes`
    /// (default 2) minutes ahead and "<prefix> repeating" (daily) one minute later, for the real notifications of
    /// `ProofFlowTests.testTodoReminderNotificationAndItsActions` (with `-liveTodoReminders YES`).
    @MainActor
    private static func seedReminderTodos(_ context: ModelContext) {
        guard let prefix = UserDefaults.standard.string(forKey: "seedReminderTodos"), !prefix.isEmpty,
              UserDefaults.standard.bool(forKey: "emptyStore") else { return }
        let minutes = max(1, UserDefaults.standard.integer(forKey: "seedReminderMinutes"))
        for (offset, name) in [(0, "tap"), (1, "repeating")] {
            let date = Date().addingTimeInterval(TimeInterval((minutes + offset) * 60))
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let todo = Note()
            todo.title = "\(prefix) \(name)"
            todo.titleIsCustom = true
            todo.source = .note
            todo.todoState = .open
            let day = Todos.dueKey(date)
            todo.todoDueDay = day
            if name == "repeating" { todo.todoRepeat = TodoRepeat(unit: .day, interval: 1) }
            todo.setMark(.remind, TodoReminder(day: day, hour: parts.hour ?? 0, minute: parts.minute ?? 0).raw)
            context.insert(todo)
        }
        try? context.save()
    }

    /// `-proofAddTodo <title>` (with `-emptyStore YES`): the shortcut "Add To-do" (`AddTodoIntent.perform()`) run in the
    /// app with that title, priority High, the notes "- Milk\n- Bread" and no due date, as the Shortcuts app runs it;
    /// what it returned is written to `-proofAddTodoOut <path>`.
    @MainActor
    private static func runAddTodoIntent() {
        #if os(iOS)
        guard let title = UserDefaults.standard.string(forKey: "proofAddTodo"), !title.isEmpty,
              UserDefaults.standard.bool(forKey: "emptyStore") else { return }
        let out = UserDefaults.standard.string(forKey: "proofAddTodoOut")
        Task { @MainActor in
            var intent = AddTodoIntent()
            intent.title = title
            intent.priority = .high
            intent.notes = "- Milk\n- Bread"
            var report: String
            do {
                let result = try await intent.perform()
                report = "perform() returned: \(result)"
            } catch {
                report = "perform() threw: \(error)"
            }
            if let plan = TodoShortcut.plan(TodoShortcut.Request(title: title, due: nil, priority: .high, notes: "- Milk\n- Bread", subtasks: [])) {
                report += "\ndialog: \(TodoShortcut.confirmation(plan))"
            }
            if let context = TodoShortcut.context {
                let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
                for note in notes where note.isTodo {
                    report += "\nstored: title=\(note.displayTitle.debugDescription) due=\(note.todoDueDay ?? "-") remind=\(note.mark(.remind) ?? "-") priority=\(note.todoPriority.map { "\($0)" } ?? "-") bowls=\(note.projectIDs) text=\(note.text.debugDescription)"
                }
            }
            if let out { try? report.write(toFile: out, atomically: true, encoding: .utf8) }
        }
        #endif
    }

    @MainActor
    private static func notes(in context: ModelContext, where wanted: (Note) -> Bool) -> [Note] {
        ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter(wanted)
    }

    /// Takes away what an earlier launch seeded: the notes, and the bowls of these names once nothing else is in them.
    @MainActor
    private static func removeSeeded(_ old: [Note], bowlsNamed names: [String], in context: ModelContext) {
        old.forEach { NoteStore.deleteForGood($0, in: context) }
        let gone = Set(old.map(\.id))
        let rest = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { !gone.contains($0.id) }
        for bowl in (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? [] where names.contains(bowl.name) {
            let key = Projects.key(bowl)
            if !rest.contains(where: { $0.projectIDs.contains(key) }) { Projects.deleteForGood(bowl, in: context) }
        }
        try? context.save()
    }

    /// Fixed ids of `seedEntryKinds`, so `porridge://entry/<id>` opens each one (the Mac debug driver's `open-kind`).
    enum KindID {
        static let meeting = UUID(uuidString: "5EED0000-0000-4000-8000-000000000001")!
        static let todo = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
        static let pdf = UUID(uuidString: "5EED0000-0000-4000-8000-000000000003")!
        static let link = UUID(uuidString: "5EED0000-0000-4000-8000-000000000004")!
        static let note = UUID(uuidString: "5EED0000-0000-4000-8000-000000000005")!
        static let image = UUID(uuidString: "5EED0000-0000-4000-8000-000000000006")!
        /// `seedTodoKinds`: a meeting that is a to-do.
        static let todoMeeting = UUID(uuidString: "5EED0000-0000-4000-8000-000000000007")!

        static func named(_ name: String) -> UUID? {
            ["meeting": meeting, "todo": todo, "pdf": pdf, "link": link, "note": note, "image": image][name]
        }
    }

    /// One entry of every kind with the values the design's mockups show (`-seedEntryKinds YES`, the Mac debug
    /// driver's `seed-kinds`): a meeting with four speakers (one unnamed) in "Q4 Planning", a to-do with subtasks,
    /// a due day and Weekly in "Kitchen Renovation", an invoice PDF in the Inbox with "House & Bills" suggested, a
    /// link in "Reading", a note in "Berlin Trip" and an image. Added once (by their fixed ids).
    @MainActor
    static func seedEntryKinds(_ context: ModelContext) {
        // Made again on every launch: a test that changed one of them (its bowl, its kind) leaves nothing behind for
        // the next one.
        let seeded: Set<UUID> = [KindID.meeting, KindID.todo, KindID.pdf, KindID.link, KindID.note, KindID.image]
        let existing = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let old = existing.filter { seeded.contains($0.id) }
        if !old.isEmpty {
            old.forEach { NoteStore.deleteForGood($0, in: context) }
            try? context.save()
        }
        var folders = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        func bowl(_ name: String) -> String {
            if let found = folders.first(where: { $0.name == name }) { return Projects.key(found) }
            let made = NoteFolder(name: name)
            context.insert(made)
            folders.append(made)
            return Projects.key(made)
        }
        let now = Date()
        func add(_ id: UUID, _ title: String, text: String = "", in bowlName: String? = nil, configure: (Note) -> Void) {
            let note = Note()
            note.id = id
            note.title = title
            note.titleIsCustom = true
            note.text = text
            note.source = .note
            if let bowlName {
                note.projectIDs = [bowl(bowlName)]
                note.filedAt = now
            }
            configure(note)
            context.insert(note)
        }
        add(KindID.meeting, "Design Review", in: "Q4 Planning") { note in
            note.source = .meeting
            note.audioFileName = "design-review.m4a"
            note.duration = 42 * 60
            note.inputName = "MacBook Pro Microphone"
            note.statusRaw = ProcessingStatus.ready.rawValue
            note.speakers = [
                Speaker(id: "1", name: AppSettings.myName ?? "Sam", colorIndex: 0),
                Speaker(id: "2", name: "Ben", colorIndex: 1),
                Speaker(id: "3", name: "Priya", colorIndex: 2),
                Speaker(id: "4", name: "Speaker 4", colorIndex: 3),
            ]
            note.segments = [
                TranscriptSegment(speakerId: "1", start: 12, end: 30, text: "Okay, let’s start with the onboarding. The second page has to go."),
                TranscriptSegment(speakerId: "2", start: 31, end: 64, text: "Agreed. I can move the speech model step into settings."),
                TranscriptSegment(speakerId: "3", start: 65, end: 99, text: "Before Friday I’d like to test it on a real phone."),
                TranscriptSegment(speakerId: "4", start: 100, end: 120, text: "Do we keep the flag for the new Today layout?"),
            ]
            note.summary = "## Decisions\n- Onboarding keeps three pages; the speech-model step moves to settings.\n- Ship the new Today layout behind a flag first."
            note.summaryModel = "Test"
            note.summarizedAt = now
            note.labels = ["design"]
        }
        add(KindID.todo, "Choose worktop colour", text: "- [x] Ask Fliesen Maier for samples\n- [x] Measure the north wall\n- [ ] Compare oak and slate\n- [ ] Decide with Anna", in: "Kitchen Renovation") { note in
            note.todoState = .open
            note.todoDueDay = Todos.dueKey(Calendar.current.date(byAdding: .day, value: 3, to: now) ?? now)
            note.todoRepeat = .weekly
            note.labels = ["home"]
        }
        let bills = bowl("House & Bills")
        add(KindID.pdf, "Invoice INV-2026-1142") { note in
            note.source = .share
            var info = DocumentInfo(kind: .invoice, correspondent: "Telekom Deutschland")
            info.amount = "119.00 EUR"
            info.day = DocumentInfo.dayKey(Calendar.current.date(byAdding: .day, value: -3, to: now) ?? now)
            note.attachments = [Attachment(fileName: "seed-invoice.pdf", name: "Invoice INV-2026-1142.pdf", kindRaw: Attachment.Kind.pdf.rawValue, document: info)]
            SeedFiles.invoice("seed-invoice.pdf", number: "INV-2026-1142", from: "Telekom Deutschland")
            note.pageText = "Telekom bills 119,00 € for the November mobile plan, including a one-off roaming charge of 9,90 €."
            note.summary = "Telekom bills 119,00 € for the November mobile plan, including a one-off roaming charge of 9,90 €."
            note.suggestedProjectIDs = [bills]
            note.labels = ["bills"]
            note.statusRaw = ProcessingStatus.ready.rawValue
        }
        add(KindID.link, "The Case for Slow Software", in: "Reading") { note in
            note.source = .link
            note.url = "https://www.example.com/slow-software"
            note.pageText = "Fast software is not always the goal. Slow, considered tools can be better."
            note.summary = "An essay on why considered, slower tools can serve people better than fast ones."
            note.statusRaw = ProcessingStatus.ready.rawValue
        }
        add(KindID.note, "Packing list & plan", text: "Adapter, chargers\nMuseum tickets\nFlights: outbound Friday 07:15", in: "Berlin Trip") { _ in }
        add(KindID.image, "Whiteboard", in: "Q4 Planning") { note in
            note.source = .share
            note.attachments = [Attachment(fileName: "seed-whiteboard.jpg", name: "IMG_0042.jpg", kindRaw: Attachment.Kind.image.rawValue)]
            SeedFiles.whiteboard("seed-whiteboard.jpg")
            note.pageText = "Roadmap Q1: Login, Payments, Export"
            note.statusRaw = ProcessingStatus.ready.rawValue
        }
        try? context.save()
    }

    /// `-seedAppointmentKinds YES` (with `-emptyStore YES`; the Mac debug driver's `seed-appointment-kinds`): one entry
    /// of every kind (`seedEntryKinds`) linked to "Kickoff with Studio North", an appointment today 14:00–15:00 only in
    /// memory (no calendar touched), for looking at its "Linked Entries" with a link, a PDF and an image among them.
    @MainActor @discardableResult
    static func seedAppointmentKinds(_ context: ModelContext) -> CalendarAppointment {
        seedEntryKinds(context)
        let day = Calendar.current.startOfDay(for: TodayClock.now)
        let start = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: day) ?? day
        let kickoff = CalendarAppointment(id: "seeded-kickoff", title: "Kickoff with Studio North", start: start, end: start.addingTimeInterval(3600),
                                          isAllDay: false, calendarName: "Work", calendarID: "cal-work", location: "Studio North")
        TodayCalendar.shared.addForTesting(kickoff)
        let ids: [UUID] = [KindID.link, KindID.pdf, KindID.image, KindID.meeting, KindID.todo, KindID.note]
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        for id in ids {
            guard let note = notes.first(where: { $0.id == id }) else { continue }
            AppointmentLinks.shared.link(note, to: kickoff, in: context)
        }
        seedLinkSuggestions(context)
        return kickoff
    }

    /// Entries not linked to the kickoff, for its "Link Entry": three that fit it ("Suggested": its name in the title,
    /// its words in the text) and two that do not (made today, but about something else), as the newest.
    @MainActor
    private static func seedLinkSuggestions(_ context: ModelContext) {
        let ids = (1...5).map { UUID(uuidString: "5EED0000-0000-0000-0000-00000000005\($0)")! }
        let existing = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        existing.filter { ids.contains($0.id) }.forEach { NoteStore.deleteForGood($0, in: context) }
        let now = Date()
        let entries: [(String, String, TimeInterval)] = [
            ("Studio North brief", "Scope, budget and the first milestones.", -2 * 86400),
            ("Questions for Monday", "Who at Studio North signs off the designs?", -3600),
            ("Moodboard ideas", "Colours and type for the north wing of the studio.", -86400),
            ("Groceries", "Oat milk, apples, bread", -600),
            ("Holiday plans", "Book the ferry for March", -300),
        ]
        for (index, entry) in entries.enumerated() {
            let note = Note()
            note.id = ids[index]
            note.title = entry.0
            note.titleIsCustom = true
            note.text = entry.1
            note.source = .note
            note.createdAt = now.addingTimeInterval(entry.2)
            note.updatedAt = note.createdAt
            context.insert(note)
        }
        try? context.save()
    }

    /// `-seedTodoKinds YES` (with `-emptyStore YES`): the mixed kinds of "To-do gewinnt" (`EntryKind`): "Call with the
    /// landlord", a recorded meeting that is an open to-do (`KindID.todoMeeting`), and "Pay the rent", a done to-do.
    @MainActor
    static func seedTodoKinds(_ context: ModelContext) {
        let meeting = Note()
        meeting.id = KindID.todoMeeting
        meeting.title = "Call with the landlord"
        meeting.titleIsCustom = true
        meeting.source = .meeting
        meeting.audioFileName = "landlord-call.m4a"
        meeting.duration = 7 * 60
        meeting.statusRaw = ProcessingStatus.ready.rawValue
        meeting.segments = [TranscriptSegment(speakerId: "1", start: 0, end: 20, text: "The heating will be fixed next week.")]
        meeting.todoState = .open
        context.insert(meeting)
        let done = Note()
        done.title = "Pay the rent"
        done.titleIsCustom = true
        done.source = .note
        done.todoState = .done
        context.insert(done)
        try? context.save()
    }

    /// The Inbox of the design's mockups (`-seedInbox YES` with `-emptyStore YES`; the Mac debug driver's `seed-inbox`
    /// on test data): bowls Reading, House & Bills and Berlin Trip; in the Inbox a link with "Reading" suggested, two
    /// Telekom invoices (one with "House & Bills" suggested), a receipt, four Berlin entries sharing the tag "berlin"
    /// (three without a suggestion make the bundle card; the flight has "Berlin Trip" suggested), a note and a to-do
    /// without a due day.
    @MainActor
    static func seedInbox(_ context: ModelContext) {
        var keys: [String: String] = [:]
        let existing = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        for name in ["Reading", "House & Bills", "Berlin Trip"] {
            if let found = existing.first(where: { $0.name == name }) {
                keys[name] = Projects.key(found)
            } else {
                let bowl = NoteFolder(name: name)
                context.insert(bowl)
                keys[name] = Projects.key(bowl)
            }
        }
        let now = Date()
        var minutes = 0
        func add(_ title: String, text: String = "", suggested: String? = nil, tags: [String] = [], configure: (Note) -> Void = { _ in }) {
            let note = Note()
            note.title = title
            note.titleIsCustom = true
            note.text = text
            note.source = .note
            // The first one is the newest.
            note.createdAt = now.addingTimeInterval(TimeInterval(-60 * minutes))
            note.updatedAt = note.createdAt
            minutes += 37
            note.suggestedProjectIDs = suggested.flatMap { keys[$0] }.map { [$0] } ?? []
            note.labels = tags
            note.statusRaw = ProcessingStatus.ready.rawValue
            configure(note)
            context.insert(note)
        }
        func invoice(_ number: String, days: Int) -> (Note) -> Void {
            { note in
                note.source = .share
                var info = DocumentInfo(kind: .invoice, correspondent: "Telekom")
                info.amount = "119.00 EUR"
                info.day = DocumentInfo.dayKey(Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now)
                note.attachments = [Attachment(fileName: "seed-\(number).pdf", name: "Invoice \(number).pdf", kindRaw: Attachment.Kind.pdf.rawValue, document: info)]
                SeedFiles.invoice("seed-\(number).pdf", number: number, from: "Telekom")
                note.pageText = "Telekom bills 119,00 € for the mobile plan."
            }
        }
        add("The Case for Slow Software", suggested: "Reading") { note in
            note.source = .link
            note.url = "https://example.com/slow-software"
            note.pageText = "Fast software is not always the goal. Slow, considered tools can be better."
            note.summary = "An essay on why considered, slower tools can serve people better than fast ones."
        }
        add("Invoice INV-2026-1142", suggested: "House & Bills", configure: invoice("INV-2026-1142", days: 1))
        add("Your flight LH 2041 is confirmed", text: "Lufthansa · Friday 07:15 Munich – Berlin", suggested: "Berlin Trip", tags: ["berlin"])
        add("Hotel near Hackescher Markt", text: "Two nights, breakfast included.", tags: ["berlin"])
        add("Museum tickets", text: "Pergamon, Saturday 10:00", tags: ["berlin"])
        add("Restaurants to try", text: "Lode & Stijn, Cookies Cream", tags: ["berlin"])
        add("Invoice INV-2026-1098", configure: invoice("INV-2026-1098", days: 30))
        add("Receipt, hardware store") { note in
            note.source = .share
            var info = DocumentInfo(kind: .receipt, correspondent: "Bauhaus")
            info.amount = "46.80 EUR"
            note.attachments = [Attachment(fileName: "seed-receipt.jpg", name: "Receipt.jpg", kindRaw: Attachment.Kind.image.rawValue, document: info)]
            SeedFiles.receipt("seed-receipt.jpg")
        }
        add("Gift ideas for Mum", text: "A good teapot, the new Donna Leon, tulip bulbs")
        add("Call the insurance about the window") { note in
            note.todoState = .open
        }
        try? context.save()
    }

    /// `-seedDomainLinks YES` (with `-emptyStore YES`): two links of craigmod.com filed into "Reading" and, in the Inbox,
    /// a third of that site whose page could not be read, with nothing suggested: `BowlGuess` suggests "Reading" by
    /// the site.
    @MainActor
    static func seedDomainLinks(_ context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        let reading = existing.first { $0.name == "Reading" } ?? {
            let bowl = NoteFolder(name: "Reading")
            context.insert(bowl)
            return bowl
        }()
        let now = Date()
        func link(_ title: String, _ url: String, filed: Bool, minutes: Double) {
            let note = Note()
            note.title = title
            note.titleIsCustom = true
            note.source = .link
            note.url = url
            note.pageText = ""
            note.createdAt = now.addingTimeInterval(-60 * minutes)
            note.updatedAt = note.createdAt
            note.statusRaw = ProcessingStatus.ready.rawValue
            if filed {
                note.projectIDs = [Projects.key(reading)]
                note.filedAt = note.createdAt
            }
            context.insert(note)
        }
        link("Fewer, Better Tools", "https://craigmod.com/essays/fewer_better/", filed: true, minutes: 600)
        link("Walking Japan", "https://www.craigmod.com/essays/walking/", filed: true, minutes: 500)
        link("On Ridgeline", "https://craigmod.com/ridgeline/", filed: false, minutes: 5)
        try? context.save()
    }

    /// The entries of `ChatDataTests` as real notes, for trying the chat by hand (debug driver `seed-chat` on the
    /// Mac): three bowls "Reisen", "Haus und Garten", "Arbeit" and 15 entries of every kind, dated around Friday,
    /// 20 November 2026. Only on test data (`DataLocation.testFolder`), never in the real store.
    @MainActor
    static func seedChat(_ context: ModelContext) {
        guard DataLocation.testFolder != nil else { return }
        let calendar = Calendar.current
        func day(_ day: Int, month: Int = 11, hour: Int = 10) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        var keys: [String: String] = [:]
        for name in ["Reisen", "Haus und Garten", "Arbeit"] {
            let bucket = NoteFolder(name: name)
            context.insert(bucket)
            keys[name] = Projects.key(bucket)
        }
        let travel = keys["Reisen"]!, house = keys["Haus und Garten"]!, work = keys["Arbeit"]!
        func add(_ title: String, text: String = "", created: Date, buckets: [String] = [], configure: (Note) -> Void = { _ in }) {
            let note = Note()
            note.title = title
            note.titleIsCustom = true
            note.text = text
            note.createdAt = created
            note.updatedAt = created
            note.projectIDs = buckets
            if !buckets.isEmpty { note.filedAt = created }
            configure(note)
            context.insert(note)
        }
        add("Packliste Norwegen", text: "Regenjacke, Wanderschuhe und Fleece einpacken.", created: day(10), buckets: [travel])
        add("Kickoff Website", created: day(17), buckets: [work]) { note in
            note.source = .meeting
            note.audioFileName = "kickoff.m4a"
            note.speakers = [Speaker(id: "A", name: "Anna", colorIndex: 0), Speaker(id: "B", name: "Ben", colorIndex: 1)]
            note.segments = [
                TranscriptSegment(speakerId: "A", start: 0, end: 5, text: "Wir haben beschlossen, das Budget auf 20.000 Euro festzulegen."),
                TranscriptSegment(speakerId: "B", start: 5, end: 9, text: "Der Launch ist im Februar."),
            ]
            note.summary = "Beschlüsse: Budget 20.000 Euro. Launch im Februar."
            note.statusRaw = ProcessingStatus.ready.rawValue
        }
        add("Weekly", created: day(10), buckets: [work]) { note in
            note.source = .meeting
            note.audioFileName = "weekly.m4a"
            note.segments = [TranscriptSegment(start: 0, end: 5, text: "Die Entscheidung über das Logo verschieben wir.")]
            note.statusRaw = ProcessingStatus.ready.rawValue
        }
        add("Swift Concurrency Guide", created: day(18)) { note in
            note.url = "https://www.swift.org/documentation/concurrency"
            note.pageText = "Swift concurrency uses async and await. Actors protect mutable state."
        }
        add("Sauerteig Rezept", created: day(5), buckets: [house]) { note in
            note.url = "https://example.com/sauerteig"
            note.pageText = "Sauerteig braucht Roggenmehl, Wasser und viel Zeit."
        }
        add("Kotlin Coroutines", created: day(1), buckets: [work]) { note in
            note.url = "https://kotlinlang.org/docs/coroutines-overview.html"
            note.pageText = "Coroutines make asynchronous programming in Kotlin simple."
        }
        add("Angebot an Müller schicken", created: day(1), buckets: [work]) { note in
            note.todoState = .open
            note.todoDueDay = "2026-11-19"
        }
        add("Hecke schneiden", text: "- [x] Schere schärfen\n- [ ] Grünschnitt wegbringen", created: day(12), buckets: [house]) { note in
            note.todoState = .open
            note.todoDueDay = "2026-11-22"
        }
        add("Steuererklärung", created: day(2)) { note in
            note.todoState = .open
            note.todoDueDay = "2026-12-10"
        }
        add("Fahrrad reparieren", text: "Schlauch hinten tauschen.", created: day(3), buckets: [house]) { note in
            note.todoState = .open
        }
        add("Fährtickets buchen", created: day(4), buckets: [travel]) { note in
            note.todoState = .done
            note.todoDueDay = "2026-11-18"
            note.todoDoneAt = day(18, hour: 9)
        }
        add("Whiteboard", created: day(19), buckets: [work]) { note in
            note.source = .share
            note.attachments = [Attachment(fileName: "w.jpg", name: "IMG_0042.jpg", kindRaw: "image")]
            note.pageText = "Roadmap Q1: Login, Payments, Export"
        }
        add("Mietvertrag", created: day(1, month: 10), buckets: [house]) { note in
            note.source = .share
            note.attachments = [Attachment(fileName: "m.pdf", name: "Mietvertrag.pdf", kindRaw: "pdf")]
            note.pageText = "Die Kaution beträgt 2.400 Euro und wird auf ein Sparbuch gezahlt."
        }
        add("Geheimes Projekt", text: "Codename Falke startet im Frühjahr.", created: day(15)) { note in
            note.deletedAt = day(16)
        }
        add("Altes Rezept", text: "Pfannkuchen mit Milch, Mehl und Eiern.", created: day(1, month: 3))
        try? context.save()
    }
}
/// The files the seeded entries point at, drawn here (a one-page invoice PDF, a receipt and a whiteboard photo) and
/// written where the app keeps attachments, so their thumbnails and previews show something instead of a grey blank.
/// Written once; a file that is there stays.
enum SeedFiles {
    private static let ink = CGColor(red: 0.12, green: 0.16, blue: 0.27, alpha: 1)
    private static let grey = CGColor(red: 0.45, green: 0.47, blue: 0.52, alpha: 1)

    static func invoice(_ fileName: String, number: String, from sender: String) {
        guard let url = target(fileName) else { return }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.setFillColor(CGColor(red: 0.89, green: 0.0, blue: 0.45, alpha: 1))
        context.fill(CGRect(x: 48, y: 760, width: 40, height: 40))
        text(sender, at: CGPoint(x: 100, y: 772), size: 18, bold: true, in: context)
        text("Invoice \(number)", at: CGPoint(x: 48, y: 690), size: 26, bold: true, in: context)
        let rows = [("Mobile plan, November", "109.10 EUR"), ("Roaming, one-off", "9.90 EUR"), ("Total", "119.00 EUR")]
        for (index, row) in rows.enumerated() {
            let y = 620 - CGFloat(index) * 34
            text(row.0, at: CGPoint(x: 48, y: y), size: 14, bold: index == rows.count - 1, in: context)
            text(row.1, at: CGPoint(x: 430, y: y), size: 14, bold: index == rows.count - 1, in: context)
            context.setFillColor(grey)
            context.fill(CGRect(x: 48, y: y - 10, width: 499, height: 0.5))
        }
        text("Please pay within 14 days.", at: CGPoint(x: 48, y: 480), size: 12, color: grey, in: context)
        context.endPDFPage()
        context.closePDF()
    }

    /// A PDF of `count` pages, each with the title and "Page n of N".
    static func pages(_ fileName: String, title: String, count: Int) {
        guard let url = target(fileName) else { return }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        for page in 1...max(1, count) {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(box)
            text(title, at: CGPoint(x: 48, y: 760), size: 26, bold: true, in: context)
            text("Page \(page) of \(count)", at: CGPoint(x: 48, y: 700), size: 18, color: grey, in: context)
            context.endPDFPage()
        }
        context.closePDF()
    }

    static func receipt(_ fileName: String) {
        image(fileName, width: 600, height: 900, background: CGColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1)) { context in
            text("BAUHAUS", at: CGPoint(x: 60, y: 800), size: 40, bold: true, in: context)
            let rows = [("Screws 4x40", "6.90"), ("Wood glue", "8.40"), ("Sandpaper set", "11.50"), ("Brush 50 mm", "20.00"), ("TOTAL EUR", "46.80")]
            for (index, row) in rows.enumerated() {
                let y = 680 - CGFloat(index) * 60
                text(row.0, at: CGPoint(x: 60, y: y), size: 28, bold: index == rows.count - 1, in: context)
                text(row.1, at: CGPoint(x: 440, y: y), size: 28, bold: index == rows.count - 1, in: context)
            }
        }
    }

    static func whiteboard(_ fileName: String) {
        image(fileName, width: 1200, height: 800, background: CGColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)) { context in
            text("Roadmap Q1", at: CGPoint(x: 80, y: 660), size: 72, bold: true, in: context)
            let colors = [CGColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1), CGColor(red: 0.15, green: 0.45, blue: 0.8, alpha: 1), CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)]
            for (index, word) in ["Login", "Payments", "Export"].enumerated() {
                let x = 80 + CGFloat(index) * 370
                context.setStrokeColor(colors[index])
                context.setLineWidth(8)
                context.stroke(CGRect(x: x, y: 200, width: 320, height: 300))
                text(word, at: CGPoint(x: x + 30, y: 330), size: 52, color: colors[index], in: context)
            }
        }
    }

    // MARK: Drawing

    private static func target(_ fileName: String) -> URL? {
        let url = AudioStore.url(for: fileName, kind: .attachment)
        guard !FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    private static func image(_ fileName: String, width: Int, height: Int, background: CGColor, draw: (CGContext) -> Void) {
        guard let url = target(fileName),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    private static func text(_ string: String, at point: CGPoint, size: CGFloat, bold: Bool = false, color: CGColor? = nil, in context: CGContext) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color ?? ink,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }
}
#endif
