import FluidAudio
import Foundation

/// Where summaries are written: a model on the device, or a cloud provider with the user's own key.
enum SummaryBilling: String {
    case local
    case byok
}

/// The model that turns speech into text: the chosen one does it everywhere (transcript, live, dictation).
enum SpeechEngine: String, CaseIterable, Identifiable {
    case parakeet
    case apple
    case whisper

    var id: String { rawValue }

    /// Short name for the settings switcher.
    var shortLabel: String {
        switch self {
        case .parakeet: "Parakeet"
        case .apple: "Apple"
        case .whisper: "Whisper"
        }
    }


    /// Under a recording's status while its model is on the way. The texts are whole ones, not a name put into one.
    func downloadText(_ progress: Double) -> String {
        let percent = Int(progress * 100)
        return switch self {
        case .parakeet: String(localized: "Downloading Parakeet v3 (one time) – \(percent) %")
        case .apple: String(localized: "Downloading Apple Speech (one time) – \(percent) %")
        case .whisper: String(localized: "Downloading Whisper (one time) – \(percent) %")
        }
    }

    /// The engines this device offers (Apple's model needs iOS/macOS 26 with on-device speech, Whisper a newer chip).
    static var available: [SpeechEngine] { available(apple: AppleSpeech.isSupported, whisper: WhisperSpeech.isSupported) }

    static func available(apple: Bool, whisper: Bool) -> [SpeechEngine] {
        (apple ? [.apple] : []) + [.parakeet] + (whisper ? [.whisper] : [])
    }

    /// The engine for a stored value; Parakeet for one this version or this device does not have.
    static func resolve(_ stored: String?, available: [SpeechEngine]) -> SpeechEngine {
        stored.flatMap(SpeechEngine.init).flatMap { available.contains($0) ? $0 : nil } ?? .parakeet
    }

    /// Whether the app may load it by itself at launch: only what needs no download (Apple's is the system's).
    static func preloads(_ engine: SpeechEngine, isInstalled: (SpeechEngine) -> Bool) -> Bool {
        engine == .apple || isInstalled(engine)
    }
}

enum AppSettings {
    static let speechEngineKey = "speechEngine"
    static let onboardingDoneKey = "onboardingDone"
    static let languageKey = "transcriptionLanguage"
    static let speakerDetectionKey = "speakerDetection"
    static let billingKey = "summaryBilling"
    static let localModelKey = "localModel"
    static let externalModelsKey = "summaryExternalModels"
    /// Off by default: a new note opens for typing. On: it starts recording right away.
    static let recordsNewNotesKey = "recordsNewNotes"
    static let customTemplatesKey = "customSummaryTemplates"
    static let voiceRecognitionKey = "voiceRecognition"
    static let providerKey = "aiProvider"
    static let customBaseURLKey = "aiCustomBaseURL"
    /// The user's own name (and other ways it is written, comma separated): the summaries name them.
    static let myNameKey = "myName"
    /// Links, images, files, shared text and imported audio get a summary by themselves (`AutoSummary`).
    static let summarizeIncomingKey = "summarizeIncoming"
    /// The model the chat answers with (`SummaryModel.chat`): a `SummaryModel.id`; empty or missing is the default model.
    static let chatModelKey = "chatModel"
    /// The voice marked as the user's in the speaker list (`VoiceProfile.id`), and its name for matching.
    static let myVoiceKey = "myVoice"
    static let myVoiceNameKey = "myVoiceName"

    static let languages: [(code: String, name: String)] = [
        ("auto", String(localized: "Automatic", comment: "Language setting: the language is detected")),
        ("de", String(localized: "German")),
        ("en", String(localized: "English")),
        ("fr", String(localized: "French")),
        ("es", String(localized: "Spanish")),
        ("it", String(localized: "Italian")),
        ("nl", String(localized: "Dutch")),
        ("pt", String(localized: "Portuguese")),
        ("pl", String(localized: "Polish")),
    ]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            languageKey: "auto",
            // The model built into the system needs no download; Parakeet where it is missing.
            speechEngineKey: (AppleSpeech.isSupported ? SpeechEngine.apple : SpeechEngine.parakeet).rawValue,
            onboardingDoneKey: false,
            speakerDetectionKey: true,
            billingKey: SummaryBilling.local.rawValue,
            localModelKey: LocalModel.defaultChoice.rawValue,
            voiceRecognitionKey: true,
            recordsNewNotesKey: false,
            summarizeIncomingKey: true,
            providerKey: AIProvider.openRouter.rawValue,
        ])
    }

    /// The names the user goes by, lowercased; empty when none is set.
    static var recordsNewNotes: Bool { UserDefaults.standard.bool(forKey: recordsNewNotesKey) }
    static var summarizeIncoming: Bool { UserDefaults.standard.bool(forKey: summarizeIncomingKey) }

    static var myNames: [String] {
        myNames(from: UserDefaults.standard.string(forKey: myNameKey) ?? "", voice: UserDefaults.standard.string(forKey: myVoiceNameKey) ?? "")
    }

    /// The user's name as they wrote it first, for the summaries; nil when none is set.
    static var myName: String? {
        (UserDefaults.standard.string(forKey: myNameKey) ?? "").split(separator: ",").first
            .map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            ?? UserDefaults.standard.string(forKey: myVoiceNameKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether a speaker is the user: the voice marked as the user's, or a name of the user.
    static func isMe(_ speaker: Speaker) -> Bool {
        if let id = speaker.profileID, id == UserDefaults.standard.string(forKey: myVoiceKey) { return true }
        return isMe(speaker.name)
    }

    /// Marks a voice as the user's (nil: none).
    static func setMyVoice(_ profile: VoiceProfile?) {
        UserDefaults.standard.set(profile?.id.uuidString, forKey: myVoiceKey)
        UserDefaults.standard.set(profile?.name, forKey: myVoiceNameKey)
    }

    /// Whether a speaker or owner name is the user: the whole name or the first name of either side matches.
    static func isMe(_ name: String, names: [String] = myNames) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !name.isEmpty else { return false }
        return names.contains { mine in
            name == mine || name.split(separator: " ").first.map(String.init) == mine
                || mine.split(separator: " ").first.map(String.init) == name
        }
    }

    static func myNames(from raw: String, voice: String = "") -> [String] {
        (raw.split(separator: ",").map(String.init) + [voice])
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    static var language: Language? {
        Language(rawValue: UserDefaults.standard.string(forKey: languageKey) ?? "auto")
    }

    static var speechEngine: SpeechEngine {
        SpeechEngine.resolve(UserDefaults.standard.string(forKey: speechEngineKey), available: SpeechEngine.available)
    }

    static var voiceRecognitionEnabled: Bool {
        UserDefaults.standard.bool(forKey: voiceRecognitionKey)
    }

    static var speakerDetectionEnabled: Bool {
        UserDefaults.standard.bool(forKey: speakerDetectionKey)
    }

    static var billing: SummaryBilling {
        SummaryBilling(rawValue: UserDefaults.standard.string(forKey: billingKey) ?? "") ?? .local
    }
}
