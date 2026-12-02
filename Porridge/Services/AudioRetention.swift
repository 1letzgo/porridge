import Foundation
import SwiftData

/// What becomes of a recording once its transcript is there (owner, 2026-12-02: "generell wollen wir die audiodatei
/// nicht mehr mit syncronisieren und sie nach dem transcribe automatisch löschen"). Recordings never go to iCloud
/// (`CloudFiles`, shared bowls) and stay on the device they were made on. Right after the transcript is stored, the
/// recording is deleted there, unless "Keep Audio" is on (Settings › Recording, this device only); then it stays on
/// this device. A recording is deleted only when that is safe (`decide`): the transcript is there and stored, nothing
/// failed, and nothing else waits for the file. Otherwise it stays, so "Try Again" and "Transcribe Again" still work,
/// and the rule is asked again after the next transcript.
///
/// The decision knows nothing of SwiftData (`Facts`), so the tests ask it for every state.
enum AudioRetention {
    /// On: recordings stay on this device after their transcript. Off (the default): they are deleted.
    static let keepAudioKey = "keepAudio"

    static func keepsAudio(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: keepAudioKey)
    }

    // MARK: Words

    static let settingTitle = "Keep Audio"
    static let settingFootnote = "Recordings are deleted once they are transcribed and are never synced with iCloud. "
        + "With Keep Audio on, they stay on this device only. Without the recording there is no playback, "
        + "no Transcribe Again and no Detect Speakers Again."
    /// On the page of a meeting whose recording is on another device only (recorded there, kept there).
    static let elsewhereHint = "The recording is only on the device it was made on."

    // MARK: Deciding

    /// Why a recording stays.
    enum Reason: String, Equatable, Sendable {
        /// "Keep Audio" is on on this device.
        case keepAudioOn
        /// The note is not done: waiting, being transcribed, or failed ("Try Again" needs the file).
        case notReady
        /// The transcript is empty ("No speech was detected."): "Transcribe Again" needs the file.
        case noTranscript
        /// Something went wrong on the way, speaker detection included ("Detect Speakers Again" needs the file).
        case hasError
        /// A part recorded later waits for its transcript (`pendingAudioFileName`).
        case pendingPart
        /// Another transcription for this note waits or runs.
        case moreWork
        /// The transcript could not be stored: the file is the only copy of what was said.
        case notSaved
        /// A copy of someone else's entry from a shared bowl: their recording, not this device's to delete.
        case sharedCopy
    }

    enum Decision: Equatable, Sendable {
        case delete
        case keep(Reason)
    }

    /// What is known of a note when its recording could go.
    struct Facts: Equatable, Sendable {
        var status: ProcessingStatus
        /// Its transcript has words (a meeting's segments; for the dictation of a plain note its text).
        var hasTranscript: Bool
        var hasError: Bool = false
        var hasPendingPart: Bool = false
        /// Another transcription of this note waits or runs (`ProcessingService`).
        var hasMoreWork: Bool = false
        /// The transcript is stored (the save right before did not fail).
        var isSaved: Bool = true
        var isSharedCopy: Bool = false
    }

    /// Delete only when it is safe; the first reason to keep wins.
    static func decide(_ facts: Facts, keepAudio: Bool) -> Decision {
        if keepAudio { return .keep(.keepAudioOn) }
        if facts.isSharedCopy { return .keep(.sharedCopy) }
        guard facts.status == .ready else { return .keep(.notReady) }
        guard !facts.hasPendingPart else { return .keep(.pendingPart) }
        guard !facts.hasMoreWork else { return .keep(.moreWork) }
        guard !facts.hasError else { return .keep(.hasError) }
        guard facts.hasTranscript else { return .keep(.noTranscript) }
        guard facts.isSaved else { return .keep(.notSaved) }
        return .delete
    }

    /// Words in the transcript, not only empty pieces.
    static func hasTranscript(_ segments: [TranscriptSegment]) -> Bool {
        segments.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The facts of `note` as it is now.
    @MainActor
    static func facts(of note: Note, hasMoreWork: Bool = false, isSaved: Bool = true) -> Facts {
        Facts(
            status: note.status,
            hasTranscript: note.isRecording
                ? hasTranscript(note.segments)
                : !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            hasError: !(note.errorMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            hasPendingPart: note.pendingAudioFileName != nil,
            hasMoreWork: hasMoreWork,
            isSaved: isSaved,
            isSharedCopy: note.shareCopyToken != nil
        )
    }

    // MARK: Files

    /// Whether this device can delete the file: here always; in iCloud only while it syncs (with sync off the copy
    /// there is only read, `AudioStore.deletesCloudCopies`); nowhere known here (on another device) never. That
    /// device deletes its own.
    static func canDelete(_ state: StoredFileState, syncing: Bool) -> Bool {
        switch state {
        case .local: true
        case .downloaded, .inCloud: syncing
        case .missing: false
        }
    }

    static func canDelete(_ name: String) -> Bool {
        AudioStore.isPlainName(name) && canDelete(AudioStore.state(of: name), syncing: AudioStore.deletesCloudCopies())
    }

    // MARK: Merging

    /// The line under the choice of Merge Recordings (both apps), if there is something to say about the audio of
    /// `notes` (the meeting merged into and the chosen ones): without "Keep Audio" the recordings go
    /// (`NoteMerger.merge`); with it, they are joined only when every one of them can be read here or from iCloud.
    @MainActor
    static func mergeWarning(_ notes: [Note], keepAudio: Bool = keepsAudio()) -> String? {
        guard notes.count > 1, notes.contains(where: { $0.audioFileName != nil }) else { return nil }
        if !keepAudio, notes.allSatisfy({ $0.audioFileName == nil || hasTranscript($0.segments) }) {
            return "Keep Audio is off: the recordings are deleted and the merged meeting has no audio."
        }
        if !notes.allSatisfy(\.hasAudio) {
            return "Some recordings are not on this device or in iCloud. The merged meeting will have no audio."
        }
        return nil
    }

    // MARK: After a transcript

    /// Right after `note` got its transcript here: deletes its recordings when `decide` allows it. The note lets go
    /// of them first and is saved (checked); only then are the files deleted, so a failed save keeps both the names
    /// and the files. Names this device cannot delete (`canDelete`) stay with the note. Returns the deleted names.
    @MainActor @discardableResult
    static func releaseAfterTranscript(
        _ note: Note, facts: Facts, keepAudio: Bool = keepsAudio(),
        canDelete: (String) -> Bool = { AudioRetention.canDelete($0) },
        save: () throws -> Void, delete: (String) -> Void = { AudioStore.delete($0) }
    ) -> [String] {
        guard decide(facts, keepAudio: keepAudio) == .delete else { return [] }
        let main = note.audioFileName.flatMap { canDelete($0) ? $0 : nil }
        let extra = note.audioFileNames.filter(canDelete)
        let names = [main].compactMap { $0 } + extra
        guard !names.isEmpty else { return [] }
        let before = (note.audioFileName, note.audioFileNames)
        if main != nil { note.audioFileName = nil }
        note.audioFileNames.removeAll { extra.contains($0) }
        do {
            try save()
        } catch {
            print("[audio] transcript stored, recording kept: \(error.localizedDescription)")
            note.audioFileName = before.0
            note.audioFileNames = before.1
            return []
        }
        names.forEach(delete)
        return names
    }
}
