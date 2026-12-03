import Foundation
import HuggingFace
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

enum LocalLLMError: LocalizedError {
    case invalidModelID(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidModelID(let id): String(localized: "Invalid model id: \(id)")
        case .emptyResponse: String(localized: "The on-device model returned no text.")
        }
    }
}

/// On-device language models that can write the summary. Each one is downloaded on its own.
enum LocalModel: String, CaseIterable, Identifiable {
    case qwen3
    case qwen3Small
    case qwen35
    case nemotronBolt
    /// Built into the system: not downloaded, see `AppleLLM`.
    case apple

    var id: String { rawValue }

    /// The models with files of their own.
    static var downloadable: [LocalModel] { allCases.filter { $0 != .apple } }

    var displayName: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .qwen3: "Qwen3 4B"
        case .qwen3Small: "Qwen3 1.7B"
        case .qwen35: "Qwen3.5 4B"
        case .nemotronBolt: "Nemotron 3.5 Bolt-E4B"
        }
    }

    var repoID: String {
        switch self {
        case .apple: ""
        case .qwen3: "mlx-community/Qwen3-4B-Instruct-2507-4bit"
        case .qwen3Small: "mlx-community/Qwen3-1.7B-4bit"
        case .qwen35: "mlx-community/Qwen3.5-4B-MLX-4bit"
        case .nemotronBolt: "lmstudio-community/NVIDIA-Nemotron-3.5-Bolt-E4B-MLX-4bit"
        }
    }

    var sizeText: String {
        switch self {
        case .apple: String(localized: "built into the system")
        case .qwen3: String(localized: "approx. 2.3 GB")
        case .qwen3Small: String(localized: "approx. 1 GB")
        case .qwen35: String(localized: "approx. 3.1 GB")
        case .nemotronBolt: String(localized: "approx. 4.2 GB")
        }
    }

    /// The model used for summaries.
    static var selected: LocalModel {
        LocalModel(rawValue: UserDefaults.standard.string(forKey: AppSettings.localModelKey) ?? "") ?? recommended
    }

    /// The model that suits this much memory.
    static func recommended(memoryGB: Double) -> LocalModel {
        if memoryGB >= 11 { return .nemotronBolt }
        return memoryGB >= 7.5 ? .qwen3 : .qwen3Small
    }

    static var recommended: LocalModel {
        recommended(memoryGB: Double(ProcessInfo.processInfo.physicalMemory) / 1e9)
    }

    /// Without a stored choice: a model that is already here keeps working, otherwise the one that suits the device.
    static var defaultChoice: LocalModel {
        if recommended.isInstalled { return recommended }
        return downloadable.first(where: \.isInstalled) ?? recommended
    }

    /// Size of the finished download; a smaller folder means the download was interrupted.
    var expectedBytes: Int64 {
        switch self {
        case .apple: 0
        case .qwen3: 2_280_000_000
        case .qwen3Small: 984_000_000
        case .qwen35: 3_060_000_000
        case .nemotronBolt: 4_231_000_000
        }
    }

    /// Whether the model's files are completely on the device (checked on disk, not remembered).
    var isInstalled: Bool {
        if self == .apple { return AppleLLM.availability == .available }
        return LocalLLM.downloadedBytes(self) >= expectedBytes * 95 / 100
    }
}

/// Small on-device language model for meeting summaries, run with MLX.
/// A model is downloaded once from Hugging Face and loaded into memory only while summarizing.
actor LocalLLM {
    static let shared = LocalLLM()

    private var container: ModelContainer?
    private var loadedModel: LocalModel?
    private var loading: Task<ModelContainer, Error>?
    private var loadingModel: LocalModel?
    /// Answers being written with `container` right now. The actor lets other calls in while one waits for its
    /// answer, so another model must not take the place before these are done: both would be in memory at once.
    private var generations = 0
    /// Calls waiting for `generations` to reach zero, to put another model in memory.
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    /// `unload()` was asked for during an answer: it happens once the last one is done.
    private var unloadWhenIdle = false

    /// Every model keeps its files in its own folder in Application Support, left out of device backups.
    private static func directory(for model: LocalModel) -> URL {
        migrateLegacyFilesIfNeeded()
        var directory = root.appendingPathComponent(model.rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return directory
    }

    private static var root: URL {
        // A test run's models are its own, in the test folder (`DataLocation.keepsOffModels`).
        let base = DataLocation.keepsOffModels
            ? DataLocation.applicationSupport : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Models/LLM", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Bytes of finished downloads in a model's folder. Partial downloads (`.incomplete`) don't count.
    static func downloadedBytes(_ model: LocalModel) -> Int64 {
        let directory = directory(for: model)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files where url.pathComponents.contains("blobs") && url.pathExtension != "incomplete" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    /// Before there were two models, the first one's files lay directly in the folder.
    private static func migrateLegacyFilesIfNeeded() {
        let defaults = UserDefaults.standard
        guard !DataLocation.keepsOffModels, defaults.bool(forKey: "localLLMInstalled") else { return }
        defaults.removeObject(forKey: "localLLMInstalled")
        let target = root.appendingPathComponent(LocalModel.qwen3.rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let reserved = Set(LocalModel.allCases.map(\.rawValue))
        for item in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where !reserved.contains(item) {
            try? FileManager.default.moveItem(at: root.appendingPathComponent(item), to: target.appendingPathComponent(item))
        }
    }

    /// Downloads the model if needed and loads it. `progress` reports the download (0...1).
    func prepare(_ model: LocalModel, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        _ = try await load(model, progress: progress)
    }

    private func load(_ model: LocalModel, progress: (@Sendable (Double) -> Void)?) async throws -> ModelContainer {
        if let container, loadedModel == model { return container }
        if let loading, loadingModel == model { return try await loading.value }
        if let loading {
            // Another model is on its way into memory: two at once are more than a phone has. Wait for it, then
            // look again (it is unloaded below).
            _ = try? await loading.value
            return try await load(model, progress: progress)
        }
        // Only one model at a time in memory. The one there may still be writing an answer (with its own reference
        // to it, so unloading would not free it): wait for that, then look again, since anything may have changed.
        if loadedModel != model, generations > 0 {
            await withCheckedContinuation { idleWaiters.append($0) }
            return try await load(model, progress: progress)
        }
        if loadedModel != model { unload() }

        let task = Task<ModelContainer, Error> {
            // Keep MLX's buffer cache small; the weights themselves take most of the memory.
            Memory.cacheLimit = 32 * 1024 * 1024
            let started = Date()
            let hub = HubClient(cache: HubCache(cacheDirectory: Self.directory(for: model)))
            let container = try await loadModelContainer(
                from: HubBridge(upstream: hub),
                using: TransformersTokenizerLoader(),
                configuration: ModelConfiguration(id: model.repoID),
                progressHandler: { progress?($0.fractionCompleted) }
            )
            print("[llm] \(model.rawValue) loaded in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            return container
        }
        loading = task
        loadingModel = model
        do {
            let container = try await task.value
            self.container = container
            loadedModel = model
            loading = nil
            loadingModel = nil
            Task { @MainActor in ModelManager.shared.llmDidLoad(model) }
            return container
        } catch {
            loading = nil
            loadingModel = nil
            throw error
        }
    }

    /// One answer to a system + user message pair, without any history.
    func generate(model: LocalModel, system: String, user: String, maxTokens: Int) async throws -> String {
        if model == .apple {
            return try await ForegroundWork.retrying { try await AppleLLM.generate(system: system, user: user, maxTokens: maxTokens) }
        }
        // A failing GPU (memory, app in the background) is reported as an error instead of ending the app.
        let answer: String
        do {
            answer = try await ForegroundWork.retrying {
                let container = try await load(model, progress: nil)
                // From here until the answer is done, no other model takes this one's place (see `load`).
                beginGeneration()
                defer { endGeneration() }
                let session = ChatSession(
                    container,
                    instructions: system,
                    generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: 0.3, topP: 0.9),
                    // Qwen3.5 thinks out loud by default; a summary needs only the answer. Nemotron reads the same switch.
                    additionalContext: ["enable_thinking": false]
                )
                return try await withError { try await session.respond(to: user) }
            }
        } catch {
            Self.logFailure("\(error.localizedDescription) (prompt \(user.count) characters)")
            throw error
        }
        let text = Self.withoutThinking(answer)
        guard !text.isEmpty else { throw LocalLLMError.emptyResponse }
        return text
    }

    private func beginGeneration() {
        generations += 1
    }

    private func endGeneration() {
        generations = max(0, generations - 1)
        guard generations == 0 else { return }
        if unloadWhenIdle { unload() }
        let waiters = idleWaiters
        idleWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Whether this model is in memory right now.
    func isLoaded(_ model: LocalModel) -> Bool {
        container != nil && loadedModel == model
    }

    /// The failures of the models, the newest last, in `Library/Caches/porridge-llm-errors.txt` (the same name in
    /// the user's Caches for a Mac build without sandbox; a test run's in its test folder, `DataLocation.logFolder`).
    /// The system may delete it; nothing in the app reads it.
    private static func logFailure(_ message: String) {
        print("[llm] failed: \(message)")
        guard let caches = DataLocation.logFolder else { return }
        let url = caches.appendingPathComponent("porridge-llm-errors.txt")
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        try? failureLog((try? Data(contentsOf: url)) ?? Data(), adding: line).write(to: url, options: .atomic)
    }

    /// The log with the line added, cut to its last `limit` bytes; a line cut in the middle goes as a whole.
    static func failureLog(_ old: Data, adding line: String, limit: Int = 64_000) -> Data {
        let all = old + Data(line.utf8)
        guard all.count > limit else { return all }
        let newline = UInt8(ascii: "\n")
        return Data(all.suffix(limit + 1).drop { $0 != newline }.dropFirst())
    }

    /// Removes a `<think>…</think>` block (Gemma's kind: `<|channel>…<channel|>`) in case a model writes one anyway.
    static func withoutThinking(_ text: String) -> String {
        var result = text
        for (open, close) in [("<think>", "</think>"), ("<|channel>", "<channel|>")] {
            while let start = result.range(of: open) {
                if let end = result.range(of: close, range: start.upperBound..<result.endIndex) {
                    result.removeSubrange(start.lowerBound..<end.upperBound)
                } else {
                    result.removeSubrange(start.lowerBound..<result.endIndex)
                }
            }
            result = result.replacingOccurrences(of: close, with: "")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Frees the memory the model uses.
    /// While an answer is being written, the model is freed once it is done: clearing the cache under a running
    /// generation ends the app, and the answer's own reference would keep the weights in memory anyway.
    func unload() {
        // Nothing loaded: nothing to free (and the simulator has no Metal device to ask).
        guard container != nil || loadedModel != nil || loading != nil else { return }
        guard generations == 0 else {
            unloadWhenIdle = true
            return
        }
        unloadWhenIdle = false
        container = nil
        loadedModel = nil
        Memory.clearCache()
    }

    /// Deletes the downloaded files of a model.
    func delete(_ model: LocalModel) {
        if DataLocation.keepsOffModels { return }
        if loadedModel == model || loadingModel == model {
            loading?.cancel()
            loading = nil
            loadingModel = nil
            unload()
        }
        try? FileManager.default.removeItem(at: Self.directory(for: model))
    }
}

// MARK: - Hugging Face glue (written out instead of using the package's macros, so plain xcodebuild works)

private struct HubBridge: MLXLMCommon.Downloader {
    let upstream: HubClient

    func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        guard let repoID = HuggingFace.Repo.ID(rawValue: id) else {
            throw LocalLLMError.invalidModelID(id)
        }
        // A model that is here starts without asking the network; only what is missing goes on to the download.
        if let local = try? await upstream.downloadSnapshot(
            of: repoID, revision: revision ?? "main", matching: patterns, localFilesOnly: true
        ) {
            return local
        }
        // A test run never downloads (`DataLocation.keepsOffModels`).
        if DataLocation.keepsOffModels { throw TestRunRefusal() }
        return try await upstream.downloadSnapshot(
            of: repoID,
            revision: revision ?? "main",
            matching: patterns,
            progressHandler: { @MainActor progress in
                progressHandler(progress)
            }
        )
    }
}

private struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(
                messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
