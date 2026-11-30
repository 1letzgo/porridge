import Foundation
import Observation

/// The note templates of this person, kept as one JSON file, not in the database (no new fields in the synced
/// store). Built like `SmartFilterStore`, on the same `SyncedJSONFile`:
///
/// A copy is always on this device (Application Support/Porridge/note-templates.json). With iCloud sync the same
/// file is also in the app's iCloud container (`Settings/note-templates.json`, `ICloudDriveSettingsFile`), and iCloud
/// brings it to the other devices. Both copies are merged by template (`NoteTemplateFile.merged`): the newer change
/// wins, a deletion is remembered. Without iCloud only the copy here is used.
///
/// Someone with no templates at all (none here, none in iCloud, none ever deleted) gets the two examples once
/// (`NoteTemplates.examples`).
@MainActor
@Observable
final class NoteTemplateStore {
    static let shared = NoteTemplateStore(
        localURL: DataLocation.applicationSupport.appendingPathComponent("Porridge", isDirectory: true).appendingPathComponent(fileName),
        transport: { await ICloudDriveSettingsFile.find(fileName) },
        watches: DataLocation.testFolder == nil,
        examplesKey: DataLocation.testFolder == nil ? "noteTemplatesExamplesAdded" : nil
    )

    static let fileName = "note-templates.json"

    /// The templates by name.
    private(set) var templates: [NoteTemplate] = []

    @ObservationIgnored private let synced: SyncedJSONFile<NoteTemplateFile>
    /// The defaults key that remembers the examples were offered on this device; nil = never offer them.
    @ObservationIgnored private let examplesKey: String?
    @ObservationIgnored private let defaults: UserDefaults

    /// `transport` finds the copy for the other devices (nil without sync); `watches` follows changes made on them;
    /// `examplesKey` turns the examples on.
    init(
        localURL: URL, transport: @escaping () async -> (any SettingsFileTransport)?, watches: Bool = false,
        examplesKey: String? = nil, defaults: UserDefaults = .standard
    ) {
        synced = SyncedJSONFile(localURL: localURL, transport: transport)
        self.examplesKey = examplesKey
        self.defaults = defaults
        synced.start(watches: watches) { [weak self] next in
            self?.adopt(next)
        } reloaded: { [weak self] in
            self?.addExamplesIfNone()
        }
    }

    /// `cloudFolder` is the folder of the copy for the other devices (nil without one).
    convenience init(
        localURL: URL, cloudFolder: @escaping () async -> URL?, watches: Bool = false, examplesKey: String? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.init(localURL: localURL, transport: {
            await cloudFolder().map { ICloudDriveSettingsFile(folder: $0, name: NoteTemplateStore.fileName) }
        }, watches: watches, examplesKey: examplesKey, defaults: defaults)
    }

    func template(_ id: UUID) -> NoteTemplate? {
        templates.first { $0.id == id }
    }

    // MARK: Changing

    /// Adds a template (a new one, a copy, one put back by Undo) as it is, with its id.
    @discardableResult
    func add(_ template: NoteTemplate, now: Date = Date()) -> NoteTemplate {
        var template = template
        template.name = Self.cleanName(template.name)
        template.createdAt = SettingsFileDates.wholeMillis(template.createdAt)
        // Put back after a deletion: newer than the deletion, so the merge keeps it.
        let gone = synced.file.deleted[template.id.uuidString]
        template.updatedAt = SettingsFileDates.later(now, than: max(template.updatedAt, gone ?? .distantPast))
        synced.file.deleted[template.id.uuidString] = nil
        synced.file.templates.removeAll { $0.id == template.id }
        synced.file.templates.append(template)
        changed()
        return template
    }

    /// Saves the changed template (found by its id).
    func update(_ template: NoteTemplate, now: Date = Date()) {
        guard let index = synced.file.templates.firstIndex(where: { $0.id == template.id }) else { return }
        var next = template
        next.name = Self.cleanName(template.name)
        next.createdAt = synced.file.templates[index].createdAt
        next.updatedAt = synced.file.templates[index].updatedAt
        guard next != synced.file.templates[index] else { return }
        next.updatedAt = SettingsFileDates.later(now, than: synced.file.templates[index].updatedAt)
        synced.file.templates[index] = next
        changed()
    }

    func rename(_ id: UUID, to name: String, now: Date = Date()) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var template = template(id), template.name != clean else { return }
        template.name = clean
        update(template, now: now)
    }

    @discardableResult
    func duplicate(_ id: UUID, now: Date = Date()) -> NoteTemplate? {
        guard let template = template(id) else { return nil }
        return add(NoteTemplates.duplicate(template, now: now), now: now)
    }

    /// Takes the template away; returns it, for Undo (`add` puts it back).
    @discardableResult
    func delete(_ id: UUID, now: Date = Date()) -> NoteTemplate? {
        guard let template = synced.file.templates.first(where: { $0.id == id }) else { return nil }
        synced.file.templates.removeAll { $0.id == id }
        synced.file.deleted[id.uuidString] = SettingsFileDates.later(now, than: template.updatedAt)
        changed()
        return template
    }

    private static func cleanName(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? String(localized: "Template") : clean
    }

    private func changed() {
        templates = NoteTemplates.sorted(synced.file.templates)
        synced.save()
    }

    private func adopt(_ next: NoteTemplateFile) {
        let sorted = NoteTemplates.sorted(next.templates)
        if sorted != templates { templates = sorted }
    }

    /// The examples, once per device, for someone who has never had a template: after the first reload, so what
    /// iCloud has is known. Their fixed ids keep two devices from adding them twice.
    func addExamplesIfNone() {
        guard let examplesKey, !defaults.bool(forKey: examplesKey), synced.remoteResolved, !synced.hasRemote || synced.remoteKnown else { return }
        defaults.set(true, forKey: examplesKey)
        guard synced.file.templates.isEmpty, synced.file.deleted.isEmpty else { return }
        synced.file.templates = NoteTemplates.examples
        changed()
    }

    // MARK: Files

    /// Reads both copies again and merges them (at launch, when the app comes to the front, when iCloud brought a
    /// new version). Writes back what the merge changed; then the examples, if they are due.
    func reload() async {
        await synced.reload()
    }

    /// Waits until what was changed is written (tests).
    func flush() async {
        await synced.flush()
    }
}

extension NoteTemplateFile: MergeableFile {
    static var empty: NoteTemplateFile { NoteTemplateFile() }
}
