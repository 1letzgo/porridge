import Foundation
import SwiftData

/// Projects: creating, renaming and deleting them, assigning notes and tasks, and what belongs to one.
/// A project is a `NoteFolder`; elements name theirs in `projectIDs` (uppercase UUID strings).
enum Projects {
    static func key(_ project: NoteFolder) -> String { project.id.uuidString }

    /// The order of a bowl's list (iOS and Mac, every filter): one flat list, pinned notes first, each part by last
    /// change (newest first). `byDue` (the To-dos filter): within each part open to-dos by due day, then done ones
    /// (`Todos.byDue`), ties by last change.
    static func ordered(_ notes: [Note], byDue: Bool = false) -> [Note] {
        let newest = notes.sorted { $0.updatedAt > $1.updatedAt }
        let pinned = newest.filter(\.isPinned)
        let rest = newest.filter { !$0.isPinned }
        return byDue ? Todos.byDue(pinned) + Todos.byDue(rest) : pinned + rest
    }

    @discardableResult
    static func create(_ name: String, in context: ModelContext) -> NoteFolder? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let project = NoteFolder(name: name)
        context.insert(project)
        context.saveOrLog()
        return project
    }

    static func rename(_ project: NoteFolder, to name: String, in context: ModelContext) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        project.name = name
        project.updatedAt = Date()
        context.saveOrLog()
    }

    /// Deletes the project only: its notes stay and just leave it. Appointments filed into it are no longer.
    @MainActor
    static func delete(_ project: NoteFolder, in context: ModelContext) {
        let id = key(project)
        for note in (try? context.fetch(FetchDescriptor<Note>())) ?? [] where note.projectIDs.contains(id) {
            note.projectIDs.removeAll { $0 == id }
            note.updatedAt = Date()
        }
        deleteForGood(project, in: context)
        context.saveOrLog()
        AppointmentLinks.shared.bowlWasDeleted(id)
    }

    /// Deletes the bowl's record for good (the caller saves and takes care of its entries), every value read first:
    /// lists that still hold it for one more update (the iPhone's `NoteStock.projects`, the Mac's `Library.projects`) read what it was.
    static func deleteForGood(_ bowl: NoteFolder, in context: ModelContext) {
        context.deleteForGood(bowl)
    }

    /// Takes the note out of the bowl when it is in it, otherwise puts it into that bowl instead of the one it is in:
    /// an entry is in one bowl at most.
    @MainActor
    static func toggle(_ project: NoteFolder, on note: Note, in context: ModelContext) {
        if note.projectIDs.contains(key(project)) {
            remove(project, from: note, in: context)
        } else {
            Inbox.file(note, into: key(project), in: context)
        }
    }

    /// Takes the note out of the bowl; out of its only one, it is back in the inbox.
    static func remove(_ project: NoteFolder, from note: Note, in context: ModelContext) {
        note.projectIDs.removeAll { $0 == key(project) }
        note.updatedAt = Date()
        context.saveOrLog()
    }

    /// The bowls a note is in after it is put into `bowl`: that one only. Entries from before (in several) are
    /// moved, not added to.
    static func assigned(_ bowl: String) -> [String] { [bowl] }

    /// Notes from the folder days join the project their folder became.
    static func migrateFolders(in context: ModelContext) {
        let notes = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.folderID != nil }))) ?? []
        guard !notes.isEmpty else { return }
        for note in notes {
            // An entry is in one bowl at most: the old folder only counts for one in none.
            if let id = note.folderID?.uuidString, note.projectIDs.isEmpty { note.projectIDs = [id] }
            note.folderID = nil
            note.updatedAt = Date()
        }
        context.saveOrLog()
    }
}
