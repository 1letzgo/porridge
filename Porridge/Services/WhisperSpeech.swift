import AVFoundation
import Foundation
import WhisperKit

/// Whisper (large v3 turbo, 626 MB) on the device with WhisperKit: recordings, the live transcript and dictation, like
/// Parakeet. The model is downloaded only for someone who chose it or tapped Download, and is in memory once, however
/// many recordings and live recognizers use it.
actor WhisperSpeech {
    static let shared = WhisperSpeech()

    /// What exactly is downloaded: one variant and the tokenizer, each from a fixed commit.
    private static let variant = "openai_whisper-large-v3-v20240930_626MB"
    private static let modelRepo = HubApiWrapper.Repo(id: "argmaxinc/whisperkit-coreml")
    private static let modelRevision = "0f63a7800b00dd0226abd051b906c246e1907482"
    private static let tokenizerRepo = HubApiWrapper.Repo(id: "openai/whisper-large-v3")
    private static let tokenizerRevision = "06f233fe06e710322aca913c1bc4249a0d71fce1"

    /// Whether this device can run it (WhisperKit's list by device, built in; nothing is asked on the net).
    static let isSupported = WhisperKit.recommendedModels().supported.contains(variant)

    /// Application Support, never a folder that syncs; left out of device backups like the other models.
    static let defaultDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Models/Whisper", isDirectory: true)

    static var isInstalled: Bool {
        // A test run leaves the owner's models alone (`DataLocation.keepsOffModels`).
        if DataLocation.keepsOffModels { return false }
        return isInstalled(in: defaultDirectory)
    }

    private struct Loaded: @unchecked Sendable {
        let kit: WhisperKit
        let tokenizer: any WhisperTokenizer

        /// A run of its own (its timings and progress are not shared), so several can go on at the same time.
        func run(_ samples: [Float], options: DecodingOptions) async throws -> TranscriptionResult {
            let task = TranscribeTask(
                currentTimings: TranscriptionTimings(), progress: Progress(), audioProcessor: kit.audioProcessor,
                audioEncoder: kit.audioEncoder, featureExtractor: kit.featureExtractor, segmentSeeker: kit.segmentSeeker,
                textDecoder: kit.textDecoder, tokenizer: tokenizer
            )
            // WhisperKit starts no window in the last second of the sound: a second of silence at the end keeps all of it.
            return try await task.run(audioArray: samples + [Float](repeating: 0, count: WhisperKit.sampleRate), decodeOptions: options)
        }
    }

    private let directory: URL
    private var loading: Task<Loaded, Error>?

    init(directory: URL = WhisperSpeech.defaultDirectory) {
        self.directory = directory
    }

    // MARK: - Model

    private static func modelFolder(in directory: URL) -> URL {
        directory.appendingPathComponent("models/\(modelRepo.id)/\(variant)", isDirectory: true)
    }

    /// Written last, so an interrupted download does not count.
    private static func marker(in directory: URL) -> URL {
        directory.appendingPathComponent("complete")
    }

    static func isInstalled(in directory: URL) -> Bool {
        let files = [marker(in: directory)] + ["AudioEncoder", "TextDecoder", "MelSpectrogram"].map {
            modelFolder(in: directory).appendingPathComponent("\($0).mlmodelc/weights/weight.bin")
        }
        return files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Downloads (if needed) and loads the model. `progress`: the download, 0 to 1.
    func load(progress: (@Sendable (Double) -> Void)? = nil) async throws {
        _ = try await loaded(progress: progress)
    }

    private func loaded(progress: (@Sendable (Double) -> Void)? = nil) async throws -> Loaded {
        if let loading { return try await loading.value }
        let directory = directory
        // Never from or into the owner's folder in a test run (`DataLocation.keepsOffModels`).
        if DataLocation.keepsOffModels, directory == Self.defaultDirectory { throw TestRunRefusal() }
        let task = Task<Loaded, Error> {
            if !Self.isInstalled(in: directory) { try await Self.download(to: directory, progress: progress) }
            try Task.checkCancellation()
            let kit = try await WhisperKit(WhisperKitConfig(
                modelFolder: Self.modelFolder(in: directory).path, tokenizerFolder: directory,
                verbose: false, logLevel: .none, prewarm: true, load: true, download: false
            ))
            guard let tokenizer = kit.tokenizer else { throw WhisperError.tokenizerUnavailable() }
            return Loaded(kit: kit, tokenizer: tokenizer)
        }
        loading = task
        do {
            return try await task.value
        } catch {
            if loading == task { loading = nil }
            throw error
        }
    }

    private static func download(to directory: URL, progress: (@Sendable (Double) -> Void)?) async throws {
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)

        // An empty token: none from the environment is sent.
        let hub = HubApiWrapper(downloadBase: directory, hfToken: "", endpoint: "https://huggingface.co")
        // The two big files first, one by one, so the progress follows the bytes; then the small rest.
        let parts: [(repo: HubApiWrapper.Repo, revision: String, files: [String], share: Double)] = [
            (modelRepo, modelRevision, ["\(variant)/AudioEncoder.mlmodelc/weights/*"], 0.67),
            (modelRepo, modelRevision, ["\(variant)/TextDecoder.mlmodelc/weights/*"], 0.32),
            (modelRepo, modelRevision, ["\(variant)/*"], 0.005),
            (tokenizerRepo, tokenizerRevision, ["tokenizer.json", "tokenizer_config.json", "config.json"], 0.005),
        ]
        var done = 0.0
        for part in parts {
            let before = done
            _ = try await hub.snapshot(from: part.repo, revision: part.revision, matching: part.files) {
                progress?(before + part.share * $0.fractionCompleted)
            }
            try Task.checkCancellation()
            done += part.share
        }
        try Data(modelRevision.utf8).write(to: marker(in: directory))
        guard isInstalled(in: directory) else { throw URLError(.cannotDecodeContentData) }
        progress?(1)
    }

    /// Stops a running download and deletes the files.
    func delete() async {
        if DataLocation.keepsOffModels, directory == Self.defaultDirectory { return }
        let running = loading
        running?.cancel()
        // It may still be writing.
        _ = await running?.result
        if loading == running { loading = nil }
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Recordings

    /// Transcribes a 16 kHz mono file. `language`: a code such as "de"; nil detects it, for every 30 seconds anew.
    /// Only where there is sound (`WhisperRegions`): in silence Whisper makes up words. A long file is read in parts.
    func transcribe(_ url: URL, language: String?) async throws -> TranscriptionOutput {
        let model = try await loaded()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        var options = DecodingOptions(language: language, detectLanguage: language == nil, skipSpecialTokens: true, wordTimestamps: true)
        options.chunkingStrategy = ChunkingStrategy.none
        var words: [Word] = []
        var parts: [String] = []
        for region in WhisperRegions.regions(levels: try Self.levels(of: file)) {
            try Task.checkCancellation()
            let samples = try Self.read(file, from: region.lowerBound * WhisperRegions.frame, count: region.count * WhisperRegions.frame)
            guard !samples.isEmpty else { continue }
            let result = try await model.run(samples, options: options)
            let offset = Double(region.lowerBound) / 10
            let end = offset + Double(samples.count) / Double(WhisperKit.sampleRate)
            let spaced = !WhisperWords.unspaced.contains(result.language)
            // A segment that starts in the second of silence added at the end is made up ("Thank you.").
            for segment in result.segments where offset + Double(segment.start) < end - 0.05 {
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                parts.append(text)
                words += WhisperWords.words(
                    text: text, start: Double(segment.start), end: Double(segment.end),
                    timings: (segment.words ?? []).map { Word(text: $0.word, start: Double($0.start), end: Double($0.end)) },
                    spaced: spaced
                ).map { Word(text: $0.text, start: min(offset + $0.start, end), end: min(offset + $0.end, end)) }
            }
        }
        return TranscriptionOutput(text: parts.joined(separator: " "), words: words)
    }

    /// RMS of every 100 ms, read in pieces.
    private static func levels(of file: AVAudioFile) throws -> [Float] {
        var levels: [Float] = []
        var position = 0
        while position < Int(file.length) {
            let samples = try read(file, from: position, count: 600 * WhisperRegions.frame)
            guard !samples.isEmpty else { break }
            position += samples.count
            // The last frame may be short.
            let padding = (WhisperRegions.frame - samples.count % WhisperRegions.frame) % WhisperRegions.frame
            levels += RollingRecognizer.frameLevels(samples + [Float](repeating: 0, count: padding))
        }
        return levels
    }

    private static func read(_ file: AVAudioFile, from start: Int, count: Int) throws -> [Float] {
        let count = min(count, Int(file.length) - start)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else { return [] }
        file.framePosition = AVAudioFramePosition(start)
        var samples: [Float] = []
        samples.reserveCapacity(count)
        while samples.count < count {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(count - samples.count))
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        return samples
    }

    // MARK: - Live

    /// One recognizer's decoding for the live transcript (`RollingRecognizer`).
    func live(language: String?) async throws -> RollingRecognizer.Decode {
        let model = try await loaded()
        let memory = LiveLanguage(fixed: language)
        return { samples in
            let known = await memory.language(for: samples.count)
            // A single second try: a piece is decoded again and again while it grows. With time marks, as for a
            // recording: without them noise came out as "you" in the test on the Mac.
            let options = DecodingOptions(
                language: known, temperatureFallbackCount: 1, detectLanguage: known == nil, skipSpecialTokens: true)
            do {
                let result = try await model.run(samples, options: options)
                let text = result.segments.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                // Only punctuation is no speech.
                guard text.contains(where: \.isLetter) || text.contains(where: \.isNumber) else { return "" }
                if known == nil { await memory.heard(result.language) }
                return text
            } catch {
                print("[live] whisper decode failed: \(error)")
                return nil
            }
        }
    }

    /// "Automatic": a few seconds are too short to tell the language, they take the one heard last.
    private actor LiveLanguage {
        private let fixed: String?
        private var last: String?

        init(fixed: String?) { self.fixed = fixed }

        func language(for samples: Int) -> String? {
            fixed ?? (samples < 5 * WhisperKit.sampleRate ? last : nil)
        }

        func heard(_ language: String) { last = language }
    }
}

/// Which parts of a recording Whisper gets (pure, see tests). Positions are 100 ms frames.
enum WhisperRegions {
    /// Samples per frame at 16 kHz.
    static let frame = 1_600
    /// Read and decoded at once at most: 5 minutes.
    static let longest = 3_000
    /// A pause up to this long stays in: 3 s.
    static let pause = 30
    /// Nothing in the file is louder than this (about -70 dBFS): it is silent.
    static let floor: Float = 0.0003

    static func regions(levels: [Float]) -> [Range<Int>] {
        guard let loudest = levels.max(), loudest >= floor else { return [] }
        // A quiet recording has quiet speech: silence is then lower than the live transcript's.
        let threshold = min(RollingRecognizer.silenceLevel, loudest / 30)
        var found: [(range: Range<Int>, loud: Int)] = []
        for index in levels.indices where levels[index] >= threshold {
            let start = max(0, index - 3), end = min(levels.count, index + 6)
            if let last = found.last, start <= last.range.upperBound + pause {
                found[found.count - 1] = (last.range.lowerBound..<end, last.loud + 1)
            } else {
                found.append((start..<end, 1))
            }
        }
        // A single loud frame is a click, not a word.
        return found.filter { $0.loud > 1 }.flatMap { split($0.range, levels: levels) }
    }

    /// Cuts a long part at the quietest frame of the last 10 s before the limit.
    private static func split(_ range: Range<Int>, levels: [Float]) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        while range.upperBound - start > longest {
            let limit = start + longest
            let cut = (limit - 100..<limit).min { levels[$0] < levels[$1] } ?? limit
            parts.append(start..<cut)
            start = cut
        }
        parts.append(start..<range.upperBound)
        return parts
    }
}

/// Whisper's word pieces as the app's words (pure, see tests).
enum WhisperWords {
    /// Languages written without spaces: every piece is a word of its own.
    static let unspaced: Set<String> = ["zh", "ja", "th", "lo", "my", "yue"]

    /// A piece without a space before it belongs to the word before ("E", "-Mail"). A segment without timings spreads
    /// its time over its words by their length.
    static func words(text: String, start: Double, end: Double, timings: [Word], spaced: Bool) -> [Word] {
        var words: [Word] = []
        for piece in timings {
            let trimmed = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if spaced, let last = words.last, piece.text.first?.isWhitespace == false {
                words[words.count - 1] = Word(text: last.text + trimmed, start: last.start, end: max(last.end, piece.end))
            } else {
                words.append(Word(text: trimmed, start: piece.start, end: piece.end))
            }
        }
        if !words.isEmpty { return words }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let total = Double(tokens.reduce(0) { $0 + $1.count })
        var cursor = start
        return tokens.map { token in
            let share = total > 0 ? max(0, end - start) * Double(token.count) / total : 0
            defer { cursor += share }
            return Word(text: token, start: cursor, end: cursor + share)
        }
    }
}
