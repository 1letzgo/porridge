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

    /// Waits a little for the stock's tasks (they run on the main actor).
    private func settle(_ milliseconds: Int = 50) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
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
        await settle(20)
        XCTAssertEqual(stock.notes.map(\.id), [added.id])
        let before = stock.idSignature
        // Deleted and saved: gone from the lists as soon.
        context.delete(added)
        try context.save()
        await settle(20)
        XCTAssertTrue(stock.notes.isEmpty)
        XCTAssertNotEqual(stock.idSignature, before)
    }

    func testChangesOfTheSyncMakeOneFetchPerBurst() async throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context, remoteDelay: .milliseconds(300), observesStore: false)
        let start = stock.generation
        for index in 0..<5 {
            _ = note("Synced \(index)", in: context)
            stock.remoteChanged()
            await settle(20)
        }
        XCTAssertEqual(stock.generation, start, "nothing fetched while the burst goes on")
        XCTAssertTrue(stock.notes.isEmpty)
        await settle(450)
        XCTAssertEqual(stock.generation, start + 1, "one fetch for the burst")
        XCTAssertEqual(stock.notes.count, 5)
    }

    func testALocalChangeIsNotHeldBackByABurstOfTheSync() async throws {
        let context = try TestStore.context()
        let stock = NoteStock(context: context, remoteDelay: .seconds(5), observesStore: false)
        stock.remoteChanged()
        let mine = note("Mine", in: context)
        stock.setNeedsReload()
        await settle(30)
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
        await settle(60)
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

    func testAStockMadeByATestGoesAway() async throws {
        let context = try TestStore.context()
        weak var gone: NoteStock?
        do {
            let stock = NoteStock(context: context)
            stock.setNeedsReload(after: .seconds(5))
            gone = stock
        }
        await settle(20)
        XCTAssertNil(gone, "neither its observers nor its waiting fetch keep it")
    }
}
