import Foundation

struct Speaker: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var colorIndex: Int
    /// Voice print of this speaker in this meeting (Float32 bytes) and the seconds of speech behind it.
    var voice: Data?
    var voiceSeconds: Double?
    /// The recognized or taught person (`VoiceProfile.id`).
    var profileID: String?
}

extension Speaker {
    /// The name as it is shown (`SpeakerName.display`). Stored, synced, exported and sent to a model is `name`.
    var displayName: String { SpeakerName.display(name) }
}

/// The names the app gives speakers by itself. They are data: stored, synced, shared with other people and compared,
/// also by earlier versions, so they stay English in every language. Only what is shown is translated (`display`),
/// and a translated one that comes back from a text field is stored as the English one (`stored`).
enum SpeakerName {
    /// The microphone's name in a call recorded on the Mac while the user's own name is not known.
    static let me = "Me"
    /// The right channel of such a call (the Mac's sound) until the user gives it a name.
    static let others = "Others"
    static let numberedPrefix = "Speaker "

    /// "Speaker 2".
    static func numbered(_ number: Int) -> String { numberedPrefix + String(number) }

    /// Starts like the name of a detected speaker nobody has named yet.
    static func isNumbered(_ name: String) -> Bool { name.hasPrefix(numberedPrefix) }

    /// The user by the microphone's default name.
    static func isMe(_ name: String) -> Bool { name.caseInsensitiveCompare(me) == .orderedSame }

    /// A standard name, known by its exact stored form.
    enum Standard: Equatable {
        case me
        case others
        case numbered(Int)

        init?(stored name: String) {
            switch name {
            case SpeakerName.me: self = .me
            case SpeakerName.others: self = .others
            default:
                // "Speaker 007" or "Speaker 2026" is the user's own.
                guard SpeakerName.isNumbered(name), let number = Int(name.dropFirst(SpeakerName.numberedPrefix.count)),
                      (1...999).contains(number), SpeakerName.numbered(number) == name else { return nil }
                self = .numbered(number)
            }
        }

        var stored: String {
            switch self {
            case .me: SpeakerName.me
            case .others: SpeakerName.others
            case .numbered(let number): SpeakerName.numbered(number)
            }
        }

        var localized: String {
            switch self {
            case .me: String(localized: "Me")
            case .others: String(localized: "Others")
            case .numbered(let number): String(localized: "Speaker \(number)")
            }
        }
    }

    /// A stored name as it is shown: a standard name in the app's language, any other unchanged.
    static func display(_ stored: String, translate: (Standard) -> String = { $0.localized }) -> String {
        Standard(stored: stored).map(translate) ?? stored
    }

    /// What to store for a name from a text field (or a choice): a standard name as it is shown becomes its stored
    /// form, any other stays. `current` (the stored name the field was filled with) and `myName` (the user's own) are
    /// no standard names and stay too, even when one is the word for "Me".
    static func stored(
        for typed: String, current: String? = nil, myName: String? = AppSettings.myName,
        translate: (Standard) -> String = { $0.localized }
    ) -> String {
        guard typed != current, typed != myName else { return typed }
        var candidates: [Standard] = [.me, .others]
        // The number may stand anywhere in the translation, in the digits of the language.
        let digits = typed.compactMap(\.wholeNumberValue)
        if (1...3).contains(digits.count), digits.allSatisfy({ $0 < 10 }) {
            candidates.append(.numbered(digits.reduce(0) { $0 * 10 + $1 }))
        }
        return candidates.first { translate($0) == typed }?.stored ?? typed
    }
}

struct TranscriptSegment: Codable, Hashable, Identifiable {
    var id = UUID()
    var speakerId: String?
    var start: Double
    var end: Double
    var text: String
}

/// A short note typed during a recording, at its place in the meeting.
struct RecordingNote: Identifiable, Equatable {
    var id = UUID()
    var at: TimeInterval
    var text: String

    /// The notes as the text of the meeting: one list item each, with the time. The summary reads them from there.
    static func markdown(_ notes: [RecordingNote]) -> String {
        notes.map { "- \($0.at.clockString) \($0.text)" }.joined(separator: "\n")
    }
}

/// A recognized word with timing, independent of the ASR library.
struct Word: Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

enum ProcessingStatus: String, Codable {
    case recorded
    case transcribing
    case ready
    case failed
}

enum SpeakerMode: String, Codable {
    /// No speaker separation.
    case none
    /// Each audio channel belongs to one speaker (e.g. DJI Mic in stereo mode).
    case channels
    /// Speakers detected from a single channel via diarization.
    case diarized
}

extension TimeInterval {
    var clockString: String {
        let total = Int(self.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    var durationText: String {
        let minutes = Int((self / 60).rounded())
        if self < 60 { return String(localized: "\(Int(self)) sec") }
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    /// The same in English whatever the app's language: for what a model reads.
    var fixedDurationText: String {
        let minutes = Int((self / 60).rounded())
        if self < 60 { return "\(Int(self)) sec" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}
