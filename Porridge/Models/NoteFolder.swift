import Foundation
import os
import SwiftData

/// A project (stored as the former note folder, so synced data keeps its shape). Notes, meetings and links
/// name the projects they belong to in `projectIDs`; one element can be in several. `parentID` and
/// `Note.folderID` are from the folder days and no longer used.
/// CloudKit-compatible: every property has a default.
@Model
final class NoteFolder {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var parentID: UUID?
    /// Set while the project is in the archive; its elements stay in it.
    var archivedAt: Date?
    /// Pinned projects always show in the list, whatever else changed since.
    var isPinned: Bool = false
    /// Set on a bowl someone shared with me, taken from its zone (`BowlSharing`): a random token, so that every
    /// device of mine keeps the same copy when two of them took it (`SharedBowlMerge.duplicatesToDelete`).
    var shareCopyToken: String?

    var isArchived: Bool { archivedAt != nil }

    init(name: String, parentID: UUID? = nil) {
        self.id = UUID()
        self.name = name
        self.parentID = parentID
    }
}

extension Array where Element == NoteFolder {
    /// "Parent › Child" for a folder.
    func path(of folder: NoteFolder) -> String {
        var names = [folder.name]
        var current = folder
        var guardCount = 0
        while let parentID = current.parentID, let parent = first(where: { $0.id == parentID }), guardCount < 20 {
            names.insert(parent.name, at: 0)
            current = parent
            guardCount += 1
        }
        return names.joined(separator: " › ")
    }
}

/// A model a view may still hold for one more update after it was deleted for good: every stored value is read
/// before the deletion (`ModelContext.deleteForGood`), so reading one afterwards gives what it was instead of
/// stopping the app (the class of a085ebb, for bowls, chats and voices as for entries: `NoteStore.deleteForGood`).
protocol ResolvesStoredValues: PersistentModel {
    /// Every stored value of the model (a test holds each list against the schema).
    static var storedValues: [PartialKeyPath<Self>] { get }
}

extension ResolvesStoredValues {
    func resolveStoredValues() {
        for value in Self.storedValues {
            _ = self[keyPath: value]
        }
    }
}

extension ModelContext {
    /// Deletes the model for good (the caller saves), every value read first (`ResolvesStoredValues`).
    func deleteForGood<Model: ResolvesStoredValues>(_ model: Model) {
        model.resolveStoredValues()
        delete(model)
    }

    private static let saveLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "de.letzgo.porridge", category: "store")

    /// Saves; a failure goes to the device's log and is otherwise ignored, as with `try? save()`. Only the error's
    /// domain and code and the calling file and line: an error's text can hold what was to be stored.
    func saveOrLog(file: StaticString = #fileID, line: UInt = #line) {
        do {
            try save()
        } catch {
            let error = error as NSError
            Self.saveLog.error("not saved at \(file.description, privacy: .public):\(line): \(error.domain, privacy: .public) \(error.code)")
        }
    }
}

extension NoteFolder: ResolvesStoredValues {
    static let storedValues: [PartialKeyPath<NoteFolder>] = [
        \.id, \.name, \.createdAt, \.updatedAt, \.parentID, \.archivedAt, \.isPinned, \.shareCopyToken,
    ]
}

extension ChatThread: ResolvesStoredValues {
    static let storedValues: [PartialKeyPath<ChatThread>] = [\.id, \.title, \.createdAt, \.updatedAt, \.projectID]
}

extension ChatEntry: ResolvesStoredValues {
    static let storedValues: [PartialKeyPath<ChatEntry>] = [
        \.id, \.threadID, \.roleRaw, \.text, \.createdAt, \.isError, \.sourcesData,
    ]
}

extension VoiceProfile: ResolvesStoredValues {
    static let storedValues: [PartialKeyPath<VoiceProfile>] = [\.id, \.name, \.voiceData, \.seconds, \.updatedAt]
}
