import SwiftData
import XCTest
@testable import Porridge

/// The briefing of an appointment (owner, 2026-12-02): what it is made from, how the room is shared, the prompt, the
/// plain text for the calendar, the block in the appointment's notes, saving it (only in memory, `MemoryEventEditor`),
/// "Save as Note" where the appointment cannot be changed, and that a briefing gives no to-dos or suggestions.
@MainActor
final class AppointmentBriefingTests: XCTestCase {
    private let work = CalendarChoice(id: "cal-work", title: "Work", color: "#1BADF8")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func appointment(id: String = "kickoff", attendees: [String] = [], calendarID: String = "cal-work") -> CalendarAppointment {
        CalendarAppointment(id: id, title: "Kickoff with Studio North", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                            calendarName: "Work", calendarID: calendarID, attendees: attendees, externalID: "series-\(id)", location: "Studio North")
    }

    private func links() -> AppointmentLinks {
        AppointmentLinks(defaults: UserDefaults(suiteName: "AppointmentBriefingTests-\(UUID().uuidString)")!, cloud: nil)
    }

    private func note(_ title: String, text: String = "", in context: ModelContext, configure: (Note) -> Void = { _ in }) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        note.text = text
        note.source = .note
        configure(note)
        context.insert(note)
        return note
    }

    // MARK: Sources

    func testEachKindGivesWhatItHolds() throws {
        let context = try TestStore.context()
        let plain = note("Agenda", text: "Budget and timeline.", in: context)
        let todo = note("Send the offer", text: "- [x] Draft\n- [ ] Prices", in: context) { $0.todoState = .open }
        let meeting = note("Call with Jonas", in: context) {
            $0.source = .meeting
            $0.audioFileName = "call.m4a"
            $0.segments = [TranscriptSegment(speakerId: nil, start: 0, end: 5, text: "We agreed on March.")]
        }
        let summarized = note("Second call", in: context) {
            $0.source = .meeting
            $0.audioFileName = "call2.m4a"
            $0.segments = [TranscriptSegment(speakerId: nil, start: 0, end: 5, text: "Transcript words.")]
            $0.summary = "The launch moves to April."
        }
        let link = note("Studio site", in: context) {
            $0.source = .link
            $0.url = "https://studio.example"
            $0.summary = "A design studio in Berlin."
            $0.pageText = "Page text."
        }
        let pdf = note("Contract", in: context) {
            $0.source = .share
            $0.attachments = [Attachment(fileName: "c.pdf", name: "Contract.pdf", kindRaw: Attachment.Kind.pdf.rawValue)]
            $0.pageText = "Fee: 12,000 EUR."
        }
        let scan = note("Scan", in: context) {
            $0.source = .share
            $0.attachments = [Attachment(fileName: "s.pdf", name: "Scan.pdf", kindRaw: Attachment.Kind.pdf.rawValue)]
        }
        let photo = note("Whiteboard", in: context) {
            $0.source = .share
            $0.attachments = [Attachment(fileName: "w.jpg", name: "Whiteboard.jpg", kindRaw: Attachment.Kind.image.rawValue)]
        }
        let readPhoto = note("Sticky", in: context) {
            $0.source = .share
            $0.attachments = [Attachment(fileName: "x.jpg", name: "Sticky.jpg", kindRaw: Attachment.Kind.image.rawValue)]
            $0.pageText = "Ask about fonts"
        }

        XCTAssertEqual(AppointmentBriefing.source(of: plain).text, "Budget and timeline.")
        let todoText = AppointmentBriefing.source(of: todo).text
        XCTAssertTrue(todoText.hasPrefix("To-do, open"), todoText)
        XCTAssertTrue(todoText.contains("1 of 2 subtasks done"))
        XCTAssertTrue(todoText.contains("- [ ] Prices"))
        XCTAssertEqual(AppointmentBriefing.source(of: meeting).text, "Transcript:\nWe agreed on March.")
        XCTAssertEqual(AppointmentBriefing.source(of: summarized).text, "Summary:\nThe launch moves to April.", "the summary instead of the transcript")
        let linkText = AppointmentBriefing.source(of: link).text
        XCTAssertTrue(linkText.contains("Address:\nhttps://studio.example") && linkText.contains("A design studio") && linkText.contains("Page text."))
        XCTAssertEqual(AppointmentBriefing.source(of: pdf).text, "Text of the file:\nFee: 12,000 EUR.")
        XCTAssertEqual(AppointmentBriefing.source(of: pdf).kind, "PDF")
        XCTAssertFalse(AppointmentBriefing.source(of: scan).isReadable, "a scan without text is not readable")
        XCTAssertFalse(AppointmentBriefing.source(of: photo).isReadable, "an image only with recognized text")
        XCTAssertEqual(AppointmentBriefing.source(of: readPhoto).text, "Text in the image:\nAsk about fonts")

        let (readable, unreadable) = AppointmentBriefing.sources([plain, scan, photo, pdf])
        XCTAssertEqual(Set(readable.map(\.title)), ["Agenda", "Contract"])
        XCTAssertEqual(Set(unreadable.map(\.title)), ["Scan", "Whiteboard"])
    }

    func testDeletedEntriesAndBriefingNotesAreNoSources() throws {
        let context = try TestStore.context()
        let kept = note("Agenda", text: "x", in: context)
        let deleted = note("Old", text: "y", in: context) { $0.deletedAt = Date() }
        let briefing = note("Briefing: Kickoff", text: "z", in: context) { $0.sourceRaw = AppointmentBriefing.sourceMark }
        XCTAssertEqual(AppointmentBriefing.sourceNotes([kept, deleted, briefing]).map(\.id), [kept.id])
        XCTAssertTrue(AppointmentBriefing.isOffered(linked: [kept, briefing]))
        XCTAssertFalse(AppointmentBriefing.isOffered(linked: []), "no action without linked entries")
        XCTAssertFalse(AppointmentBriefing.isOffered(linked: [deleted, briefing]), "nor with only a deleted entry and a briefing")
        XCTAssertEqual(briefing.source, .unknown, "counts as a note: no new channel case")
    }

    // MARK: Room

    func testTheRoomIsSharedFairly() {
        func source(_ title: String, _ length: Int) -> AppointmentBriefing.Source {
            AppointmentBriefing.Source(id: UUID(), title: title, kind: "Note", date: start, text: String(repeating: "word ", count: length / 5))
        }
        let fitted = AppointmentBriefing.fitted([source("short", 100), source("long", 5_000), source("longer", 9_000)], budget: 3_000)
        XCTAssertEqual(fitted[0].text.count, 100, "a short source keeps all of it")
        XCTAssertLessThanOrEqual(fitted[1].text.count, 1_455)
        XCTAssertGreaterThan(fitted[1].text.count, 1_100, "the rest is shared between the long ones")
        XCTAssertTrue(fitted[1].text.hasSuffix(" […]"))
        XCTAssertLessThanOrEqual(fitted.map(\.text.count).reduce(0, +), 3_000 + 2 * 4)
        XCTAssertEqual(AppointmentBriefing.budget(for: .local(.apple)), 4_500, "the Apple model's small window")
        XCTAssertEqual(AppointmentBriefing.budget(for: .cloud(.openRouter, "x")), 28_000)
    }

    // MARK: Prompt

    func testThePromptHasTheAppointmentAndTheSources() {
        let source = AppointmentBriefing.Source(id: UUID(), title: "Contract", kind: "PDF", date: start, text: "Fee: 12,000 EUR.")
        let scan = AppointmentBriefing.Source(id: UUID(), title: "Scan", kind: "PDF", date: start, text: "")
        let prompt = AppointmentBriefing.prompt(appointment: appointment(attendees: ["Anna Schmidt", "Jonas"]), sources: [source], unreadable: [scan],
                                                language: SummaryLanguage(code: "de"))
        XCTAssertTrue(prompt.user.contains("Appointment: Kickoff with Studio North"))
        XCTAssertTrue(prompt.user.contains("Place: Studio North"))
        XCTAssertTrue(prompt.user.contains("Participants: Anna Schmidt, Jonas"))
        XCTAssertTrue(prompt.user.contains("[[S1]] «Contract» — PDF"))
        XCTAssertTrue(prompt.user.contains("Fee: 12,000 EUR."))
        XCTAssertTrue(prompt.user.contains("«Scan» — PDF"), "what could not be read is named")
        XCTAssertTrue(prompt.system.contains("Use only the appointment's details and the sources"))
        XCTAssertTrue(prompt.system.contains("in German"))
        for heading in ["What this is about", "Key points", "Open questions / decisions needed", "Open to-dos", "Suggested talking points"] {
            XCTAssertTrue(prompt.system.contains(heading), heading)
        }
    }

    // MARK: The answer as plain text

    func testTheAnswerBecomesPlainTextWithSourcesInBrackets() {
        let contract = AppointmentBriefing.Source(id: UUID(), title: "Contract", kind: "PDF", date: start, text: "x")
        let scan = AppointmentBriefing.Source(id: UUID(), title: "Scan", kind: "PDF", date: start, text: "")
        let answer = """
        ```
        ## What this is about
        The **fee** is agreed [[S1]] [S1].
        - [ ] Ask about the deadline [[S7]]
        * See https://zoom.us/j/999 for the call
        ```
        """
        let text = AppointmentBriefing.finished(answer, sources: [contract], unreadable: [scan])
        XCTAssertEqual(text, """
        What this is about
        The fee is agreed (Contract).
        - Ask about the deadline
        - See for the call

        Sources: Contract
        Not readable: Scan
        """)
        XCTAssertNil(MeetingAlerts.videoLink(in: [text]), "no video link comes in through the briefing")
        let long = (1...400).map { "- point number \($0)" }.joined(separator: "\n")
        let cut = AppointmentBriefing.finished(long, sources: [contract], unreadable: [])
        XCTAssertLessThanOrEqual(cut.count, AppointmentBriefing.maxLength)
        XCTAssertTrue(cut.contains("[…]\n\nSources: Contract"))
    }

    // MARK: The block in the notes

    func testTheBlockKeepsTheNotesAndIsReplacedNotAdded() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = BriefingBlock.block("Key points\n- One", date: date)
        // Empty notes: the block alone.
        XCTAssertEqual(BriefingBlock.placing(first, in: ""), first)
        XCTAssertEqual(BriefingBlock.body(in: first), "Key points\n- One")
        // After the notes, a blank line between; the notes stay character for character.
        let notes = "Join: https://meet.google.com/abc-defg-hij\nAgenda  "
        let placed = BriefingBlock.placing(first, in: notes)
        XCTAssertTrue(placed.hasPrefix(notes + "\n\n"))
        XCTAssertEqual(MeetingAlerts.videoLink(in: [placed])?.absoluteString, "https://meet.google.com/abc-defg-hij", "the video link is still found")
        // Twice: one block, the new text.
        let second = BriefingBlock.block("Key points\n- Two", date: date.addingTimeInterval(60))
        let again = BriefingBlock.placing(second, in: placed)
        XCTAssertEqual(again, notes + "\n\n" + second)
        XCTAssertEqual(again.components(separatedBy: BriefingBlock.endLine).count, 2, "one block")
        XCTAssertEqual(BriefingBlock.body(in: again), "Key points\n- Two")
        // A block in the middle: before and after stay.
        let middle = "Before\n" + first + "\nAfter\nmore"
        XCTAssertEqual(BriefingBlock.placing(second, in: middle), "Before\n" + second + "\nAfter\nmore")
        XCTAssertEqual(BriefingBlock.removing(from: middle), "Before\n\nAfter\nmore")
        XCTAssertEqual(BriefingBlock.removing(from: placed), notes)
        // A head without its end line is no block: nothing is replaced.
        let broken = "Mine\n" + BriefingBlock.headPrefix + ", earlier) ---\nkept"
        XCTAssertNil(BriefingBlock.body(in: broken))
        XCTAssertTrue(BriefingBlock.placing(first, in: broken).hasPrefix(broken + "\n\n"))
        // Notes ending in a newline get one more, not two.
        XCTAssertEqual(BriefingBlock.placing(first, in: "Line\n"), "Line\n\n" + first)
    }

    // MARK: Into the calendar (in memory)

    func testSavingWritesTheBlockIntoThisOccurrenceOnly() throws {
        let editor = MemoryEventEditor(appointments: [], calendars: [work])
        let created = try editor.create(AppointmentDraft(title: "Kickoff", isAllDay: false, start: start, end: start.addingTimeInterval(3600),
                                                          notes: "Join: https://zoom.us/j/123", calendarID: "cal-work"))
        let links = links()
        XCTAssertNil(AppointmentBriefing.saved(in: created, editor: editor))
        let saved = try AppointmentBriefing.save("Key points\n- One", to: created, editor: editor, links: links)
        XCTAssertEqual(AppointmentBriefing.saved(in: saved, editor: editor), "Key points\n- One")
        let notes = try XCTUnwrap(editor.draft(for: saved)?.notes)
        XCTAssertTrue(notes.hasPrefix("Join: https://zoom.us/j/123\n\n"), "the notes before stay")
        try AppointmentBriefing.save("Key points\n- Two", to: saved, editor: editor, links: links)
        let updated = try XCTUnwrap(editor.draft(for: saved)?.notes)
        XCTAssertEqual(updated.components(separatedBy: BriefingBlock.headPrefix).count, 2, "Update Briefing replaces, never duplicates")
        XCTAssertEqual(AppointmentBriefing.saved(in: saved, editor: editor), "Key points\n- Two")
        XCTAssertEqual(MeetingAlerts.videoLink(in: [updated])?.host, "zoom.us")
    }

    func testAnAppointmentThatCannotBeChangedOffersANoteInstead() throws {
        let editor = MemoryEventEditor(appointments: [appointment(attendees: ["Anna"])], calendars: [work])
        let invited = appointment(attendees: ["Anna"])
        XCTAssertEqual(editor.editability(of: invited), .invitation)
        XCTAssertThrowsError(try AppointmentBriefing.save("x", to: invited, editor: editor, links: links()))
        XCTAssertNotNil(AppointmentBriefing.whyNotSaved(.invitation))
        XCTAssertNil(AppointmentBriefing.whyNotSaved(.editable))
        XCTAssertNotNil(AppointmentBriefing.sharedNotesHint(invited), "invited people may see the notes")
        XCTAssertNil(AppointmentBriefing.sharedNotesHint(appointment()))
    }

    // MARK: Save as Note

    func testSaveAsNoteIsLinkedFiledAndReplacedNotDuplicated() throws {
        let context = try TestStore.context()
        let links = links()
        let kickoff = appointment()
        let agenda = note("Agenda", text: "x", in: context)
        links.link(agenda, to: kickoff, in: context)
        // The appointment's bowl is shared with me to view only: not there, the bowl open instead.
        links.setBowl("SHARED", for: kickoff, notes: [], in: context)
        let note = AppointmentBriefing.store("Key points", for: kickoff, linked: links.notes(for: kickoff, among: [agenda]), fallbackBowl: "OPEN",
                                             links: links, in: context, isReadOnly: { $0 == "SHARED" })
        XCTAssertTrue(note.isBriefing)
        XCTAssertEqual(note.title, "Briefing: Kickoff with Studio North")
        XCTAssertEqual(note.projectIDs, ["OPEN"])
        XCTAssertEqual(links.appointment(for: note.id)?.key, kickoff.key, "linked to the appointment")
        let again = AppointmentBriefing.store("Key points 2", for: kickoff, linked: links.notes(for: kickoff, among: [agenda, note]), fallbackBowl: "OPEN",
                                              links: links, in: context, isReadOnly: { $0 == "SHARED" })
        XCTAssertEqual(again.id, note.id, "replaced, not a second one")
        XCTAssertEqual(note.text, "Key points 2")
        XCTAssertEqual(AppointmentBriefing.sources(links.notes(for: kickoff, among: [agenda, note])).readable.map(\.title), ["Agenda"],
                       "the briefing is never its own source")
        // A bowl I may change: there.
        let other = appointment(id: "other")
        links.setBowl("JONAS", for: other, notes: [], in: context)
        XCTAssertEqual(AppointmentBriefing.store("y", for: other, linked: [], fallbackBowl: "OPEN", links: links, in: context, isReadOnly: { _ in false }).projectIDs,
                       ["JONAS"])
    }

    func testABriefingNoteGivesNoTasksOrSuggestions() throws {
        let context = try TestStore.context()
        let note = note("Briefing: Kickoff", text: "- Call Anna tomorrow\nTODO: send the offer", in: context) {
            $0.sourceRaw = AppointmentBriefing.sourceMark
            $0.summary = "## Summary\nx\n\n## Action Items\n- [ ] Call Anna"
            $0.todoSuggestionsRaw = TodoSuggestions.encode([:])
        }
        XCTAssertFalse(TaskDetection.applies(to: note))
        XCTAssertFalse(note.offersTodoSuggestions)
        XCTAssertFalse(note.offersEventSuggestions)
        XCTAssertTrue(note.pendingTodoSuggestions(made: []).isEmpty)
        XCTAssertTrue(TodoSuggestions.take([TaskSuggestion(key: "call anna", title: "Call Anna", line: 4, isMine: true)], dismissing: [], from: note, asOne: false, in: context).isEmpty)
        XCTAssertNil(AutoSummary.kind(of: note), "no summary by itself")
    }

    // MARK: In place on the page (`AppointmentBriefingRun`, in memory)

    private func editableKickoff(_ editor: MemoryEventEditor, notes: String = "Join: https://zoom.us/j/123") throws -> CalendarAppointment {
        try editor.create(AppointmentDraft(title: "Kickoff", isAllDay: false, start: start, end: start.addingTimeInterval(3600),
                                           notes: notes, calendarID: "cal-work"))
    }

    func testTheButtonWritesStraightIntoTheNotesWithoutAPreview() async throws {
        let context = try TestStore.context()
        let editor = MemoryEventEditor(appointments: [], calendars: [work])
        let kickoff = try editableKickoff(editor)
        let agenda = note("Agenda", text: "Budget", in: context)
        let run = AppointmentBriefingRun()
        run.start(kickoff, linked: [agenda], editor: editor, links: links()) { _, _ in "Key points\n- One" }
        XCTAssertTrue(run.isWriting, "the section waits in place")
        await run.finished()
        let result = try XCTUnwrap(run.result)
        XCTAssertTrue(result.isSaved)
        XCTAssertNil(result.reason)
        XCTAssertEqual(AppointmentBriefing.saved(in: kickoff, editor: editor), "Key points\n- One")
        XCTAssertTrue(try XCTUnwrap(editor.draft(for: kickoff)?.notes).hasPrefix("Join: https://zoom.us/j/123\n\n"), "the notes before stay")
        XCTAssertNotNil(run.saved)
        // Update Briefing: the block replaced, never a second one.
        run.start(kickoff, linked: [agenda], editor: editor, links: links()) { _, _ in "Key points\n- Two" }
        await run.finished()
        let notes = try XCTUnwrap(editor.draft(for: kickoff)?.notes)
        XCTAssertEqual(notes.components(separatedBy: BriefingBlock.headPrefix).count, 2)
        XCTAssertEqual(AppointmentBriefing.saved(in: kickoff, editor: editor), "Key points\n- Two")
        XCTAssertEqual(run.result?.text, "Key points\n- Two")
    }

    func testOnlyInvitedPeopleOnAnAppointmentICanChangeAreAskedFor() {
        let alone = appointment()
        let withPeople = appointment(attendees: ["Anna"])
        XCTAssertFalse(AppointmentBriefing.asksBeforeSaving(alone, editability: .editable))
        XCTAssertTrue(AppointmentBriefing.asksBeforeSaving(withPeople, editability: .editable))
        // Not written into the calendar: nothing to ask.
        for editability in [AppointmentEditability.invitation, .readOnlyCalendar, .otherProvider, .notFound] {
            XCTAssertFalse(AppointmentBriefing.asksBeforeSaving(withPeople, editability: editability))
        }
    }

    func testAnAppointmentThatCannotBeChangedKeepsTheBriefingInTheSectionOnly() async throws {
        let context = try TestStore.context()
        let invited = appointment(attendees: ["Anna"])
        let editor = MemoryEventEditor(appointments: [invited], calendars: [work])
        let before = editor.draft(for: invited)?.notes
        let agenda = note("Agenda", text: "Budget", in: context)
        let run = AppointmentBriefingRun()
        run.start(invited, linked: [agenda], editor: editor, links: links()) { _, _ in "Key points" }
        await run.finished()
        let result = try XCTUnwrap(run.result)
        XCTAssertFalse(result.isSaved)
        XCTAssertEqual(result.reason, AppointmentBriefing.whyNotSaved(.invitation))
        XCTAssertEqual(editor.draft(for: invited)?.notes, before, "nothing written")
        XCTAssertNil(run.saved)
        // Save as Note: the section shows the note from now on.
        run.reset()
        XCTAssertEqual(run.phase, .idle)
    }

    func testCancelWritesNothing() async throws {
        let context = try TestStore.context()
        let editor = MemoryEventEditor(appointments: [], calendars: [work])
        let kickoff = try editableKickoff(editor, notes: "Agenda in the invite")
        let agenda = note("Agenda", text: "Budget", in: context)
        let run = AppointmentBriefingRun()
        run.start(kickoff, linked: [agenda], editor: editor, links: links()) { _, _ in
            try await Task.sleep(for: .seconds(30))
            return "Too late"
        }
        run.cancel()
        await run.finished()
        XCTAssertEqual(run.phase, .idle)
        XCTAssertNil(run.failure)
        XCTAssertEqual(editor.draft(for: kickoff)?.notes, "Agenda in the invite")
    }

    func testAFailureIsSaidOnceAndTheSectionIsAsBefore() async throws {
        let context = try TestStore.context()
        let editor = MemoryEventEditor(appointments: [], calendars: [work])
        let kickoff = try editableKickoff(editor, notes: "")
        let agenda = note("Agenda", text: "Budget", in: context)
        let run = AppointmentBriefingRun()
        run.start(kickoff, linked: [agenda], model: .cloud(.openRouter, "none"), editor: editor, links: links()) { _, _ in
            throw SummaryError.emptyResponse
        }
        await run.finished()
        XCTAssertEqual(run.phase, .idle)
        XCTAssertNotNil(run.failure)
        run.dismissFailure()
        XCTAssertNil(run.failure)
        XCTAssertEqual(editor.draft(for: kickoff)?.notes, "")
    }

    func testTheRowMenuAsksThePageOfItsAppointment() {
        let kickoff = appointment()
        AppointmentBriefingRequest.ask(for: kickoff)
        XCTAssertFalse(AppointmentBriefingRequest.take(appointment(id: "other")))
        XCTAssertTrue(AppointmentBriefingRequest.take(kickoff))
        XCTAssertFalse(AppointmentBriefingRequest.take(kickoff), "used up")
    }

    // MARK: Writing (the stand-in, no model, no network)

    func testWritingWithTheStandIn() async throws {
        let context = try TestStore.context()
        let agenda = note("Agenda", text: "Budget", in: context)
        UserDefaults.standard.set(true, forKey: ChatStub.key)
        BriefingStub.delay = 0
        defer {
            UserDefaults.standard.removeObject(forKey: ChatStub.key)
            BriefingStub.delay = 1_200
        }
        let text = try await AppointmentBriefing.write(for: appointment(), linked: [agenda], model: .cloud(.openRouter, "none"))
        XCTAssertTrue(text.hasPrefix("What this is about\nA stand-in briefing for Kickoff with Studio North"), text)
        XCTAssertTrue(text.contains("- Note: Agenda (Agenda)"))
        XCTAssertFalse(text.contains("[ ]"))
        XCTAssertFalse(text.contains("##"))
        XCTAssertTrue(text.hasSuffix("Sources: Agenda"))
    }
}
