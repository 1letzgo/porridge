import SwiftData
import XCTest
@testable import Porridge

/// The app's stock of entries (`NoteStock`): fetched once, the user's own changes at once, the sync's in one fetch per
/// burst, nothing while the week strip moves, and nothing deleted for good left in the lists.
@MainActor
final class NoteStockTests: XCTestCase {
    private func note(_ title: String, in context: ModelContext) -> Note {
        let note = Note()
        note.title = title
        note.titleIsCustom = true
        context.insert(note)
        return note
    }

    /// Waits a little for the stock's tasks (they run on the main actor): only where nothing may happen in that time.
    private func settle(_ milliseconds: Int = 50) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    /// Waits until `condition` holds, at most `timeout`: a fetch asked for in the next pass of the run loop comes as soon
    /// as the main thread is free, which on a busy simulator (the test host still starting, other runs) can take far
    /// longer than a few milliseconds.
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func testFetchesOnceAtTheStart() throws {
        let context = try TestStore.context()
        _ = note("First", in: context)
        try context.save()
        let stock = NoteStock(context: context, observesStore: false)
        XCTAssertEqual(stock.notes.map(\.title), ["First"])
        XCTAssertEqual(stock.generation, 1)
    }

    func testALocalSaveIsInTheListsInTheNextPass() async throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context)
        let added = note("Added", in: context)
        try context.save()
        // The save's notification asks for a fetch in the next pass of the run loop, not after a delay.
        await waitUntil { stock.notes.map(\.id) == [added.id] }
        XCTAssertEqual(stock.notes.map(\.id), [added.id])
        let before = stock.idSignature
        // Deleted and saved: gone from the lists as soon.
        context.delete(added)
        try context.save()
        await waitUntil { stock.notes.isEmpty }
        XCTAssertTrue(stock.notes.isEmpty)
        XCTAssertNotEqual(stock.idSignature, before)
    }

    func testChangesOfTheSyncMakeOneFetchPerBurst() async throws {
        let context = try TestStore.context()
        // The burst's fetch is due a while after its first change; long enough that a busy simulator cannot reach it
        // between the changes.
        let stock = NoteStock(context: context, remoteDelay: .seconds(2), observesStore: false)
        let start = stock.generation
        for index in 0..<5 {
            _ = note("Synced \(index)", in: context)
            stock.remoteChanged()
            await settle(10)
        }
        XCTAssertEqual(stock.generation, start, "nothing fetched while the burst goes on")
        XCTAssertTrue(stock.notes.isEmpty)
        await waitUntil { stock.generation > start }
        await settle(50)
        XCTAssertEqual(stock.generation, start + 1, "one fetch for the burst")
        XCTAssertEqual(stock.notes.count, 5)
    }

    func testALocalChangeIsNotHeldBackByABurstOfTheSync() async throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context, remoteDelay: .seconds(5), observesStore: false)
        stock.remoteChanged()
        let mine = note("Mine", in: context)
        stock.setNeedsReload()
        await waitUntil(timeout: .seconds(4)) { stock.notes.map(\.id) == [mine.id] }
        XCTAssertEqual(stock.notes.map(\.id), [mine.id], "the local change brings the fetch forward")
    }

    func testWaitsWhileTheWeekStripMoves() async throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context, observesStore: false)
        let start = stock.generation
        let motion = DayStripMotion.shared
        motion.began { true }
        _ = note("During the drag", in: context)
        stock.setNeedsReload()
        await settle(60)
        XCTAssertEqual(stock.generation, start, "not fetched while the strip moves")
        motion.ended()
        await waitUntil { stock.generation > start }
        XCTAssertEqual(stock.generation, start + 1)
        XCTAssertEqual(stock.notes.map(\.title), ["During the drag"])
    }

    func testWhatTheSyncDeletedLeavesTheListsAtOnce() async throws {
        let context = try TestStore.context()
        let gone = note("Gone", in: context)
        let kept = note("Kept", in: context)
        try context.save()
        let stock = NoteStock(context: context, remoteDelay: .seconds(5), observesStore: false)
        XCTAssertEqual(stock.notes.count, 2)
        context.delete(gone)
        try context.save()
        stock.remoteChanged()
        XCTAssertEqual(stock.notes.map(\.id), [kept.id], "no entry deleted for good is read again")
    }

    func testTheListsAreThoseOfTheQueriesTheyReplace() throws {
        let context = try TestStore.context()
        for name in ["beta", "Alpha", "alpha", "Ölmühle", "Zeta"] { context.insert(NoteFolder(name: name)) }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<6 {
            let made = note("Entry \(index)", in: context)
            made.createdAt = base.addingTimeInterval(Double(index * 7 % 6) * 60)
            made.updatedAt = base.addingTimeInterval(Double(index * 5 % 6) * 60)
        }
        context.insert(ChatThread(projectID: nil))
        try context.save()
        let stock = NoteStock(context: context, observesStore: false)
        // The `@Query(sort: \NoteFolder.name)` of the sheets, the Triage's entries and the chat page's chats.
        XCTAssertEqual(stock.projects.map(\.id), try context.fetch(FetchDescriptor<NoteFolder>(sortBy: [SortDescriptor(\.name)])).map(\.id))
        XCTAssertEqual(stock.notes.map(\.id), try context.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])).map(\.id))
        XCTAssertEqual(stock.threads.map(\.id), try context.fetch(FetchDescriptor<ChatThread>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])).map(\.id))
        // Merge's `@Query(sort: \Note.createdAt, order: .reverse)`: the stock's entries sorted by creation.
        XCTAssertEqual(
            stock.notes.sorted { $0.createdAt > $1.createdAt }.map(\.id),
            try context.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).map(\.id)
        )
    }

    func testAChatsEntriesFollowEachFetch() async throws {
        let context = try TestStore.context()
        let chat = ChatThread(projectID: nil)
        let other = ChatThread(projectID: nil)
        context.insert(chat)
        context.insert(other)
        context.insert(ChatEntry(threadID: chat.id, role: .user, text: "First"))
        context.insert(ChatEntry(threadID: other.id, role: .user, text: "Elsewhere"))
        try context.save()
        let stock = NoteStock(context: context)
        XCTAssertEqual(stock.chatEntries(of: chat.id).map(\.text), ["First"])
        // The answer is saved whole: in the chat after the next fetch, in the next pass of the run loop.
        context.insert(ChatEntry(threadID: chat.id, role: .assistant, text: "Answer"))
        try context.save()
        await waitUntil { stock.generation > 1 }
        XCTAssertEqual(stock.chatEntries(of: chat.id).map(\.text), ["First", "Answer"])
        XCTAssertEqual(stock.chatEntries(of: other.id).map(\.text), ["Elsewhere"])
    }

    func testAChatMadeAMomentAgoIsFoundBeforeTheFetch() throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context, observesStore: false)
        let chat = ChatThread(projectID: nil)
        context.insert(chat)
        try context.save()
        XCTAssertTrue(stock.threads.isEmpty)
        XCTAssertEqual(stock.thread(chat.id)?.id, chat.id)
        XCTAssertNil(stock.thread(UUID()))
    }

    func testAStockMadeByATestGoesAway() async throws {
        let context = try TestStore.context()
        weak var gone: NoteStock?
        do {
            let stock = NoteStock(context: context)
            stock.setNeedsReload(after: .seconds(5))
            gone = stock
        }
        await waitUntil { gone == nil }
        XCTAssertNil(gone, "neither its observers nor its waiting fetch keep it")
    }
}
