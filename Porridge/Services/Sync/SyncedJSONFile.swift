import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A settings file that two copies of are merged: one on this device, one where the other devices read it
/// (`SettingsFileTransport`). Each entry in its newest form, deletions remembered.
protocol MergeableFile: Codable, Equatable, Sendable {
    /// The file with nothing in it.
    static var empty: Self { get }
    /// Two copies made one; the same result whichever comes first.
    static func merged(_ a: Self, _ b: Self, now: Date) -> Self
}

/// What the copy of the other devices holds right now.
enum RemoteCopy<File: Sendable>: Sendable {
    /// There is none (yet).
    case absent
    /// There is one, but it cannot be read now (not downloaded, half written, damaged): never written over, since
    /// what it holds could not be merged.
    case unreadable
    case file(File)

    var file: File? {
        if case .file(let file) = self { return file }
        return nil
    }
}

/// What the transport tells while it is watched.
enum RemoteFileEvent {
    /// The copy may have changed: read it again.
    case changed
    /// The transport has looked and there is no copy: nobody has written one yet.
    case knownAbsent
}

/// Where the copy of a settings file for the other devices is kept and how it is read and written. Today the app's
/// iCloud container (`ICloudDriveSettingsFile`). Calls of `read` and `write` come off the main thread.
protocol SettingsFileTransport: Sendable {
    /// The copy, with versions two devices wrote at the same time merged into it.
    func read<File: MergeableFile>(_ type: File.Type) -> RemoteCopy<File>
    func write<File: MergeableFile>(_ file: File)
    /// Starts telling of changes made elsewhere; the returned object keeps the watch running.
    @MainActor func watch(_ handler: @escaping @MainActor (RemoteFileEvent) -> Void) -> AnyObject
}

/// One settings file kept on this device and, with sync, through a transport for the other devices (the smart
/// filters, the note templates). Both copies are merged (`MergeableFile.merged`); a copy that is behind gets the
/// merged file. Writes go one after the other; the remote copy is read, merged and written as one step within this
/// app, so what another device wrote in the meantime is kept. The owner keeps what it shows in step through
/// `adopted`, which runs each time the file in memory is replaced.
@MainActor
final class SyncedJSONFile<File: MergeableFile> {
    /// The file in memory. The owner changes it and calls `save`.
    var file = File.empty

    let localURL: URL
    private let transport: () async -> (any SettingsFileTransport)?
    private var remote: (any SettingsFileTransport)?
    /// The transport was looked for (`remote` is nil without sync).
    private(set) var remoteResolved = false
    /// What the remote copy holds is known: it was read, or the transport said there is none. Until then nothing is
    /// added on a guess (a copy not downloaded yet would be overwritten).
    private(set) var remoteKnown = false
    private var writing: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var watch: AnyObject?
    private var adopted: (File) -> Void = { _ in }
    private var reloaded: () -> Void = {}

    /// `transport` finds where the other devices read the file (nil without sync).
    init(localURL: URL, transport: @escaping () async -> (any SettingsFileTransport)?) {
        self.localURL = localURL
        self.transport = transport
    }

    var hasRemote: Bool { remote != nil }

    /// Reads the copy here at once, then both copies in the background; `watches` follows changes made on other
    /// devices. `adopted` gets every new file in memory, `reloaded` runs after each reload.
    func start(watches: Bool, adopted: @escaping (File) -> Void, reloaded: @escaping () -> Void = {}) {
        self.adopted = adopted
        self.reloaded = reloaded
        if let local = JSONFileCoding.read(localURL, as: File.self) { adopt(local) }
        reloadTask = Task { await self.reload() }
        if watches { startWatching() }
    }

    private func adopt(_ next: File) {
        file = next
        adopted(next)
    }

    /// Reads both copies again and merges them (at launch, when the app comes to the front, when the remote copy
    /// changed). Writes back what the merge changed.
    func reload() async {
        let remote = await resolvedRemote()
        await writing?.value
        let local = localURL
        let found = await Task.detached(priority: .utility) {
            (local: JSONFileCoding.read(local, as: File.self), remote: remote?.read(File.self))
        }.value
        var merged = file
        let now = Date()
        if let copy = found.local { merged = File.merged(merged, copy, now: now) }
        if let copy = found.remote?.file { merged = File.merged(merged, copy, now: now) }
        let changedHere = merged != file
        adopt(merged)
        // A copy that is behind (or missing) gets the merged file; nothing is written while there is nothing at
        // all. A remote copy that cannot be read is not behind: it is left alone until it reads.
        let nothing = merged == File.empty && found.local == nil && found.remote?.file == nil
        let remoteBehind: Bool
        switch found.remote {
        case .absent: remoteBehind = true
        case .file(let copy): remoteBehind = copy != merged
        case .unreadable, nil: remoteBehind = false
        }
        if !nothing, changedHere || found.local != merged || remoteBehind { save() }
        if found.remote?.file != nil { remoteKnown = true }
        // Back once the copies have it, so whoever reads next finds the merged file.
        await writing?.value
        reloaded()
    }

    /// Waits until what was changed is written (tests).
    func flush() async {
        await reloadTask?.value
        await writing?.value
    }

    /// Writes the file in memory to both copies, one write after the other.
    func save() {
        let snapshot = file
        let local = localURL
        let previous = writing
        writing = Task { [weak self] in
            await previous?.value
            let remote = await self?.resolvedRemote()
            let merged = await Task.detached(priority: .utility) { () -> File in
                JSONFileCoding.write(snapshot, to: local)
                guard let remote else { return snapshot }
                // What another device wrote in the meantime is kept: read, merge, write, one writer at a time here.
                return JSONFileCoding.remoteWrites.withLock {
                    switch remote.read(File.self) {
                    case .unreadable:
                        // Not written over without its merge: the next reload or save tries again.
                        print("[settings file] \(local.lastPathComponent): the copy for the other devices cannot be read now, left alone")
                        return snapshot
                    case .absent:
                        remote.write(snapshot)
                        return snapshot
                    case .file(let there):
                        let merged = File.merged(snapshot, there, now: Date())
                        remote.write(merged)
                        if merged != snapshot { JSONFileCoding.write(merged, to: local) }
                        return merged
                    }
                }
            }.value
            guard let self else { return }
            // Only taken over when nothing changed here while it was written.
            if merged != snapshot, self.file == snapshot { self.adopt(merged) }
        }
    }

    private func resolvedRemote() async -> (any SettingsFileTransport)? {
        if !remoteResolved {
            remote = await transport()
            remoteResolved = true
        }
        return remote
    }

    // MARK: Following other devices

    private func startWatching() {
        let center = NotificationCenter.default
        #if os(iOS)
        let active = UIApplication.didBecomeActiveNotification
        #else
        let active = NSApplication.didBecomeActiveNotification
        #endif
        observers.append(center.addObserver(forName: active, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSoon() }
        })
        Task {
            guard let remote = await resolvedRemote() else { return }
            watch = remote.watch { [weak self] event in
                if event == .knownAbsent { self?.remoteKnown = true }
                self?.reloadSoon()
            }
        }
    }

    private func reloadSoon() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await reload()
        }
    }
}

/// Reading and writing the settings files: pretty-printed JSON with sorted keys and dates to the millisecond
/// (`SettingsFileDates`), as they always were.
enum JSONFileCoding {
    /// Read, merge and write of a remote copy as one step within this app.
    static let remoteWrites = NSLock()

    static func decode<File: Decodable>(_ data: Data, as type: File.Type) -> File? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = SettingsFileDates.decoding
        return try? decoder.decode(File.self, from: data)
    }

    static func encode<File: Encodable>(_ file: File) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = SettingsFileDates.encoding
        return try? encoder.encode(file)
    }

    /// The file at `url`; nil when there is none or it does not read.
    static func read<File: Decodable>(_ url: URL, as type: File.Type) -> File? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data, as: type)
    }

    /// Writes the copy on this device (atomically).
    static func write<File: Encodable>(_ file: File, to url: URL) {
        guard let data = encode(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Dates in the settings files: ISO 8601 with milliseconds, so two changes within one second still tell which came
/// last; dates without fractions read too. Written from whole milliseconds and read back to the same value, so a date
/// survives any number of round trips.
enum SettingsFileDates {
    /// The file keeps dates to the millisecond: a change in the same millisecond as the one before it is moved a
    /// millisecond on, so every copy still sees it as the later one.
    static func later(_ now: Date, than before: Date) -> Date {
        let next = millis(before) + 1
        return wholeMillis(Date(timeIntervalSince1970: Double(max(millis(now), next)) / 1000))
    }

    /// Milliseconds since 1970, as the file keeps them.
    static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// The date as the file keeps it (whole milliseconds): what is in memory then equals what is read back, so a
    /// reload finds nothing changed and writes nothing.
    static func wholeMillis(_ date: Date) -> Date {
        Date(timeIntervalSince1970: Double(millis(date)) / 1000)
    }

    static let encoding = JSONEncoder.DateEncodingStrategy.custom { date, encoder in
        var container = encoder.singleValueContainer()
        try container.encode(text(date))
    }

    static let decoding = JSONDecoder.DateDecodingStrategy.custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let date = date(from: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        return date
    }

    /// "2026-11-22T14:03:07.123Z".
    static func text(_ date: Date) -> String {
        let ms = millis(date)
        var seconds = ms / 1000
        var fraction = ms % 1000
        if fraction < 0 { seconds -= 1; fraction += 1000 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let whole = formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
        return String(whole.dropLast()) + String(format: ".%03dZ", Int(fraction))
    }

    /// ISO 8601 with or without a fraction (only its milliseconds count); always a whole-millisecond date.
    static func date(from text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let dot = text.firstIndex(of: ".") else { return formatter.date(from: text).map(wholeMillis) }
        let rest = text[text.index(after: dot)...]
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let zone = rest.dropFirst(digits.count)
        guard let base = formatter.date(from: String(text[..<dot]) + zone) else { return nil }
        let ms = Int64(String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
        return Date(timeIntervalSince1970: Double(millis(base) + ms) / 1000)
    }
}
