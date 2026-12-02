import Foundation
import SwiftData

/// The rules of editing an entry on its page, the same on the iPhone (`NoteDetailView`) and the Mac
/// (`NoteDetailViewController`): dictated text put in where the dictation began, the dictation's recording kept or
/// dropped, a new entry stored once it has something in it, a file taken off, a part of a transcript given to another
/// speaker, the summary edited in place. The pages keep only what their editors need around it (focus, reloading).
@MainActor
enum NoteEditing {
    // MARK: Dictation

    /// `text` with `dictated` put in at `offset` (characters; past the end: at the end), a space added before and
    /// after where a word would touch it. Nil when nothing was dictated.
    static func inserting(_ dictated: String, into text: String, at offset: Int) -> String? {
        var text = text
        let index = text.index(text.startIndex, offsetBy: min(max(0, offset), text.count))
        var piece = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !piece.isEmpty else { return nil }
        if index > text.startIndex, let before = text[..<index].last, !before.isWhitespace { piece = " " + piece }
        if index < text.endIndex, let after = text[index...].first, !after.isWhitespace { piece += " " }
        text.insert(contentsOf: piece, at: index)
        return text
    }

    /// The recording of a dictation that ended, called after its words were put into the note (`dictated`: what was
    /// recognized). With words and without "Keep Audio" (`AudioRetention`) it is deleted once the note is stored
    /// (`save`, checked), and only from this device (`canDelete`); a failed save keeps it with the note. Without
    /// words, as before: kept with the note (`audioFileNames`, on this device only), or deleted when the note is still
    /// empty (nothing was recognized, so there is no note and nothing to keep). The caller saves afterwards as before.
    static func finishDictationRecording(
        _ fileName: String?, dictated: String, in note: Note, keepAudio: Bool = AudioRetention.keepsAudio(),
        canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) },
        save: () throws -> Void, delete: (String) -> Void = { AudioStore.deleteLocal($0) },
        defaults: UserDefaults = .standard
    ) {
        guard let fileName else { return }
        guard AudioRetention.hasWords(dictated) else {
            if note.text.isEmpty && note.title.isEmpty { delete(fileName) } else { note.audioFileNames.append(fileName) }
            return
        }
        guard !keepAudio, note.modelContext != nil, canDelete(fileName),
              AudioRetention.deleteAfterSave([fileName], save: save, delete: delete, defaults: defaults) else {
            note.audioFileNames.append(fileName)
            return
        }
    }

    // MARK: Storing

    /// A new entry is only in memory until it has a title or text; then it is put into `context`. Returns whether it
    /// was put in now (the caller saves).
    @discardableResult
    static func insertIfFilled(_ note: Note, into context: ModelContext) -> Bool {
        guard note.modelContext == nil, !(note.text.isEmpty && note.title.isEmpty) else { return false }
        context.insert(note)
        return true
    }

    // MARK: Files

    /// Takes a file off the note. The file itself is not deleted at once: another device may still point at it, or
    /// another entry (a copy, a split) may; it goes after a grace period when no entry names it any more
    /// (`ReplacedFiles`, `DocumentFiles.purgeReplaced`). The note's text of its files is read again from the ones
    /// left (a link keeps its page's text).
    static func removeAttachment(_ attachment: Attachment, from note: Note, processing: ProcessingService, now: Date = Date()) {
        note.removeAttachment(id: attachment.id)
        ReplacedFiles.remember(attachment.fileName, now: now)
        note.updatedAt = now
        if note.attachments.isEmpty {
            if !note.isLink { note.pageText = nil }
        } else {
            processing.enqueue(.attachment(note.id))
        }
    }

    // MARK: Transcript

    /// Gives one part of the transcript to another speaker; a change like any other (`updatedAt`), so an older copy
    /// from another device does not win.
    static func reassign(_ segment: TranscriptSegment, to speaker: Speaker, in note: Note, now: Date = Date()) {
        note.segments = note.segments.map { item in
            var item = item
            if item.id == segment.id { item.speakerId = speaker.id }
            return item
        }
        note.updatedAt = now
    }

    // MARK: Summary

    /// Edit Summary begins: the text to edit. `reservesSummary`: a summary begun from nothing is an empty one
    /// meanwhile, which keeps the automatic one away (Mac); the iPhone leaves it nil.
    static func beginSummaryEdit(_ note: Note, reservesSummary: Bool) -> String {
        let draft = note.summary ?? ""
        if reservesSummary, note.summary == nil { note.summary = "" }
        return draft
    }

    /// Done: the edited text is the summary; an emptied one is removed (`SummaryService.saveEdited`).
    static func finishSummaryEdit(_ note: Note, text: String) {
        SummaryService.saveEdited(note, text: text)
    }

    /// Cancel: the summary stays as it was; one reserved by `beginSummaryEdit` is nothing again.
    static func cancelSummaryEdit(_ note: Note, reservedSummary: Bool) {
        if reservedSummary, note.summary == "" { note.summary = nil }
    }
}
