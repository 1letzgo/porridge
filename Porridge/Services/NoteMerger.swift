import AVFoundation
import Foundation
import SwiftData

/// Combines several recorded notes into one: transcripts in time order, speakers matched up, recordings joined.
@MainActor
enum NoteMerger {
    enum MergeError: LocalizedError {
        case audio

        var errorDescription: String? {
            switch self {
            case .audio: "The recordings could not be combined."
            }
        }
    }

    private static let defaultNamePrefix = "Speaker "

    /// Merges `others` into `base`; `base` keeps its title and the others are deleted.
    /// Without "Keep Audio" (`AudioRetention`) and with every recording no longer needed for its own sake
    /// (`AudioRetention.isReleasable`), the recordings are not joined: the ones on this device only are deleted once
    /// the merged meeting is stored, the others stay named (`audioFileNames`).
    static func merge(
        _ others: [Note], into base: Note, context: ModelContext, keepAudio: Bool = AudioRetention.keepsAudio(),
        canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) },
        delete: (String) -> Void = { AudioStore.deleteLocal($0) }, defaults: UserDefaults = .standard
    ) async throws {
        let obsolete = try await join(
            ([base] + others).sorted { $0.createdAt < $1.createdAt }, into: base, keepAudio: keepAudio,
            releasable: { AudioRetention.isReleasable($0) }, canDelete: canDelete)
        for meeting in others {
            // Recordings a note carries from an earlier merge move to `base`; deleting the note must not take them along.
            base.audioFileNames += meeting.audioFileNames.filter { !base.audioFileNames.contains($0) }
            meeting.audioFileNames = []
            meeting.audioFileName = nil
            // Its attachments move along as well.
            if !meeting.attachments.isEmpty {
                base.attachments += meeting.attachments
                meeting.attachments = []
            }
            NoteStore.deletePermanently(meeting, in: context)
        }
        // A failed save deletes nothing (the notes may still name the files).
        AudioRetention.deleteAfterSave(obsolete, save: { try context.save() }, delete: delete, defaults: defaults)
    }

    /// Adds a part recorded later to the end of `base`. `part` is a scratch note that is never stored. Returns the
    /// recordings to delete once `base` is stored. `releasable`: whether a recording (the meeting's as it was before,
    /// or the part's) is no longer needed for its own sake, decided by the caller from each one's own transcript and
    /// error (`ProcessingService.finishContinuation`), never from the joined transcript.
    static func append(
        _ part: Note, to base: Note, keepAudio: Bool = AudioRetention.keepsAudio(), releasable: (Note) -> Bool,
        canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) }
    ) async throws -> [String] {
        try await join([base, part], into: base, keepAudio: keepAudio, releasable: releasable, canDelete: canDelete)
    }

    private static func join(
        _ ordered: [Note], into base: Note, keepAudio: Bool, releasable: (Note) -> Bool, canDelete: (String) -> Bool
    ) async throws -> [String] {
        // The recordings come first: the joined audio decides where each transcript starts.
        let oldAudio = ordered.compactMap(\.audioFileName)
        // No joined audio without "Keep Audio" when no recording is needed any more for its own sake: it would be
        // deleted at once. One that is (no words, an error, someone else's) keeps the audio joined as before.
        let dropsAudio = !keepAudio && ordered.allSatisfy { $0.audioFileName == nil || releasable($0) }
        // Errors are kept (a speaker detection that failed, the mark of a live transcript only): "Detect Speakers
        // Again" and the clean-up still see them.
        let errors = ordered.compactMap(\.errorMessage).filter { AudioRetention.hasWords($0) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        // Recordings that are in iCloud and not downloaded here come first, so they can be joined. One iCloud does
        // not have is not waited for: the notes are combined without joined audio, as before.
        if !dropsAudio {
            for name in oldAudio where AudioStore.isInCloud(name) {
                try await AudioStore.download(name)
            }
        }
        var mergedAudio: String?
        var offsets: [Double] = []
        var total = 0.0
        if !dropsAudio, ordered.allSatisfy(\.hasLocalAudio) {
            let joined = try await concatenate(oldAudio.map { AudioStore.url(for: $0) })
            mergedAudio = joined.fileName
            offsets = joined.offsets
            total = joined.duration
        } else {
            for meeting in ordered {
                offsets.append(total)
                total += max(meeting.duration, meeting.segments.last?.end ?? 0)
            }
        }

        // Speakers: the same person (profile, name or voice) becomes one speaker.
        var speakers: [Speaker] = []
        var segments: [TranscriptSegment] = []
        for (index, meeting) in ordered.enumerated() {
            var idMap: [String: String] = [:]
            for speaker in meeting.speakers {
                if let match = speakers.firstIndex(where: { isSamePerson($0, speaker) }) {
                    idMap[speaker.id] = speakers[match].id
                    if speakers[match].voice == nil {
                        speakers[match].voice = speaker.voice
                        speakers[match].voiceSeconds = speaker.voiceSeconds
                    }
                    if speakers[match].profileID == nil { speakers[match].profileID = speaker.profileID }
                } else {
                    var copy = speaker
                    copy.id = "m\(speakers.count + 1)"
                    copy.colorIndex = speakers.count
                    speakers.append(copy)
                    idMap[speaker.id] = copy.id
                }
            }
            for var segment in meeting.segments {
                segment.start += offsets[index]
                segment.end += offsets[index]
                segment.speakerId = segment.speakerId.flatMap { idMap[$0] }
                segments.append(segment)
            }
        }
        // Several unnamed speakers from different meetings would all be called "Speaker 1".
        var number = 1
        for index in speakers.indices where speakers[index].name.hasPrefix(defaultNamePrefix) && speakers[index].profileID == nil {
            speakers[index].name = "\(defaultNamePrefix)\(number)"
            number += 1
        }

        // Old recordings are only deleted after everything above worked, and once the caller stored the result
        // (returned). Without a joined file they stay with the note: nothing pointing at them would take them off this
        // device for good. Only files on this device that iCloud has no copy of go (`canDelete`); any other stays
        // named (a copy in iCloud goes only when the user says so, `RecordingCleanup`).
        var obsolete: [String] = []
        if dropsAudio || mergedAudio != nil {
            obsolete = oldAudio.filter(canDelete)
            base.audioFileNames += oldAudio.filter { !obsolete.contains($0) && !base.audioFileNames.contains($0) }
        } else {
            base.audioFileNames += oldAudio
        }
        base.audioFileName = mergedAudio
        if let mergedAudio, let info = AudioStore.audioInfo(for: mergedAudio) {
            base.channelCount = info.channels
        }

        base.createdAt = ordered[0].createdAt
        // The notes' own texts are joined in time order too.
        base.text = ordered.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        base.updatedAt = Date()
        base.duration = total
        base.segments = segments
        base.speakers = speakers
        base.speakerMode = speakers.isEmpty ? .none : .diarized
        base.summary = nil
        base.summaryModel = nil
        base.summarizedAt = nil
        base.errorMessage = errors.isEmpty ? nil : errors.joined(separator: "\n")
        base.status = .ready
        return obsolete
    }

    private static func isSamePerson(_ a: Speaker, _ b: Speaker) -> Bool {
        if let pa = a.profileID, let pb = b.profileID { return pa == pb }
        let aNamed = !a.name.hasPrefix(defaultNamePrefix)
        let bNamed = !b.name.hasPrefix(defaultNamePrefix)
        if aNamed, bNamed { return a.name.caseInsensitiveCompare(b.name) == .orderedSame }
        // At least one is unnamed: compare voices.
        guard let da = a.voice, let db = b.voice else { return false }
        return VoiceMath.cosine(VoiceMath.floats(from: da), VoiceMath.floats(from: db)) >= VoiceProfiles.matchThreshold
    }

    /// Joins the recordings one after another into a new file. `offsets` are the start times of each part.
    private static func concatenate(_ urls: [URL]) async throws -> (fileName: String, offsets: [Double], duration: Double) {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MergeError.audio
        }
        var cursor = CMTime.zero
        var offsets: [Double] = []
        for url in urls {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { throw MergeError.audio }
            offsets.append(cursor.seconds)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: cursor)
            cursor = CMTimeAdd(cursor, duration)
        }

        let name = AudioStore.newFileName()
        let output = AudioStore.localURL(for: name)
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw MergeError.audio
        }
        do {
            try await export.export(to: output, as: .m4a)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw MergeError.audio
        }
        return (name, offsets, cursor.seconds)
    }
}
