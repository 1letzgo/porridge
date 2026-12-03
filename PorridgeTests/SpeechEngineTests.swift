import XCTest
@testable import Porridge

/// The choice of the speech model (Apple, Parakeet, Whisper), and what Whisper needs around it: which sound it gets,
/// its words, and a live transcript that lags behind instead of piling up sound.
final class SpeechEngineTests: XCTestCase {
    // MARK: Choice

    func testEnginesOffered() {
        XCTAssertEqual(SpeechEngine.available(apple: true, whisper: true), [.apple, .parakeet, .whisper])
        XCTAssertEqual(SpeechEngine.available(apple: false, whisper: true), [.parakeet, .whisper])
        XCTAssertEqual(SpeechEngine.available(apple: true, whisper: false), [.apple, .parakeet])
    }

    /// The stored values never change: older versions and the other language read them.
    func testStoredValues() {
        XCTAssertEqual(SpeechEngine.allCases.map(\.rawValue), ["parakeet", "apple", "whisper"])
    }

    func testUnknownOrUnsupportedValueIsParakeet() {
        let all = SpeechEngine.allCases
        XCTAssertEqual(SpeechEngine.resolve("whisper", available: all), .whisper)
        XCTAssertEqual(SpeechEngine.resolve("apple", available: all), .apple)
        XCTAssertEqual(SpeechEngine.resolve("something new", available: all), .parakeet)
        XCTAssertEqual(SpeechEngine.resolve(nil, available: all), .parakeet)
        XCTAssertEqual(SpeechEngine.resolve("whisper", available: [.apple, .parakeet]), .parakeet)
        XCTAssertEqual(SpeechEngine.resolve("apple", available: [.parakeet, .whisper]), .parakeet)
    }

    /// One setting for the transcript, the live transcript and dictation, and never Whisper without being chosen.
    func testChosenEngineIsTheOnlyOne() {
        let defaults = UserDefaults.standard
        let before = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier!)?[AppSettings.speechEngineKey]
        defer { defaults.set(before, forKey: AppSettings.speechEngineKey) }
        for engine in SpeechEngine.available {
            defaults.set(engine.rawValue, forKey: AppSettings.speechEngineKey)
            XCTAssertEqual(AppSettings.speechEngine, engine)
        }
        defaults.removeObject(forKey: AppSettings.speechEngineKey)
        AppSettings.registerDefaults()
        XCTAssertEqual(AppSettings.speechEngine, AppleSpeech.isSupported ? .apple : .parakeet)
    }

    /// At launch only what is on the device, and only the chosen one: another model there does not count.
    func testPreloadsOnlyWhatNeedsNoDownload() {
        XCTAssertFalse(SpeechEngine.preloads(.whisper) { $0 == .parakeet })
        XCTAssertFalse(SpeechEngine.preloads(.parakeet) { $0 == .whisper })
        XCTAssertTrue(SpeechEngine.preloads(.whisper) { $0 == .whisper })
        XCTAssertTrue(SpeechEngine.preloads(.apple) { _ in false })
    }

    func testModelFolder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertFalse(WhisperSpeech.isInstalled(in: directory))
        XCTAssertTrue(WhisperSpeech.defaultDirectory.path.contains("Application Support"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "asking creates and downloads nothing")
    }

    // MARK: Whisper's sound

    func testSilenceIsNotTranscribed() {
        XCTAssertEqual(WhisperRegions.regions(levels: []), [])
        XCTAssertEqual(WhisperRegions.regions(levels: [Float](repeating: 0.0001, count: 600)), [])
        var click = [Float](repeating: 0, count: 600)
        click[300] = 0.5
        XCTAssertEqual(WhisperRegions.regions(levels: click), [])
    }

    func testLongPausesAreLeftOut() {
        let speech = [Float](repeating: 0.1, count: 50)
        let short = speech + [Float](repeating: 0, count: 20) + speech
        XCTAssertEqual(WhisperRegions.regions(levels: short), [0..<120])
        let long = speech + [Float](repeating: 0, count: 200) + speech
        XCTAssertEqual(WhisperRegions.regions(levels: long), [0..<55, 247..<300])
    }

    func testQuietRecordingKeepsItsSpeech() {
        XCTAssertEqual(WhisperRegions.regions(levels: [Float](repeating: 0.001, count: 100)), [0..<100])
    }

    func testLongSpeechIsCutAtAQuietPlaceWithoutGaps() {
        var levels = [Float](repeating: 0.1, count: 7_000)
        levels[2_950] = 0.01
        let regions = WhisperRegions.regions(levels: levels)
        XCTAssertEqual(regions.first, 0..<2_950)
        XCTAssertEqual(regions.last?.upperBound, 7_000)
        XCTAssertTrue(regions.allSatisfy { $0.count <= WhisperRegions.longest })
        XCTAssertTrue(zip(regions, regions.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
    }

    // MARK: Whisper's words

    func testPiecesWithoutASpaceJoinTheWordBefore() {
        let pieces = [Word(text: " E", start: 0, end: 0.2), Word(text: "-Mail", start: 0.2, end: 0.5), Word(text: " da.", start: 0.6, end: 0.9)]
        let words = WhisperWords.words(text: "E-Mail da.", start: 0, end: 1, timings: pieces, spaced: true)
        XCTAssertEqual(words.map(\.text), ["E-Mail", "da."])
        XCTAssertEqual(words.first?.end, 0.5)
        XCTAssertEqual(WhisperWords.words(text: "", start: 0, end: 1, timings: pieces, spaced: false).count, 3)
    }

    func testSegmentWithoutTimingsSpreadsItsTime() {
        let words = WhisperWords.words(text: "ab cd", start: 2, end: 4, timings: [], spaced: true)
        XCTAssertEqual(words.map(\.start), [2, 3])
        XCTAssertEqual(words.last?.end, 4)
    }

    // MARK: Live

    private actor Heard {
        var lengths: [Int] = []
        func add(_ count: Int) { lengths.append(count) }
    }

    private func tone(_ seconds: Int) -> [Float] {
        (0..<seconds * 16_000).map { 0.2 * sin(Float($0) * 0.1) }
    }

    /// Behind by a minute: all of it is decoded, in pieces the model can take.
    func testWaitingSoundIsDecodedInPieces() async {
        let heard = Heard()
        let recognizer = RollingRecognizer(decode: { await heard.add($0.count); return "x" }, onPiece: { _, _, _, _ in })
        await recognizer.append(tone(60))
        let text = await recognizer.finish()
        let lengths = await heard.lengths
        XCTAssertEqual(lengths.reduce(0, +), 60 * 16_000)
        XCTAssertTrue(lengths.allSatisfy { $0 <= 25 * 16_000 })
        XCTAssertFalse(text.contains("not transcribed"))
    }

    /// Too far behind: the old part goes with a mark, the waiting sound stays bounded.
    func testWaitingSoundIsBounded() async {
        let heard = Heard()
        let recognizer = RollingRecognizer(decode: { await heard.add($0.count); return "x" }, onPiece: { _, _, _, _ in })
        for _ in 0..<13 { await recognizer.append(tone(10)) }
        let text = await recognizer.finish()
        let total = await heard.lengths.reduce(0, +)
        XCTAssertLessThanOrEqual(total, 120 * 16_000)
        XCTAssertTrue(text.contains("not transcribed live"))
    }
}
