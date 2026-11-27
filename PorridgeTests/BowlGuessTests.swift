import SwiftData
import XCTest
@testable import Porridge

/// The bowl guessed for an Inbox entry from where similar entries went (`BowlGuess`), with profiles made by hand.
@MainActor
final class BowlGuessTests: XCTestCase {
    private var context: ModelContext!
    private var notes: [Note] = []
    private var profiles: [UUID: SimilarEntries.Profile] = [:]
    private var rejections: BowlRejections!

    override func setUp() async throws {
        context = try TestStore.context()
        notes = []
        profiles = [:]
        rejections = BowlRejections()
    }

    // MARK: Making entries

    private func bowl(_ name: String) -> NoteFolder {
        let bowl = NoteFolder(name: name)
        context.insert(bowl)
        return bowl
    }

    /// A vector whose cosine with the target's ([1, 0, 0, 0]) is `score`; `side` picks which other axis.
    private func vector(score: Float, side: Int = 1) -> [Float] {
        var v: [Float] = [score, 0, 0, 0]
        v[side] = (1 - score * score).squareRoot()
        return v
    }

    @discardableResult
    private func entry(
        _ title: String, text: String = "Some words about compost, mulch, seedlings and watering", in bowl: NoteFolder? = nil,
        vector: [Float]? = nil, url: String? = nil
    ) -> Note {
        let note = Note()
        note.title = title
        note.text = text
        note.url = url
        if url != nil { note.source = .link }
        if let bowl { note.projectIDs = [Projects.key(bowl)] }
        context.insert(note)
        notes.append(note)
        let words = Set((title + " " + text).lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 })
        profiles[note.id] = SimilarEntries.Profile(vector: vector, words: words)
        return note
    }

    private var target: [Float] { [1, 0, 0, 0] }

    /// Runs the guess over all entries made so far.
    @discardableResult
    private func run(bowls: [NoteFolder], readOnly: Set<UUID> = []) -> Int {
        let chunks = Dictionary(grouping: ChatRetrieval.chunks(from: notes), by: \.noteID)
        let waiting = notes.filter(\.isInInbox)
        return BowlGuess.apply(to: waiting, all: notes, bowls: bowls, chunksByNote: chunks, profiles: profiles,
                               rejections: rejections, isReadOnly: { readOnly.contains($0) })
    }

    // MARK: The vote

    func testTheMajorityOfTheMostSimilarFiledEntriesDecides() {
        let garden = bowl("Garden"), work = bowl("Work")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        entry("Hedge", in: garden, vector: vector(score: 0.6, side: 3))
        entry("Standup", in: work, vector: vector(score: 0.9))
        entry("Roadmap", in: work, vector: vector(score: 0.5))
        // Far away, no vote.
        entry("Budget", in: work, vector: vector(score: 0.1))
        let new = entry("Tomatoes", vector: target)
        XCTAssertEqual(run(bowls: [garden, work]), 1)
        XCTAssertEqual(new.suggestedProjectIDs, [Projects.key(garden)])
        XCTAssertTrue(new.isInInbox, "Only a suggestion: the entry stays in the Inbox")
    }

    func testNoSuggestionUnderTheThreshold() {
        let garden = bowl("Garden")
        let below = BowlGuess.minimumScore - 0.05
        entry("Roses", in: garden, vector: vector(score: below))
        entry("Lawn", in: garden, vector: vector(score: below, side: 2))
        entry("Hedge", in: garden, vector: vector(score: below, side: 3))
        let new = entry("Tomatoes", vector: target)
        XCTAssertEqual(run(bowls: [garden]), 0)
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
    }

    func testOneNeighbourIsNotEnough() {
        let garden = bowl("Garden")
        entry("Roses", in: garden, vector: vector(score: 0.9))
        let new = entry("Tomatoes", vector: target)
        run(bowls: [garden])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
    }

    func testNoMajorityNoSuggestion() {
        let garden = bowl("Garden"), work = bowl("Work"), home = bowl("Home")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        entry("Standup", in: work, vector: vector(score: 0.75, side: 3))
        entry("Roadmap", in: work, vector: vector(score: 0.6))
        entry("Kitchen", in: home, vector: vector(score: 0.65, side: 2))
        let new = entry("Tomatoes", vector: target)
        run(bowls: [garden, work, home])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty, "2 of 5 is no majority")
    }

    func testEntriesWithOnlyAShortTitleAreLeftOut() {
        let garden = bowl("Garden")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        let new = entry("Tomatoes", text: "", vector: target)
        run(bowls: [garden])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
        // A few words of text are not enough either.
        let short = entry("Tomatoes", text: "buy", vector: target)
        run(bowls: [garden])
        XCTAssertTrue(short.suggestedProjectIDs.isEmpty)
    }

    func testNeverForTodosRemindersOrImagesWithoutText() {
        let garden = bowl("Garden")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        entry("Hedge", in: garden, vector: vector(score: 0.6, side: 3))
        let todo = entry("Water the tomatoes", vector: target)
        todo.todoState = .open
        let imported = entry("Buy compost", vector: target)
        imported.fromReminder = "ext-1"
        imported.todoState = .none
        let photo = entry("IMG_0001", text: "", vector: target)
        photo.source = .share
        photo.attachments = [Attachment(fileName: "a.jpg", name: "IMG_0001.jpg", kindRaw: Attachment.Kind.image.rawValue)]
        run(bowls: [garden])
        XCTAssertTrue(todo.suggestedProjectIDs.isEmpty)
        XCTAssertTrue(imported.suggestedProjectIDs.isEmpty)
        XCTAssertTrue(photo.suggestedProjectIDs.isEmpty)
        // A photo whose text was read out of it counts like a note.
        let scan = entry("IMG_0002", text: "", vector: target)
        scan.source = .share
        scan.attachments = [Attachment(fileName: "b.jpg", name: "IMG_0002.jpg", kindRaw: Attachment.Kind.image.rawValue)]
        scan.pageText = "Seed packets: tomatoes, basil, sunflowers, sow indoors in March"
        profiles[scan.id]?.words.formUnion(["seed", "packets", "tomatoes", "basil", "sunflowers"])
        run(bowls: [garden])
        XCTAssertEqual(scan.suggestedProjectIDs, [Projects.key(garden)])
    }

    func testArchivedAndViewOnlyBowlsAreNeverSuggested() {
        let archived = bowl("Old Garden"), shared = bowl("Shared Garden")
        archived.archivedAt = Date()
        entry("Roses", in: archived, vector: vector(score: 0.8))
        entry("Lawn", in: archived, vector: vector(score: 0.7, side: 2))
        entry("Hedge", in: shared, vector: vector(score: 0.6, side: 3))
        entry("Pond", in: shared, vector: vector(score: 0.6))
        let new = entry("Tomatoes", vector: target)
        run(bowls: [archived, shared], readOnly: [shared.id])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
    }

    // MARK: The site of a link

    func testTheSiteOfALink() {
        XCTAssertEqual(BowlGuess.registrableDomain("www.craigmod.com"), "craigmod.com")
        XCTAssertEqual(BowlGuess.registrableDomain("blog.example.com"), "example.com")
        XCTAssertEqual(BowlGuess.registrableDomain("www.bbc.co.uk"), "bbc.co.uk")
        XCTAssertEqual(BowlGuess.registrableDomain("news.abc.net.au"), "abc.net.au")
        XCTAssertNil(BowlGuess.registrableDomain("localhost"))
        XCTAssertNil(BowlGuess.registrableDomain("192.168.0.1"))
    }

    func testALinkGoesWhereTwoOfItsSiteWent() {
        let reading = bowl("Reading"), work = bowl("Work")
        entry("Fewer, Better", in: reading, url: "https://craigmod.com/essays/fewer_better/")
        entry("Walking", in: reading, url: "https://www.craigmod.com/essays/walking/")
        entry("Ridgeline 1", in: work, url: "https://craigmod.com/ridgeline/1")
        // Its page could not be read: no text, no vector.
        let new = entry("On Ridgeline", text: "", url: "https://blog.craigmod.com/ridgeline/")
        profiles[new.id] = nil
        run(bowls: [reading, work])
        XCTAssertEqual(new.suggestedProjectIDs, [Projects.key(reading)])
    }

    func testATieOfSitesSuggestsNothing() {
        let reading = bowl("Reading"), work = bowl("Work")
        entry("A", in: reading, url: "https://craigmod.com/a")
        entry("B", in: reading, url: "https://craigmod.com/b")
        entry("C", in: work, url: "https://craigmod.com/c")
        entry("D", in: work, url: "https://craigmod.com/d")
        let new = entry("E", text: "", url: "https://craigmod.com/e")
        profiles[new.id] = nil
        run(bowls: [reading, work])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
        // One link of a site is not enough.
        XCTAssertNil(BowlGuess.domainBowl(for: "x.org", filed: [("x.org", "R")]))
    }

    // MARK: What was there, what was dropped

    func testADroppedSuggestionDoesNotComeBack() {
        let garden = bowl("Garden")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        let new = entry("Tomatoes", vector: target)
        run(bowls: [garden])
        XCTAssertEqual(new.suggestedProjectIDs, [Projects.key(garden)])
        Inbox.dismissSuggestions(new, in: context, rejections: rejections)
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
        XCTAssertTrue(rejections.contains(note: new.id, bowl: Projects.key(garden)))
        run(bowls: [garden])
        XCTAssertTrue(new.suggestedProjectIDs.isEmpty)
        // Another entry still gets it.
        let other = entry("Basil", vector: target)
        run(bowls: [garden])
        XCTAssertEqual(other.suggestedProjectIDs, [Projects.key(garden)])
    }

    func testRejectionsAreKeptAndLimited() {
        let suite = "BowlGuessTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = BowlRejections(defaults: defaults)
        let id = UUID()
        first.add([BowlRejections.key(note: id, bowl: "B")])
        XCTAssertTrue(BowlRejections(defaults: defaults).contains(note: id, bowl: "B"), "Kept in the settings")
        first.add((0..<(BowlRejections.limit + 10)).map { "x\($0)" })
        XCTAssertEqual(first.count, BowlRejections.limit)
        XCTAssertFalse(first.contains(note: id, bowl: "B"), "The oldest go first")
    }

    func testASuggestionThatIsThereStays() {
        let garden = bowl("Garden"), bills = bowl("Bills")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        let new = entry("Tomatoes", vector: target)
        // From the sender rule or the model's answer.
        new.suggestedProjectIDs = [Projects.key(bills)]
        XCTAssertEqual(run(bowls: [garden, bills]), 0)
        XCTAssertEqual(new.suggestedProjectIDs, [Projects.key(bills)])
    }

    func testAnEntryWithASuggestionLeavesTheGroupSuggestion() throws {
        let garden = bowl("Garden")
        entry("Roses", in: garden, vector: vector(score: 0.8))
        entry("Lawn", in: garden, vector: vector(score: 0.7, side: 2))
        var inbox: [Note] = []
        for title in ["Tomatoes", "Basil", "Chives"] {
            let note = entry(title, vector: target)
            note.labels = ["herbs"]
            inbox.append(note)
        }
        let unrelated = entry("Pumpkins", vector: vector(score: 0.1, side: 3))
        unrelated.labels = ["herbs"]
        // Before the guess the four make a group by their tag.
        XCTAssertNotNil(InboxBundler.suggestion(inbox: notes.filter(\.isInInbox), vectors: [:], dismissed: []))
        run(bowls: [garden])
        XCTAssertTrue(inbox.allSatisfy { $0.suggestedProjectIDs == [Projects.key(garden)] })
        XCTAssertEqual(InboxBundler.eligible(notes).map(\.id), [unrelated.id])
        XCTAssertNil(InboxBundler.suggestion(inbox: notes.filter(\.isInInbox), vectors: [:], dismissed: []))
    }
}
