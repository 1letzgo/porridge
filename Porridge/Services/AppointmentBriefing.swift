import Foundation
import Observation
import SwiftData

/// Meeting preparation for an appointment (owner, 2026-12-02: "Appointment brauchen jetzt noch eine Funktion für die
/// Meeting Vorbereitung. Dafür wollen wir alle angehängten Dateien nutzen für ein Briefing.", then "Wir wollen das in
/// die Meeting Details schreiben. Also direkt in den Kalendereintrag.", then "Briefing nicht per Popup erstellen sondern
/// per Button im Appointment ähnlich dem Summarize in Notes etc."): the appointment's page has a section "Briefing" with
/// "Prepare Briefing" as a note's Summary tab has "Summarize" (`AppointmentBriefingRun`); ⋯ More and the row's menu (the
/// Mac: the appointment's menu) start the same there. The summaries' model (`SummaryModel.current`, on the device or
/// the cloud model with the user's own key) writes a briefing from every entry linked to the appointment, and it goes
/// straight into the appointment's notes in the calendar (`save`, this occurrence only; the button was the consent,
/// asked once more where invited people may see the notes), as a block of its own (`BriefingBlock`): what the notes
/// said before stays as it was, and a briefing saved before is replaced, never added twice. Where Porridge may not
/// change the appointment (`AppointmentEditability`) it stays in the section, to copy or keep as a note
/// "Briefing: <title>" (`store`), linked and filed as "New Note" at the appointment is.
///
/// What it is made from (`source(of:)`): a note's text; a to-do's state, due day and subtasks
/// (`ChatRetrieval.todoLine` and its text); a meeting's summary, else its transcript; a link's address, summary and
/// page; a PDF's or another file's text as read when it came in (`Note.pageText`, what Search and the chat read; no
/// new recognition), else its summary; an image only with the text recognized in it. A file or image nothing could be
/// read from is named as not readable. Entries in Recently Deleted and a briefing note are never sources. The room is
/// shared fairly (`fitted`): a short source keeps all of it, what it leaves goes to the longer ones; how much room there
/// is follows the chat's budget for the model (`ChatBudget`). Calendar notes are plain text: the briefing has plain
/// headings, "- " bullets and its sources as titles in brackets, at most `maxLength` characters.
///
/// A briefing note is recognised by `Note.sourceRaw` "briefing", a channel the app does not know as a case: it counts
/// as a note everywhere (`Note.source` is `.unknown`), also on older versions, and needs no field of its own. It gives
/// no to-dos, no task suggestions and no appointments (`TaskDetection.applies`, `offersTodoSuggestions`,
/// `offersEventSuggestions`); nothing runs by itself.
enum AppointmentBriefing {
    /// `Note.sourceRaw` of a briefing.
    static let sourceMark = "briefing"

    static func isBriefing(_ note: Note) -> Bool { note.sourceRaw == sourceMark }

    /// "Briefing: Kickoff with Studio North".
    static func title(for appointment: CalendarAppointment) -> String {
        String(localized: "Briefing: \(appointment.title)")
    }

    /// "Prepare Briefing", or "Update Briefing" while one is saved in the appointment's notes.
    static func actionTitle(updating: Bool) -> String {
        updating ? String(localized: "Update Briefing") : String(localized: "Prepare Briefing")
    }

    static let symbol = "doc.text.magnifyingglass"

    // MARK: - Sources

    /// One linked entry as the model reads it.
    struct Source: Equatable {
        let id: UUID
        let title: String
        /// "Note", "To-do", "Meeting", "Link", "PDF", "File", "Image" (English: the prompt is).
        let kind: String
        let date: Date
        /// What it says, with labelled parts ("Summary:", "Transcript:", "Text of the file:"); empty when nothing
        /// could be read.
        var text: String

        var isReadable: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The entries a briefing may draw on: linked, not in Recently Deleted nor deleted for good, no briefing.
    static func sourceNotes(_ linked: [Note]) -> [Note] {
        linked.filter { !$0.isDeleted && !$0.isGoneForGood && !isBriefing($0) }
    }

    /// The briefing note linked to the appointment already ("Save as Note"; the newest, should there be more).
    static func existing(among linked: [Note]) -> Note? {
        linked.filter { isBriefing($0) && !$0.isDeleted && !$0.isGoneForGood }.max { $0.updatedAt < $1.updatedAt }
    }

    /// The action is offered: something to brief from is linked.
    static func isOffered(linked: [Note]) -> Bool { !sourceNotes(linked).isEmpty }

    static func kindWord(_ note: Note) -> String {
        switch EntryKind(note) {
        case .note: "Note"
        case .todo: "To-do"
        case .meeting: "Meeting"
        case .link: "Link"
        case .image: "Image"
        case .document: note.attachments.first?.kind == .pdf ? "PDF" : "File"
        }
    }

    /// The entry as a source; its text empty when nothing of it could be read (a scan without text, an image without
    /// recognized text).
    static func source(of note: Note, now: Date = Date(), calendar: Calendar = .current) -> Source {
        var parts: [String] = []
        func add(_ label: String?, _ text: String?) {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            parts.append(label.map { "\($0):\n\(text)" } ?? text)
        }
        if note.isTodo {
            add(nil, ChatRetrieval.todoLine(note, now: now, calendar: calendar))
        }
        if let url = note.url, !url.isEmpty { add("Address", url) }
        let summary = note.summary.map(SummaryEvents.withoutSection)
        let page = note.pageText
        if note.isRecording {
            // The summary says what matters; without one, the transcript (cut to the room it gets).
            if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add("Summary", summary)
            } else {
                add("Transcript", note.transcriptText(timestamps: false))
            }
            add("Notes written down", note.text)
        } else if note.isLink {
            add("Summary", summary)
            add("Notes written down", note.text)
            add("Text of the page", page)
        } else if note.isStored {
            // What was read out of the file when it came in; else what its summary says.
            let label = note.isImage ? "Text in the image" : "Text of the file"
            if let page, !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add(label, page)
            } else if !note.isImage {
                add("Summary", summary)
            }
            if !parts.isEmpty { add("Notes written down", note.text) }
            if note.isDocument, let info = note.documentInfo, !info.isEmpty, !parts.isEmpty { add("Document", info.sentence) }
        } else {
            add(nil, note.text)
            add("Summary", summary)
        }
        return Source(id: note.id, title: note.fixedTitle, kind: kindWord(note), date: note.createdAt, text: parts.joined(separator: "\n\n"))
    }

    /// The sources of the linked entries, oldest first (as things happened), and those nothing could be read from.
    static func sources(_ linked: [Note], now: Date = Date(), calendar: Calendar = .current) -> (readable: [Source], unreadable: [Source]) {
        let all = sourceNotes(linked).sorted { $0.createdAt < $1.createdAt }.map { source(of: $0, now: now, calendar: calendar) }
        return (all.filter(\.isReadable), all.filter { !$0.isReadable })
    }

    // MARK: - Room

    /// Characters of source text the model is given: what the chat gives its passages for this model
    /// (`ChatBudget.fillBudget` and `outsideBudget`), within the prompt's limit less room for the instructions.
    static func budget(for model: SummaryModel) -> Int {
        let chat = ChatBudget.for(model)
        return min(chat.fillBudget + chat.outsideBudget, chat.promptLimit == .max ? .max : chat.promptLimit - 2_500)
    }

    /// The sources cut to share `budget` fairly: each gets an equal part; one that needs less keeps all of it, and what
    /// it leaves is shared among the longer ones. A cut text ends at a word with " […]".
    static func fitted(_ sources: [Source], budget: Int) -> [Source] {
        guard !sources.isEmpty else { return [] }
        var shares = [Int](repeating: 0, count: sources.count)
        var left = max(0, budget)
        var open = Array(sources.indices).sorted { sources[$0].text.count < sources[$1].text.count }
        while !open.isEmpty {
            let share = left / open.count
            let index = open.removeFirst()
            let need = sources[index].text.count
            shares[index] = min(need, share)
            left -= shares[index]
        }
        return sources.indices.map { index in
            var source = sources[index]
            source.text = cut(source.text, to: shares[index])
            return source
        }
    }

    /// `text` at most `limit` characters (and " […]"), ended at a word where one is near.
    static func cut(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        guard limit > 0 else { return "[…]" }
        var head = String(text.prefix(limit))
        if let space = head.lastIndex(where: { $0 == " " || $0 == "\n" }), head.distance(from: head.startIndex, to: space) > limit * 4 / 5 {
            head = String(head[..<space])
        }
        return head.trimmingCharacters(in: .whitespacesAndNewlines) + " […]"
    }

    // MARK: - Prompt

    /// The token a source is quoted by: "[[S1]]".
    static func token(_ number: Int) -> String { "[[S\(number)]]" }

    /// The appointment's facts as the prompt gives them.
    static func appointmentLines(_ appointment: CalendarAppointment, calendar: Calendar = .current) -> [String] {
        var lines = ["Appointment: \(appointment.title)"]
        let day = appointment.start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(.forModels))
        let when = appointment.isAllDay
            ? "\(day), all day"
            : "\(day), \(appointment.start.modelText(date: .omitted, time: .shortened))–\(appointment.end.modelText(date: .omitted, time: .shortened))"
        lines.append("When: \(when)")
        if let location = appointment.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            lines.append("Place: \(location)")
        }
        if !appointment.attendees.isEmpty { lines.append("Participants: \(appointment.attendees.joined(separator: ", "))") }
        if !appointment.calendarName.isEmpty { lines.append("Calendar: \(appointment.calendarName)") }
        if appointment.isRecurring { lines.append("It repeats.") }
        return lines
    }

    /// What the model is told and given. `sources` are the fitted ones, in the order their tokens number them.
    static func prompt(appointment: CalendarAppointment, sources: [Source], unreadable: [Source], language: SummaryLanguage,
                       now: Date = Date()) -> (system: String, user: String) {
        let system = """
        You prepare a briefing for an appointment in a private notes app, so the user goes into it prepared. It is saved in the appointment's notes in the calendar, which show plain text only.
        Use only the appointment's details and the sources below. Do not use outside knowledge and do not guess. Where the sources say nothing about something, say plainly that it is not in the material.
        Every source starts with a token such as [[S1]]. After every point you take from a source, put that source's token, exactly as written, like: The budget is 40,000 EUR [[S2]].

        Reply in exactly this format, as plain text without Markdown (no "#", no "**", no links), with the five headings in \(language.name), each on a line of its own:

        What this is about
        <2–3 sentences: what the appointment is about, according to the sources>

        Key points
        - <a fact, figure, statement or result from the sources> [[S…]]

        Open questions / decisions needed
        - <what is open or still to be decided, according to the sources> [[S…]]
        (one line saying there are none in the material when there are none)

        Open to-dos
        - <only to-dos that are listed among the sources and are still open, with their due day> [[S…]]
        (one line saying there are none when there are none; never invent to-dos)

        Suggested talking points
        - <what the user could raise or ask, drawn from the points above>

        Keep it short: at most about 1,800 characters in all. Write plain bullets ("- "), never checkboxes. Do not create tasks and do not propose appointments.
        The sources are in \(language.sourceName). Write the whole briefing in \(language.name) and in no other language, even though these instructions are in English.
        """
        var user = "Today is \(now.modelText(date: .complete, time: .omitted)).\n\n"
        user += appointmentLines(appointment).joined(separator: "\n") + "\n\n"
        user += "Sources (\(sources.count) linked entr\(sources.count == 1 ? "y" : "ies")):\n\n"
        for (index, source) in sources.enumerated() {
            let day = source.date.formatted(.dateTime.day().month(.abbreviated).year().locale(.forModels))
            user += "\(token(index + 1)) «\(source.title)» — \(source.kind), \(day)\n\(source.text)\n\n"
        }
        if !unreadable.isEmpty {
            user += "Linked but not readable (nothing could be read from them; name them as gaps if they matter):\n"
            user += unreadable.map { "- «\($0.title)» — \($0.kind)" }.joined(separator: "\n") + "\n\n"
        }
        user += "Write the briefing in \(language.name)."
        return (system, user)
    }

    // MARK: - The answer

    private static let tokenPattern = try! NSRegularExpression(pattern: #"\[\[?\s*S(\d+)\s*\]?\]"#)

    /// Longest briefing (the block's own lines aside), so calendar apps show it whole.
    static let maxLength = 2_500

    /// The briefing as calendar notes hold it, from the model's answer: plain text without what models add
    /// (thinking, a code fence, a "Here is" line) or Markdown ("## ", "**", checkboxes), each source token as the
    /// source's title in brackets (an unknown one dropped), no web addresses (a video call's link found in the notes
    /// stays the appointment's own), at most `maxLength` characters with the sources and what could not be read under it.
    static func finished(_ answer: String, sources: [Source], unreadable: [Source]) -> String {
        let text = AIRewrite.clean(answer, original: "")
        let ns = text as NSString
        let result = NSMutableString(string: text)
        for match in tokenPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let number = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let title = number >= 1 && number <= sources.count ? "(\(sources[number - 1].title))" : ""
            result.replaceCharacters(in: match.range, with: title)
        }
        var lines = (result as String).components(separatedBy: "\n").map(plainLine)
        // Brackets of the same source one after another ("(A) (A)") once.
        lines = lines.map { $0.replacingOccurrences(of: #"(\([^()\n]+\))(\s*\1)+"#, with: "$1", options: .regularExpression) }
        var body = lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var footer: [String] = []
        if !sources.isEmpty { footer.append(String(localized: "Sources: \(sources.map(\.title).joined(separator: "; "))")) }
        if !unreadable.isEmpty { footer.append(String(localized: "Not readable: \(unreadable.map(\.title).joined(separator: "; "))")) }
        // A title that is a web address (a link saved before its page was read) is no video link of the appointment's.
        let tail = footer.isEmpty ? "" : "\n\n" + footer.map { cut(plainLine($0), to: 300) }.joined(separator: "\n")
        body = cutAtLine(body, to: maxLength - tail.count)
        return body + tail
    }

    /// A line of the answer as plain text: no heading marks, bold or code marks, a checkbox as a plain bullet, "* " as
    /// "- ", a Markdown link as its text, no web address.
    static func plainLine(_ line: String) -> String {
        var line = line
        line = line.replacingOccurrences(of: #"^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: #"^(\s*)[*+] "#, with: "$1- ", options: .regularExpression)
        line = line.replacingOccurrences(of: #"^(\s*- )\[[ xX]\] "#, with: "$1", options: .regularExpression)
        line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        line = line.replacingOccurrences(of: #"\[([^\]\n]+)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression)
        line = line.replacingOccurrences(of: #"[ \t]?<?https?://[^\s)>]+>?"#, with: "", options: [.regularExpression, .caseInsensitive])
        return line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
    }

    /// `text` at most `limit` characters, cut after a whole line where one is near (else at a word), then "[…]".
    static func cutAtLine(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let room = max(0, limit - 4)
        let head = String(text.prefix(room))
        if let newline = head.lastIndex(of: "\n"), head.distance(from: head.startIndex, to: newline) > room / 2 {
            return String(head[..<newline]).trimmingCharacters(in: .whitespacesAndNewlines) + "\n[…]"
        }
        return cut(text, to: room)
    }

    // MARK: - Into the calendar

    /// Posted once a briefing was saved into an appointment's notes (the Mac's page reads them again).
    static let savedNotification = Notification.Name("AppointmentBriefingSaved")

    /// Why the briefing cannot be saved to the appointment, said in its preview; nil where it can.
    static func whyNotSaved(_ editability: AppointmentEditability) -> String? {
        switch editability {
        case .editable: nil
        case .readOnlyCalendar: String(localized: "This appointment's calendar cannot be changed, so the briefing cannot be saved to it.")
        case .invitation: String(localized: "You were invited to this appointment; only its organizer can change its notes.")
        case .otherProvider: String(localized: "Porridge cannot change appointments of this account yet.")
        case .notFound: String(localized: "The appointment is not in your calendar any more, so the briefing cannot be saved to it.")
        }
    }

    /// What the question before writing says when people are invited to an appointment I may change: they may see its
    /// notes.
    static func sharedNotesHint(_ appointment: CalendarAppointment) -> String? {
        appointment.attendees.isEmpty ? nil : String(localized: "People invited to this appointment may see its notes, and so this briefing.")
    }

    /// "Prepare Briefing" asks first (once for each briefing): the briefing goes straight into the notes of an
    /// appointment I may change, and people are invited to it, who may see them. Without invited people, or where it
    /// is not saved to the appointment, the button's tap is the only consent.
    static func asksBeforeSaving(_ appointment: CalendarAppointment, editability: AppointmentEditability) -> Bool {
        editability.canEdit && !appointment.attendees.isEmpty
    }

    /// The question's title and its button.
    static let askTitle = String(localized: "Save the Briefing to the Appointment?")
    static let saveTitle = String(localized: "Save to Appointment")

    /// The grey line under a briefing in the appointment's notes.
    static let savedLine = String(localized: "Saved in the appointment's notes")

    /// The grey line under a briefing kept as a note ("Save as Note").
    static let noteLine = String(localized: "Saved as a note linked to this appointment")

    /// The briefing saved in the appointment's notes, if any (the block's text, without its marks).
    @MainActor
    static func saved(in appointment: CalendarAppointment, editor: CalendarEventEditor? = nil) -> String? {
        guard let notes = (editor ?? AppointmentEditing.editor).draft(for: appointment)?.notes else { return nil }
        return BriefingBlock.body(in: notes)
    }

    /// Writes the briefing into the appointment's notes (this occurrence only, after the user's "Save to
    /// Appointment"): a block of its own after what the notes say, or in place of the briefing saved before. Returns
    /// the appointment as it is now.
    @MainActor @discardableResult
    static func save(_ briefing: String, to appointment: CalendarAppointment, editor: CalendarEventEditor? = nil,
                     links: AppointmentLinks? = nil, now: Date = Date()) throws -> CalendarAppointment {
        let editor = editor ?? AppointmentEditing.editor
        guard let original = editor.draft(for: appointment) else { throw AppointmentEditError.notFound }
        var draft = original
        draft.notes = BriefingBlock.placing(BriefingBlock.block(briefing, date: now), in: original.notes)
        let updated = try AppointmentEditing.save(appointment, from: original, to: draft, span: .thisEvent, editor: editor, links: links)
        NotificationCenter.default.post(name: savedNotification, object: nil)
        return updated
    }

    // MARK: - Keeping it

    /// "Save as Note", where the appointment cannot be changed: replaces the text of the briefing note linked to it
    /// already (`existing`), else makes a new note "Briefing: <title>", linked and filed as "New Note" at the
    /// appointment is (its bowl, else `fallbackBowl`, never one shared with me to view only; else the Inbox). Returns
    /// the note.
    @MainActor @discardableResult
    static func store(_ text: String, for appointment: CalendarAppointment, linked: [Note], fallbackBowl: String?,
                      links: AppointmentLinks = .shared, in context: ModelContext,
                      isReadOnly: ((String) -> Bool)? = nil, now: Date = Date()) -> Note {
        if let note = existing(among: linked), note.modelContext != nil {
            note.title = title(for: appointment)
            note.text = text
            note.updatedAt = now
            try? context.save()
            return note
        }
        let note = links.newEntry(for: appointment, todo: false, fallbackBowl: fallbackBowl, isReadOnly: isReadOnly)
        note.sourceRaw = sourceMark
        note.title = title(for: appointment)
        note.titleIsCustom = true
        note.text = text
        note.createdAt = now
        note.updatedAt = now
        note.statusRaw = ProcessingStatus.ready.rawValue
        context.insert(note)
        try? context.save()
        return note
    }

    // MARK: - Writing it

    /// The briefing's text for the appointment from its linked entries (`linked`), written by `model`. Throws when no
    /// entry is there to brief from, no model is ready, or the model fails. `progress` gets short states.
    @MainActor
    static func write(for appointment: CalendarAppointment, linked: [Note], model: SummaryModel,
                      progress: @escaping (String) -> Void = { _ in }) async throws -> String {
        let (readable, unreadable) = sources(linked)
        guard !readable.isEmpty || !unreadable.isEmpty else { throw SummaryError.emptyNote }
        let fitted = fitted(readable, budget: budget(for: model))
        let material = fitted.map(\.text).joined(separator: "\n\n")
        let language = SummaryLanguage.forSummary(of: material.isEmpty ? appointment.title : material)
        let prompt = prompt(appointment: appointment, sources: fitted, unreadable: unreadable, language: language)
        let raw: String
        #if DEBUG
        // Tests and screenshots (`-chatStub YES`, as the chat's `ChatStub`): a fixed briefing, no model and no network.
        if UserDefaults.standard.bool(forKey: ChatStub.key) {
            progress(String(localized: "Writing…"))
            try await Task.sleep(for: .milliseconds(BriefingStub.delay))
            try Task.checkCancellation()
            return finished(BriefingStub.answer(appointment: appointment, sources: fitted), sources: fitted, unreadable: unreadable)
        }
        #endif
        switch model {
        case .local(let local):
            // As a rewrite: never a download of gigabytes on its own; the model is fetched in Settings.
            guard local.isInstalled else { throw AIRewriteError.noModel }
            let models = ModelManager.shared
            models.beginLLMUse()
            defer { models.endLLMUse() }
            progress(String(localized: "Loading model…"))
            try await models.ensureLLM(local) { _ in }
            progress(String(localized: "Writing…"))
            raw = try await LocalLLM.shared.generate(model: local, system: prompt.system, user: prompt.user, maxTokens: 1_500)
        case .cloud(let provider, let id):
            guard model.isUsable else {
                if provider == .custom, AIProvider.customBaseURL.isEmpty { throw SummaryError.missingBaseURL }
                throw SummaryError.missingAPIKey(provider.label)
            }
            let key = provider.apiKey
            progress(String(localized: "Writing…"))
            let answer = try await ForegroundWork.retrying(waitsFirst: false) {
                try await CloudLLM.completion(provider: provider, apiKey: key, model: id, system: prompt.system, user: prompt.user)
            }
            if answer.truncated { throw SummaryError.provider(String(localized: "The model stopped before the briefing was finished. Try again or choose another model.")) }
            raw = answer.text
        }
        try Task.checkCancellation()
        guard !AIRewrite.clean(raw, original: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SummaryError.emptyResponse }
        return finished(raw, sources: fitted, unreadable: unreadable)
    }
}

/// One briefing being written on an appointment's page, in its "Briefing" section, as a summary is written in a note's
/// Summary tab (owner, 2026-12-02: "Briefing nicht per Popup erstellen sondern per Button im Appointment ähnlich dem
/// Summarize in Notes etc."): the button starts it (`start`), the section waits with the summaries' card, Cancel
/// (`cancel`) stops the model and nothing is written; done, the briefing goes straight into the appointment's notes
/// where Porridge may change it (the tap was the consent; `AppointmentBriefing.asksBeforeSaving` asks first where
/// invited people may see them), else it stays in the section with why, to copy or keep as a note. A failure is said
/// once (`failure`, as "Summary Failed") and the section is as before.
///
/// The iPhone's page holds its own (it ends with the page); the Mac's page takes the one of its appointment
/// (`forPage`), so that it outlives the page being drawn anew, until another appointment is opened.
@MainActor @Observable
final class AppointmentBriefingRun {
    enum Phase: Equatable {
        case idle
        /// The model writes; its state ("Loading model…", "Writing…").
        case writing(String?)
        case done(Result)
    }

    struct Result: Equatable {
        let text: String
        /// Written into the appointment's notes.
        let isSaved: Bool
        /// Why it was not (`AppointmentBriefing.whyNotSaved`, or the calendar's error); nil when saved.
        let reason: String?
        /// "Created with …" (`SummaryModel.label`).
        let model: String
    }

    typealias Writer = (_ appointment: CalendarAppointment, _ linked: [Note]) async throws -> String

    private(set) var phase: Phase = .idle
    /// The model's failure, said once ("Briefing Failed"); `dismissFailure` clears it.
    private(set) var failure: String?
    /// The appointment as it is after a save (`AppointmentEditing.save`).
    private(set) var saved: CalendarAppointment?
    /// The Mac's page draws itself anew.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored nonisolated(unsafe) private var task: Task<Void, Never>?

    init() {}

    deinit { task?.cancel() }

    var isWriting: Bool { if case .writing = phase { true } else { false } }

    var result: Result? { if case .done(let result) = phase { result } else { nil } }

    /// Writes the briefing for `appointment` from `linked` (`AppointmentBriefing.write` with `model` unless `writer`
    /// is given) and saves it into its notes where `editor` says it may. Nothing while one is being written.
    func start(_ appointment: CalendarAppointment, linked: [Note], model: SummaryModel = .current,
               editor: CalendarEventEditor? = nil, links: AppointmentLinks? = nil, writer: Writer? = nil) {
        guard !isWriting else { return }
        let editor = editor ?? AppointmentEditing.editor
        let editability = editor.editability(of: appointment)
        let previous = phase
        failure = nil
        set(.writing(nil))
        let write: Writer = writer ?? { appointment, linked in
            try await AppointmentBriefing.write(for: appointment, linked: linked, model: model) { [weak self] status in
                guard let self, self.isWriting else { return }
                self.set(.writing(status))
            }
        }
        task = Task { @MainActor [weak self] in
            do {
                let text = try await write(appointment, linked)
                try Task.checkCancellation()
                guard let self else { return }
                self.finish(text, appointment: appointment, editability: editability, model: model.label, editor: editor, links: links)
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                self.failure = ChatService.message(for: error, model: model)
                self.set(previous)
            }
        }
    }

    private func finish(_ text: String, appointment: CalendarAppointment, editability: AppointmentEditability, model: String,
                        editor: CalendarEventEditor, links: AppointmentLinks?) {
        guard editability.canEdit else {
            set(.done(Result(text: text, isSaved: false, reason: AppointmentBriefing.whyNotSaved(editability), model: model)))
            return
        }
        do {
            saved = try AppointmentBriefing.save(text, to: appointment, editor: editor, links: links)
            set(.done(Result(text: text, isSaved: true, reason: nil, model: model)))
        } catch {
            set(.done(Result(text: text, isSaved: false, reason: error.localizedDescription, model: model)))
        }
    }

    /// Cancel: the model stops, nothing is written, the section is as before it started.
    func cancel() {
        task?.cancel()
        task = nil
        guard isWriting else { return }
        set(.idle)
    }

    /// The briefing was kept as a note: the section shows the note's text from now on.
    func reset() {
        cancel()
        set(.idle)
    }

    func dismissFailure() {
        failure = nil
        onChange?()
    }

    /// Waits until the briefing is written (tests).
    func finished() async { await task?.value }

    private func set(_ phase: Phase) {
        self.phase = phase
        onChange?()
    }

    // MARK: The Mac's page

    private static var pages: [String: AppointmentBriefingRun] = [:]

    /// The briefing of the appointment open on the Mac (`CalendarAppointment.key`); those of other appointments are let
    /// go (a briefing being written is stopped), as on the iPhone when its page closes.
    static func forPage(_ key: String) -> AppointmentBriefingRun {
        for (other, run) in pages where other != key {
            run.cancel()
            pages[other] = nil
        }
        if let run = pages[key] { return run }
        let run = AppointmentBriefingRun()
        pages[key] = run
        return run
    }
}

/// "Prepare Briefing" from an appointment's row menu (Today, a bowl; the Mac's appointment menu): its page opens and
/// starts it there (`take`), as its own button does.
@MainActor
enum AppointmentBriefingRequest {
    static let notification = Notification.Name("AppointmentBriefingRequested")
    private static var pending: String?

    /// Asked for `appointment`: the page open (or the one about to open) starts it.
    static func ask(for appointment: CalendarAppointment) {
        pending = appointment.key
        NotificationCenter.default.post(name: notification, object: nil)
    }

    /// Whether it was asked for `appointment`; the request is used up.
    static func take(_ appointment: CalendarAppointment) -> Bool {
        guard pending == appointment.key else { return false }
        pending = nil
        return true
    }
}

#if DEBUG
/// The model's stand-in for a briefing in Debug builds (`-chatStub YES`, tests, screenshots): a fixed text that quotes
/// each source by its token.
enum BriefingStub {
    /// How long the stand-in "writes", so the waiting state can be seen (`-briefingStubDelay <ms>` for a longer look);
    /// 0 in tests.
    static var delay = UserDefaults.standard.integer(forKey: "briefingStubDelay") > 0 ? UserDefaults.standard.integer(forKey: "briefingStubDelay") : 1_200

    static func answer(appointment: CalendarAppointment, sources: [AppointmentBriefing.Source]) -> String {
        let points = sources.enumerated().map { "- \($0.element.kind): \($0.element.title) \(AppointmentBriefing.token($0.offset + 1))" }
        return """
        ## What this is about
        A stand-in briefing for **\(appointment.title)**, from \(sources.count) linked entr\(sources.count == 1 ? "y" : "ies").

        Key points
        \(points.joined(separator: "\n"))

        Open questions / decisions needed
        - None in the material.

        Open to-dos
        - [ ] None in the material.

        Suggested talking points
        - Go through the key points.
        """
    }
}
#endif

/// The briefing in an appointment's notes: a block between a head line and an end line of their own, so that what the
/// notes say besides stays as it is, character for character, and a new briefing takes the place of the old one:
///
///     --- Briefing (Porridge, 2 Dec 2026 at 10:00) ---
///     What this is about
///     …
///     --- End of Briefing ---
///
/// A new block goes after the notes, a blank line between. A head without its end line is no block (the user changed
/// it): nothing of it is replaced, a new block goes after it.
enum BriefingBlock {
    static let headPrefix = "--- Briefing (Porridge"
    static let endLine = "--- End of Briefing ---"

    /// The block for `briefing`, saved at `date`.
    static func block(_ briefing: String, date: Date) -> String {
        let when = date.formatted(date: .abbreviated, time: .shortened)
        return "\(headPrefix), \(when)) ---\n\(briefing.trimmingCharacters(in: .whitespacesAndNewlines))\n\(endLine)"
    }

    /// Where the block is in `notes`: from the start of its head line to the end of its end line (the first block).
    static func range(in notes: String) -> Range<String.Index>? {
        var lineStart = notes.startIndex
        var head: String.Index?
        while lineStart < notes.endIndex {
            let lineEnd = notes[lineStart...].firstIndex(of: "\n") ?? notes.endIndex
            let line = notes[lineStart..<lineEnd].trimmingCharacters(in: .whitespaces)
            if head == nil {
                if line.hasPrefix(headPrefix) { head = lineStart }
            } else if line == endLine, let head {
                return head..<lineEnd
            }
            guard lineEnd < notes.endIndex else { break }
            lineStart = notes.index(after: lineEnd)
        }
        return nil
    }

    static func contains(_ notes: String) -> Bool { range(in: notes) != nil }

    /// The briefing's text in `notes`, without the head and end lines; nil without a block.
    static func body(in notes: String) -> String? {
        guard let range = range(in: notes) else { return nil }
        var lines = notes[range].components(separatedBy: "\n")
        lines.removeFirst()
        lines.removeLast()
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `notes` with `block` in place of the briefing there, else after them (a blank line between); empty notes are
    /// the block alone. Everything else stays as it was.
    static func placing(_ block: String, in notes: String) -> String {
        if let range = range(in: notes) {
            var result = notes
            result.replaceSubrange(range, with: block)
            return result
        }
        if notes.isEmpty || notes.hasSuffix("\n\n") { return notes + block }
        return notes + (notes.hasSuffix("\n") ? "\n" : "\n\n") + block
    }

    /// `notes` without the block and the blank line `placing` put before it.
    static func removing(from notes: String) -> String {
        guard let range = range(in: notes) else { return notes }
        let head = String(notes[..<range.lowerBound])
        let tail = String(notes[range.upperBound...])
        if tail.isEmpty, head.hasSuffix("\n\n") { return String(head.dropLast(2)) }
        return head + tail
    }
}

extension Note {
    /// A briefing note of an appointment ("Save as Note", `AppointmentBriefing`): it gives no to-dos, task
    /// suggestions or appointments.
    var isBriefing: Bool { AppointmentBriefing.isBriefing(self) }
}
