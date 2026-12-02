import CloudKit
import CryptoKit
import XCTest
@testable import Porridge

/// The scan's fingerprints kept between scans (`SharedNoteFingerprints`, `SharedNotePayload.contentKey`): an unchanged
/// entry is not encoded again, and every change of an entry is still sent, also one that leaves `updatedAt` alone.
@MainActor
final class BowlSharingScanTests: XCTestCase {
    private let bowlID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private var bowlKey: String { SharedBowlNames.bowlKey(bowlID) }

    private func note() -> Note {
        let note = Note()
        note.title = "Meeting"
        note.text = "- [ ] Milk\n- [ ] Bread"
        note.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        note.updatedAt = Date(timeIntervalSince1970: 1_700_000_100)
        note.segmentsData = Data("[{\"text\":\"abc\"}]".utf8)
        note.pageText = "Page"
        note.projectIDs = [bowlKey]
        return note
    }

    /// Every field of the payload, changed on its own, changes the key. A field added to the payload must be added
    /// here too (the test fails until it is).
    func testEveryPayloadFieldChangesTheKey() throws {
        let entry = note()
        let base = SharedNotePayload(entry)
        let baseKey = try XCTUnwrap(base.contentKey)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let changes: [String: (inout SharedNotePayload) -> Void] = [
            "version": { $0.version += 1 },
            "id": { $0.id = UUID() },
            "title": { $0.title += "!" },
            "text": { $0.text = "- [x] Milk\n- [ ] Bread" },
            "createdAt": { $0.createdAt = date },
            "updatedAt": { $0.updatedAt = $0.updatedAt.addingTimeInterval(0.001) },
            "statusRaw": { $0.statusRaw = "failed" },
            "errorMessage": { $0.errorMessage = "Oops" },
            "audioFileNames": { $0.audioFileNames = ["a.m4a"] },
            "deletedAt": { $0.deletedAt = date },
            "url": { $0.url = "https://example.com" },
            "pageText": { $0.pageText = nil },
            "labels": { $0.labels = ["work"] },
            "summary": { $0.summary = "## Summary" },
            "summaryModel": { $0.summaryModel = "Model" },
            "summarizedAt": { $0.summarizedAt = date },
            "titleIsCustom": { $0.titleIsCustom.toggle() },
            "duration": { $0.duration += 1 },
            "inputName": { $0.inputName = "Mic" },
            "channelCount": { $0.channelCount += 1 },
            "speakerModeRaw": { $0.speakerModeRaw += "x" },
            "audioFileName": { $0.audioFileName = "rec.m4a" },
            "speakersData": { $0.speakersData = Data("[]".utf8) },
            "segmentsData": { $0.segmentsData = Data("[{\"text\":\"abd\"}]".utf8) },
            "sourceRaw": { $0.sourceRaw += "x" },
            "attachmentsData": { $0.attachmentsData = Data("[]".utf8) },
            "filedAt": { $0.filedAt = date },
            "todoStateRaw": { $0.todoStateRaw = "open" },
            "todoDoneAt": { $0.todoDoneAt = date },
            "todoSourceID": { $0.todoSourceID = "x" },
            "todoDueDay": { $0.todoDueDay = "2026-12-24" },
            "todoSuggestionsRaw": { $0.todoSuggestionsRaw = TodoMarks.setting(.priority, to: "high", in: nil) },
        ]
        let labels = Mirror(reflecting: base).children.compactMap(\.label)
        XCTAssertEqual(Set(labels), Set(changes.keys), "every field of the payload needs a change here")
        for label in labels {
            var changed = base
            changes[label]?(&changed)
            XCTAssertNotEqual(changed.fingerprint, base.fingerprint, label)
            XCTAssertNotEqual(changed.contentKey, baseKey, label)
        }
        // The same content once more is the same key.
        XCTAssertEqual(SharedNotePayload(entry).contentKey, baseKey)
        // A value moved from one field to the next is another key too (names and lengths are part of it).
        var a = base, b = base
        a.summary = "x"; a.summaryModel = nil
        b.summary = nil; b.summaryModel = "x"
        XCTAssertNotEqual(a.contentKey, b.contentKey)
    }

    /// With the fingerprints kept between scans: nothing is sent for an unchanged entry, and each change is sent, also
    /// those that do not raise `updatedAt` (the page text cleared, a mark, a transcript of the same length).
    func testKeptFingerprintsStillSendEveryChange() {
        let entry = note()
        var info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName, name: "Garden")
        info.bowlHash = SharedBowlNames.bowlFingerprint(name: "Garden")
        let fingerprints = SharedNoteFingerprints()
        func plan() -> SharedBowlOutgoing {
            defer { fingerprints.endScan() }
            return SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [entry], fingerprint: fingerprints.print) { _ in true }
        }
        func sent() {
            info.noteZoneVersion(entry.id.uuidString, payload: SharedNotePayload(entry))
        }
        sent()
        XCTAssertTrue(plan().isEmpty)
        XCTAssertTrue(plan().isEmpty)

        let date = entry.updatedAt
        let changes: [(String, () -> Void)] = [
            ("page text cleared", { entry.pageText = nil }),
            ("mark set", { entry.todoSuggestionsRaw = TodoMarks.setting(.priority, to: "high", in: entry.todoSuggestionsRaw) }),
            ("subtask ticked", { entry.text = "- [x] Milk\n- [ ] Bread" }),
            ("transcript, same length", { entry.segmentsData = Data("[{\"text\":\"abd\"}]".utf8) }),
            ("label", { entry.labels = ["work"] }),
        ]
        for (name, change) in changes {
            change()
            XCTAssertEqual(entry.updatedAt, date)
            XCTAssertEqual(plan().noteSaves, [entry.id], name)
            sent()
            XCTAssertTrue(plan().isEmpty, name)
        }
        // The same as without the kept fingerprints.
        XCTAssertEqual(
            SharedBowlPlanner.plan(bowlID: bowlID, bowlName: "Garden", info: info, notes: [entry]) { _ in true },
            plan()
        )
    }
}
