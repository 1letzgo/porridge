import AVFoundation
import FluidAudio
import Foundation

struct TranscriptionOutput: Sendable {
    let text: String
    let words: [Word]
}

/// What speaker detection found: the turns, and one voice print per detected voice (by the turns' speaker label).
struct Diarization: Sendable {
    var segments: [DiarizedSegment]
    var voices: [String: [Float]] = [:]
}

/// Owns the FluidAudio models: Parakeet TDT v3 (0.6B) for ASR and the offline
/// pyannote pipeline for speaker diarization on single-channel recordings.
actor TranscriptionEngine {
    static let shared = TranscriptionEngine()
    static let asrVersion: AsrModelVersion = .v3

    private struct LoadedASR: @unchecked Sendable {
        let manager: AsrManager
        let models: AsrModels
    }

    private var asrTask: Task<LoadedASR, Error>?
    private var diarizer: OfflineDiarizerManager?
    /// The diarizer's models, loaded a second time only when a run with an upper limit of voices is asked for (the
    /// limit is part of a manager's configuration, and the default manager does not hand its models out).
    private var limitedModels: OfflineDiarizerModels?

    nonisolated static var asrInstalled: Bool {
        // A test run leaves the owner's models alone (`DataLocation.keepsOffModels`).
        if DataLocation.keepsOffModels { return false }
        return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: asrVersion), version: asrVersion)
    }

    nonisolated static var diarizerInstalled: Bool {
        if DataLocation.keepsOffModels { return false }
        let dir = MLModelConfigurationUtils.defaultModelsDirectory(for: .diarizer)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return !contents.isEmpty
    }

    @discardableResult
    func loadASR(progress: ProgressHandler? = nil) async throws -> AsrManager {
        try await loadedASR(progress: progress).manager
    }

    private func loadedASR(progress: ProgressHandler? = nil) async throws -> LoadedASR {
        if let asrTask { return try await asrTask.value }
        // Never in a test run (`DataLocation.keepsOffModels`).
        if DataLocation.keepsOffModels { throw TestRunRefusal() }
        let task = Task<LoadedASR, Error> {
            let models = try await AsrModels.downloadAndLoad(version: Self.asrVersion, progressHandler: progress)
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            return LoadedASR(manager: manager, models: models)
        }
        asrTask = task
        do {
            return try await task.value
        } catch {
            asrTask = nil
            throw error
        }
    }

    /// Deletes the downloaded Parakeet files; the model is loaded again (and downloaded) when needed.
    func deleteASR() {
        if DataLocation.keepsOffModels { return }
        asrTask?.cancel()
        asrTask = nil
        try? FileManager.default.removeItem(at: AsrModels.defaultCacheDirectory(for: Self.asrVersion))
    }

    /// Deletes the downloaded speaker detection files.
    func deleteDiarizer() {
        if DataLocation.keepsOffModels { return }
        diarizer = nil
        limitedModels = nil
        try? FileManager.default.removeItem(at: MLModelConfigurationUtils.defaultModelsDirectory(for: .diarizer))
    }

    /// Parakeet's decoding for the live transcript (`RollingRecognizer`).
    func live(language: Language?) async throws -> RollingRecognizer.Decode {
        let asr = try await loadASR()
        return { samples in
            var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            do {
                let result = try await asr.transcribe(samples, decoderState: &state, language: language)
                return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                print("[live] decode failed: \(error)")
                return nil
            }
        }
    }

    func loadDiarizer() async throws {
        if diarizer != nil { return }
        if DataLocation.keepsOffModels { throw TestRunRefusal() }
        let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
        try await manager.prepareModels()
        if diarizer == nil { diarizer = manager }
    }

    /// Transcribes mono samples held in memory (inline dictation). No file round trip.
    func transcribe(samples: [Float], sampleRate: Double, language: Language?) async throws -> String {
        var samples = samples
        let minimum = Int(sampleRate)
        if samples.count < minimum { samples += [Float](repeating: 0, count: minimum - samples.count) }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return "" }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }

        let engine = AppSettings.speechEngine
        if engine != .parakeet {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: url) }
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
            return try await engine == .apple
                ? AppleSpeech.transcribe(url, language: language).text
                : WhisperSpeech.shared.transcribe(url, language: language?.rawValue).text
        }
        let asr = try await loadASR()
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        do {
            return try await asr.transcribe(buffer, decoderState: &state, language: language).text
        } catch ASRError.invalidAudioData {
            return ""
        }
    }

    /// Transcribes a 16 kHz mono file and returns text plus word timings. `terms` (the recording's names and terms,
    /// `Vocabulary.terms`) are a hint for Apple's model; Parakeet and Whisper take none, their text is respelled afterwards
    /// (`Vocabulary.respell`).
    func transcribe(_ url: URL, language: Language?, terms: [String] = []) async throws -> TranscriptionOutput {
        switch AppSettings.speechEngine {
        case .apple: return try await AppleSpeech.transcribe(url, language: language, terms: terms)
        case .whisper: return try await WhisperSpeech.shared.transcribe(url, language: language?.rawValue)
        case .parakeet: break
        }
        let asr = try await loadASR()
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result: ASRResult
        do {
            result = try await asr.transcribe(url, decoderState: &state, language: language)
        } catch ASRError.invalidAudioData {
            return TranscriptionOutput(text: "", words: [])
        }
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            Word(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
        return TranscriptionOutput(text: result.text, words: words)
    }

    /// One voice print per time span (in seconds) of a 16 kHz mono file.
    func embed(_ url: URL, spans: [Range<Double>]) async throws -> [[Float]] {
        guard !spans.isEmpty else { return [] }
        try await loadDiarizer()
        guard let diarizer else { return [] }
        let (source, _) = try AudioSourceFactory().makeDiskBackedSource(from: url, targetSampleRate: 16_000)
        defer { source.cleanup() }
        return try await diarizer.embedSpans(audioSource: source, spans: spans)
    }

    /// Tells the voices of a 16 kHz mono file apart. `maxSpeakers` is an upper limit (from the meeting's invited
    /// people), never a fixed count: FluidAudio re-clusters only when it found more voices than that
    /// (`OfflineDiarizerConfig.withSpeakers(max:)`).
    func diarize(_ url: URL, maxSpeakers: Int? = nil) async throws -> Diarization {
        try await loadDiarizer()
        guard var manager = diarizer else { return Diarization(segments: []) }
        if let maxSpeakers, maxSpeakers > 0 {
            do {
                if limitedModels == nil { limitedModels = try await OfflineDiarizerModels.load() }
                if let limitedModels {
                    let limited = OfflineDiarizerManager(config: OfflineDiarizerConfig().withSpeakers(max: maxSpeakers))
                    limited.initialize(models: limitedModels)
                    manager = limited
                }
            } catch {
                // Without the limit, as before.
                print("[diarize] limit of \(maxSpeakers) voices not applied: \(error.localizedDescription)")
            }
        }
        let result = try await manager.process(url)
        let segments = result.segments.map {
            DiarizedSegment(
                speaker: $0.speakerId,
                start: Double($0.startTimeSeconds),
                end: Double($0.endTimeSeconds)
            )
        }
        return Diarization(segments: segments, voices: result.speakerDatabase ?? [:])
    }
}
