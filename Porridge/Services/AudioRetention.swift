import Foundation
import SwiftData

/// What becomes of a recording once its transcript is there (owner, 2026-12-02: "generell wollen wir die audiodatei
/// nicht mehr mit syncronisieren und sie nach dem transcribe automatisch löschen"). Recordings never go to iCloud
/// (`CloudFiles`, shared bowls) and stay on the device they were made on. Right after the transcript is stored, the
/// recording is deleted there, unless "Keep Audio" is on (Settings › Recording, this device only); then it stays on
/// this device. A recording is deleted by itself only when that is safe (`decide`): the transcript is there and
/// stored, nothing failed, nothing else waits for the file, and the file is on this device only (a copy in iCloud
/// goes only when the user says so, `RecordingCleanup`). Otherwise it stays, so "Try Again" and "Transcribe Again"
/// still work, and the rule is asked again after the next transcript.
///
/// The decision knows nothing of SwiftData (`Facts`), so the tests ask it for every state.
enum AudioRetention {
    /// On: recordings stay on this device after their transcript. Off (the default): they are deleted.
    static let keepAudioKey = "keepAudio"

    static func keepsAudio(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: keepAudioKey)
    }

    // MARK: Words

    static let settingTitle = String(localized: "Keep Audio")
    static let settingFootnote = String(localized: """
        Recordings are deleted once they are transcribed and are never synced with iCloud. \
        With Keep Audio on, they stay on this device only. Without the recording there is no playback, \
        no Transcribe Again and no Detect Speakers Again.
        """)
    /// On the page of a meeting whose recording is on another device only (recorded there, kept there).
    static let elsewhereHint = String(localized: "The recording is only on the device it was made on.")
    /// The mark of a meeting that has only its live transcript: its transcription never finished and another device
    /// let it go after a long while (`ProcessingService.resumePending`, `StuckWork`). As an error message it keeps
    /// the recording (`decide`, `RecordingCleanup`) on every device; a transcript made later takes it away.
    static let liveTranscriptOnly = String(localized: "Only the live transcript is here: the recording was not transcribed.")

    // MARK: Deciding

    /// Why a recording stays.
    enum Reason: String, Equatable, Sendable {
        /// "Keep Audio" is on on this device.
        case keepAudioOn
        /// The note is not done: waiting, being transcribed, or failed ("Try Again" needs the file).
        case notReady
        /// The transcript is empty ("No speech was detected."): "Transcribe Again" needs the file.
        case noTranscript
        /// Something went wrong on the way, speaker detection included ("Detect Speakers Again" needs the file), or
        /// only the live transcript is there (`liveTranscriptOnly`).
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

    static func hasWords(_ text: String?) -> Bool {
        !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The facts of `note` as it is now.
    @MainActor
    static func facts(of note: Note, hasMoreWork: Bool = false, isSaved: Bool = true) -> Facts {
        Facts(
            status: note.status,
            hasTranscript: note.isRecording ? hasTranscript(note.segments) : hasWords(note.text),
            hasError: hasWords(note.errorMessage),
            hasPendingPart: note.pendingAudioFileName != nil,
            hasMoreWork: hasMoreWork,
            isSaved: isSaved,
            isSharedCopy: note.shareCopyToken != nil
        )
    }

    // MARK: Files

    /// Whether the clean-up of the recordings from before (`RecordingCleanup`, only once the user said so) can
    /// delete the file: here always; in iCloud only while it syncs (with sync off the copy there is only read,
    /// `AudioStore.deletesCloudCopies`); nowhere known here (on another device) never.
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

    /// Whether a recording may go by itself after a transcript: only a file in the folder on this device that iCloud
    /// has no copy of. A copy in iCloud may be the only one (an earlier version moved recordings there) and may be
    /// what another device keeps with "Keep Audio": it goes only when the user says so (`RecordingCleanup`).
    /// `inCloud` nil: not known yet (the container is still looked for), so it stays.
    static func isAutoDeletable(_ state: StoredFileState, inCloud: Bool?) -> Bool {
        guard case .local = state else { return false }
        return inCloud == false
    }

    static func canDeleteAfterTranscript(_ name: String) -> Bool {
        AudioStore.isPlainName(name) && isAutoDeletable(AudioStore.state(of: name), inCloud: AudioStore.hasCloudCopy(name))
    }

    // MARK: Deleting after a save

    /// Names about to be deleted after a save (UserDefaults, this device): the next launch finishes a deleting that a
    /// crash cut short between the save and the files (`finishInterruptedDeletes`).
    static let pendingDeletesKey = "recordingsToDelete"

    /// Saves, then deletes `names`. A failed save deletes nothing and returns false.
    @discardableResult
    static func deleteAfterSave(
        _ names: [String], save: () throws -> Void, delete: (String) -> Void = { AudioStore.deleteLocal($0) },
        defaults: UserDefaults = .standard
    ) -> Bool {
        let noted = defaults.stringArray(forKey: pendingDeletesKey) ?? []
        if !names.isEmpty { defaults.set(noted + names.filter { !noted.contains($0) }, forKey: pendingDeletesKey) }
        defer {
            let left = (defaults.stringArray(forKey: pendingDeletesKey) ?? []).filter { !names.contains($0) }
            if left.isEmpty { defaults.removeObject(forKey: pendingDeletesKey) } else { defaults.set(left, forKey: pendingDeletesKey) }
        }
        do {
            try save()
        } catch {
            print("[audio] not saved, recordings kept: \(error.localizedDescription)")
            return false
        }
        names.forEach(delete)
        return true
    }

    /// At launch: names left from a deleting that was cut short. One no entry names any more (the save went through)
    /// is deleted when it may go by itself (`canDelete`); one an entry still names (the save did not go through)
    /// stays. Either way it is forgotten. `referenced` must come from a fetch that worked. Returns the deleted names.
    @discardableResult
    static func finishInterruptedDeletes(
        referenced: Set<String>, canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) },
        delete: (String) -> Void = { AudioStore.deleteLocal($0) }, defaults: UserDefaults = .standard
    ) -> [String] {
        let names = defaults.stringArray(forKey: pendingDeletesKey) ?? []
        guard !names.isEmpty else { return [] }
        let due = names.filter { !referenced.contains($0) && canDelete($0) }
        due.forEach(delete)
        defaults.removeObject(forKey: pendingDeletesKey)
        return due
    }

    // MARK: Merging

    /// The line under the choice of Merge Recordings (both apps), if there is something to say about the audio of
    /// `notes` (the meeting merged into and the chosen ones): without "Keep Audio" the recordings go
    /// (`NoteMerger.merge`); with it, they are joined only when every one of them can be read here or from iCloud.
    @MainActor
    static func mergeWarning(_ notes: [Note], keepAudio: Bool = keepsAudio()) -> String? {
        guard notes.count > 1, notes.contains(where: { $0.audioFileName != nil }) else { return nil }
        if !keepAudio, notes.allSatisfy({ $0.audioFileName == nil || isReleasable($0) }) {
            return String(localized: "Keep Audio is off: the recordings are deleted and the merged meeting has no audio.")
        }
        if !notes.allSatisfy(\.hasAudio) {
            return String(localized: "Some recordings are not on this device or in iCloud. The merged meeting will have no audio.")
        }
        return nil
    }

    /// The recording of `note` is no longer needed for its own sake: words in its own transcript, no error (the mark
    /// of a live transcript only included), not someone else's entry. Asked of each recording when meetings are
    /// joined (`NoteMerger`), never of the joined transcript.
    @MainActor
    static func isReleasable(_ note: Note) -> Bool {
        hasTranscript(note.segments) && !hasWords(note.errorMessage) && note.shareCopyToken == nil
    }

    // MARK: After a transcript

    /// Right after `note` got its transcript here: deletes its recording (`audioFileName`) when `decide` allows it and
    /// it may go by itself (`canDelete`: on this device only, iCloud has no copy). The note lets go of it first and
    /// is saved (checked); only then is the file deleted, so a failed save keeps both the name and the file. Other
    /// recordings the note keeps (`audioFileNames`: parts without words, dictations kept) are never deleted here: the
    /// transcript of the note says nothing about them. Returns the deleted names.
    @MainActor @discardableResult
    static func releaseAfterTranscript(
        _ note: Note, facts: Facts, keepAudio: Bool = keepsAudio(),
        canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) },
        save: () throws -> Void, delete: (String) -> Void = { AudioStore.deleteLocal($0) },
        defaults: UserDefaults = .standard
    ) -> [String] {
        guard decide(facts, keepAudio: keepAudio) == .delete, let name = note.audioFileName, canDelete(name) else { return [] }
        note.audioFileName = nil
        guard deleteAfterSave([name], save: save, delete: delete, defaults: defaults) else {
            note.audioFileName = name
            return []
        }
        return [name]
    }
}
