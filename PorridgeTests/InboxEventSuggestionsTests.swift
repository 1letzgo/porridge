import SwiftData
import XCTest
@testable import Porridge

/// A file with appointments sent into Porridge: once its automatic summary is written, the Inbox offers the appointments
/// without the entry being opened (owner, 2026-12-04: "Die Vorschläge daraus, müssen in der inbox als Vorschläge
/// angezeigt werden, ohne die Datei manuell zu öffnen"); what was dismissed or added is not offered again. Fixed texts
/// and a fixed day; no model, no calendar.
@MainActor
final class InboxEventSuggestionsTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Sunday, 29 November 2026, 10:00 in Berlin.
    private var entryDate: Date { berlin.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10))! }

    /// What the automatic summary of a club's date plan (a PDF) writes.
    private let summary = """
    ## Zusammenfassung
    Der Trainingsplan des Vereins für das erste Halbjahr 2027.

    ## Termine
    - Neujahrstraining | 2027-01-03 10:00–13:00 | Rastede |
    - Saisonauftakt | 2027-01-23 08:00 | Seelze |
    - Starter Cup | 2027-02-06 | Nordenham |

    TAGS: verein, training
    """

    /// A PDF shared into the app, read and summarized in the background, never opened.
    private func sharedPlan(in context: ModelContext? = nil) -> Note {
        let note = Note()
        note.source = .share
        note.createdAt = entryDate
        note.updatedAt = entryDate
        note.attachments = [Attachment(fileName: "plan.pdf", name: "Trainingsplan.pdf", kindRaw: "pdf")]
        note.pageText = "Trainingsplan 2027"
        note.summary = summary
        note.summarizedAt = entryDate
        context?.insert(note)
        return note
    }

    func testASummarizedFileOffersItsAppointmentsInTheInbox() throws {
        let file = sharedPlan()
        XCTAssertEqual(Inbox.notes([file]).map(\.id), [file.id], "it waits in the Inbox")
        XCTAssertTrue(EntryAction.canFile(file), "its row offers what it suggests")
        XCTAssertTrue(file.isSaved, "a file gets no to-dos")
        let events = file.pendingEventSuggestions
        XCTAssertEqual(events.map(\.title), ["Neujahrstraining", "Saisonauftakt", "Starter Cup"])

        let line = try XCTUnwrap(SummaryEvents.inboxLine(events))
        XCTAssertTrue(line.text.hasPrefix("Neujahrstraining · "), line.text)
        XCTAssertNotNil(line.more, "two more are named")
        XCTAssertTrue(SummaryEvents.inboxSpoken(events).contains("Neujahrstraining"))

        let one = try XCTUnwrap(SummaryEvents.inboxLine([events[2]]))
        XCTAssertNil(one.more)
        XCTAssertNil(SummaryEvents.inboxLine([]), "no line without appointments")
    }

    func testNothingBeforeTheSummaryAndNothingForALink() {
        let waiting = sharedPlan()
        waiting.summary = nil
        waiting.summarizedAt = nil
        XCTAssertTrue(waiting.pendingEventSuggestions.isEmpty, "until the summary is written")

        let link = sharedPlan()
        link.url = "https://example.com/plan"
        XCTAssertTrue(link.pendingEventSuggestions.isEmpty, "a web page never gives appointments")
    }

    func testDismissedAndAddedOnesStayDecided() throws {
        let context = try TestStore.context()
        let file = sharedPlan(in: context)
        let events = file.pendingEventSuggestions
        SummaryEvents.mark([events[0]], SummaryEvents.dismissed, on: file, in: context)
        SummaryEvents.mark([events[1]], SummaryEvents.added, on: file, in: context)
        XCTAssertEqual(file.pendingEventSuggestions.map(\.title), ["Starter Cup"])

        // Written again (on another device, or Summarize Again) with other words around them: still decided.
        file.summary = summary.replacingOccurrences(of: "Der Trainingsplan des Vereins", with: "Der neue Trainingsplan des Vereins")
        XCTAssertEqual(file.pendingEventSuggestions.map(\.title), ["Starter Cup"])

        SummaryEvents.mark(file.pendingEventSuggestions, SummaryEvents.dismissed, on: file, in: context)
        XCTAssertTrue(file.pendingEventSuggestions.isEmpty)
        XCTAssertNil(SummaryEvents.inboxLine(file.pendingEventSuggestions), "the row's line goes")
    }

    // MARK: A short file with a date is summarized too

    private func shortFile(_ text: String, kindRaw: String = "pdf") -> Note {
        let note = Note()
        note.source = .share
        note.createdAt = entryDate
        note.updatedAt = entryDate
        note.attachments = [Attachment(fileName: "a.\(kindRaw == "image" ? "jpg" : "pdf")", name: "Einladung", kindRaw: kindRaw)]
        note.pageText = text
        return note
    }

    func testAShortInvitationWithADateIsSummarized() {
        let invitation = shortFile("Einladung zum Elternabend\nDienstag, 15.12.2026 um 19 Uhr in der Aula")
        XCTAssertLessThan(invitation.pageText!.count, AutoSummary.minimumCharacters)
        XCTAssertTrue(AutoSummary.isDue(invitation, isOrigin: true, enabled: true, now: entryDate), "it names a date")

        let photo = shortFile("Sommerfest am 4. Juli 2027 ab 15 Uhr im Garten", kindRaw: "image")
        XCTAssertTrue(AutoSummary.isDue(photo, isOrigin: true, enabled: true, now: entryDate))

        let noDate = shortFile("Einladung zum Elternabend in der Aula der Schule")
        XCTAssertFalse(AutoSummary.isDue(noDate, isOrigin: true, enabled: true, now: entryDate), "no date, too short")

        let tiny = shortFile("Am 15.12.")
        XCTAssertFalse(AutoSummary.isDue(tiny, isOrigin: true, enabled: true, now: entryDate), "too little even with a date")

        XCTAssertFalse(AutoSummary.hasEnoughMaterial("Konzert am 15.12.2026 um 20 Uhr in der Stadthalle", kind: .link, entryDate: entryDate),
                       "a link's short page stays without a summary")
        XCTAssertTrue(AutoSummary.hasEnoughMaterial("Konzert am 15.12.2026 um 20 Uhr in der Stadthalle", kind: .sharedText, entryDate: entryDate))
    }
}
