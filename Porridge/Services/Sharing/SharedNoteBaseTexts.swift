import Foundation

/// The texts of the zone's versions (`SharedNoteBase.plainText`) of the entries of the shared bowls that have no
/// subtasks, kept on this device only, so that two changes of different lines or paragraphs are merged line by line
/// (`SharedNoteMerge.mergeText`) and not only the later one kept. One small file per entry, one folder per bowl
/// (`SharedBowlTexts/<bowl>/<entry>.txt` next to `SharedBowls.json`, not synced): `SharedBowls.json` is written whole
/// at every save and stays small. A file is written only when the text of the entry's version changes, goes when the
/// entry leaves the zone, and its folder when the bowl is no longer shared here. A file counts only for the version
/// whose text hash it has (`SharedNoteBase.textHash`); without one (written by an earlier build, deleted) the text
/// goes to the later change whole, as before.
@MainActor
final class SharedNoteBaseTexts {
    /// Longer texts are not kept: they go to the later change whole, as before.
    static let limit = 200_000

    let directory: URL
    /// The files there are, by bowl and entry, with the text hash each was written with (nil: written in an earlier
    /// run, not read). Nil until the folder was first looked at.
    private var known: [UUID: [String: String?]]?

    init(directory: URL) {
        self.directory = directory
    }

    private func folder(_ bowlID: UUID) -> URL {
        directory.appendingPathComponent(bowlID.uuidString, isDirectory: true)
    }

    private func file(_ bowlID: UUID, _ noteID: String) -> URL {
        folder(bowlID).appendingPathComponent(noteID).appendingPathExtension("txt")
    }

    /// The text kept for the entry's version `base`, when there is one with its hash.
    func text(bowlID: UUID, noteID: String, base: SharedNoteBase) -> String? {
        guard let hash = base.textHash, let data = try? Data(contentsOf: file(bowlID, noteID)),
              let text = String(data: data, encoding: .utf8), SharedNoteBase.textHash(of: text) == hash else { return nil }
        return text
    }

    /// Brings the files in line with the bases of `bowls`: writes the texts of new versions, deletes those of entries
    /// no longer in the zone (or kept another way now) and the folders of bowls no longer shared here.
    func update(_ bowls: [SharedBowlInfo]) {
        let fileManager = FileManager.default
        var known = known ?? found()
        let shared = Set(bowls.map(\.bowlID))
        for bowlID in known.keys where !shared.contains(bowlID) {
            try? fileManager.removeItem(at: folder(bowlID))
            known[bowlID] = nil
        }
        for info in bowls {
            var files = known[info.bowlID] ?? [:]
            let bases = info.noteBases ?? [:]
            for (noteID, written) in files {
                guard let base = bases[noteID] else {
                    try? fileManager.removeItem(at: file(info.bowlID, noteID))
                    files[noteID] = nil
                    continue
                }
                // Another version whose text is not kept apart (with subtasks, too long, empty): the file goes.
                if base.plainText == nil, let written, written != base.textHash {
                    try? fileManager.removeItem(at: file(info.bowlID, noteID))
                    files[noteID] = nil
                }
            }
            for (noteID, base) in bases {
                guard let text = base.plainText, let hash = base.textHash, files[noteID] != .some(hash) else { continue }
                try? fileManager.createDirectory(at: folder(info.bowlID), withIntermediateDirectories: true)
                if (try? Data(text.utf8).write(to: file(info.bowlID, noteID), options: .atomic)) != nil { files[noteID] = .some(hash) }
            }
            if files.isEmpty, known[info.bowlID] != nil { try? fileManager.removeItem(at: folder(info.bowlID)) }
            known[info.bowlID] = files.isEmpty ? nil : files
        }
        self.known = known
    }

    /// The files there are, looked for once per run.
    private func found() -> [UUID: [String: String?]] {
        let fileManager = FileManager.default
        var result: [UUID: [String: String?]] = [:]
        for folder in (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            guard let bowlID = UUID(uuidString: folder.lastPathComponent) else { continue }
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            var files: [String: String?] = [:]
            for name in names where name.hasSuffix(".txt") { files[String(name.dropLast(4))] = .some(nil) }
            result[bowlID] = files.isEmpty ? [:] : files
        }
        return result
    }
}
