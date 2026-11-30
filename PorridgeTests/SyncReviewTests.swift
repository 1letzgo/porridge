import SwiftData
import XCTest
@testable import Porridge

/// Findings of the review of the sync and data layer (code review, 2026-11-30).
@MainActor
final class SyncReviewTests: XCTestCase {
    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: StuckWork.key)
    }

    // MARK: - Another device's transcription is not released here

    private func waitingNote(in context: ModelContext, updated: Date) -> Note {
        let note = Note()
        note.audioFileName = AudioStore.newFileName()
        note.status = .transcribing
        note.updatedAt = updated
        context.insert(note)
        try? context.save()
        return note
    }

    func testAnotherDevicesTranscriptionIsLeftAlone() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date())
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .transcribing, "its file is on the device that works on it")
    }

    func testOwnStuckTranscriptionIsReleased() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date())
        StuckWork.markStarted(note.id)
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .ready)
        XCTAssertFalse(StuckWork.startedHere().contains(note.id.uuidString), "the mark goes with the work")
    }

    func testAnotherDevicesTranscriptionIsReleasedAfterAWeek() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date().addingTimeInterval(-StuckWork.foreignGrace - 60))
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .ready)
    }

    func testAnotherDevicesPartRecordedLaterIsKept() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = Note()
        note.text = "Before"
        note.pendingAudioFileName = AudioStore.newFileName()
        context.insert(note)
        try context.save()
        ProcessingService(container: context.container).resumePending()
        XCTAssertNotNil(note.pendingAudioFileName)
    }

    // MARK: - With sync off iCloud copies are only read

    func testICloudCopiesAreDeletedOnlyWithSyncOn() {
        XCTAssertTrue(AudioStore.deletesCloudCopies(.iCloud))
        XCTAssertFalse(AudioStore.deletesCloudCopies(.off), "the notes of the other devices are not seen here")
    }

    // MARK: - A store opened without CloudKit does not sync

    func testLocalFallbackTurnsSyncOff() {
        XCTAssertEqual(SyncMode.effective(launched: .iCloud, storeIsLocalOnly: false), .iCloud)
        XCTAssertEqual(SyncMode.effective(launched: .iCloud, storeIsLocalOnly: true), .off, "no uploads, no sharing")
        XCTAssertEqual(SyncMode.effective(launched: .off, storeIsLocalOnly: false), .off)
    }
}
