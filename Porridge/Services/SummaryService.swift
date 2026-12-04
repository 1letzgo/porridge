import Foundation
import NaturalLanguage

enum SummaryError: LocalizedError {
    case missingAPIKey(String)
    case missingBaseURL
    case missingModel
    case emptyTranscript
    case emptyNote
    /// An image or a file nothing could be read out of.
    case emptyFile(isImage: Bool)
    case emptyResponse
    case provider(String)
    case tooLongToEnhance
    case noteChanged
    case truncated

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider): String(localized: "Please add your \(provider) API key in Settings.")
        case .missingBaseURL: String(localized: "Please enter the address of your server in Settings.")
        case .missingModel: String(localized: "Please choose a model in Settings.")
        case .emptyTranscript: String(localized: "The transcript is empty.")
        case .emptyNote: String(localized: "The note is empty.")
        case .emptyFile(let isImage): isImage ? String(localized: "No text could be read from this image.") : String(localized: "No text could be read from this file.")
        case .emptyResponse: String(localized: "The model returned no response.")
        case .provider(let message): message
        case .tooLongToEnhance: String(localized: "The note is too long for this model. Choose a larger model or a cloud model.")
        case .noteChanged: String(localized: "The note was changed while it was being enhanced, so your text was kept.")
        case .truncated: String(localized: "The model stopped before the note was finished, so your text was kept. Try a model with a longer output.")
        }
    }
}

/// The language a summary is written in, named explicitly in the prompts: small models answer in English otherwise.
/// `name` is the language to write in, `sourceName` the one the material is in; they differ only when the setting
/// "Summary Language" chose a language of its own (`forSummary`).
struct SummaryLanguage {
    let code: String
    let name: String
    /// The language the transcript, note or page is in, as the prompts name it.
    let sourceName: String
    let headings: (summary: String, keyPoints: String, decisions: String, actionItems: String)

    /// The setting "Summary Language" (Settings, AI › Summary): "Automatic" (the default, nothing stored: the
    /// language of what is summarized) or one language. Stored on this device only, as the other settings of the
    /// summaries.
    static let settingKey = "summaryLanguage"
    /// The languages the setting offers, after Automatic; extended here. Shown with the names of `AppSettings.languages`.
    static let choices = ["de", "en", "fr", "es", "it", "nl", "pt", "pl"]

    /// The setting's rows: Automatic (empty code), then the languages.
    static var settingOptions: [(code: String, name: String)] {
        [("", String(localized: "Automatic", comment: "Language setting: the language is detected"))] + choices.map { code in
            (code, AppSettings.languages.first { $0.code == code }?.name ?? displayName(code))
        }
    }

    /// The language the setting chose; nil for Automatic (or a value this app does not offer).
    static func chosenCode(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: settingKey).flatMap { choices.contains($0) ? $0 : nil }
    }

    /// The language every summary is written in (Summarize, Summarize Again, the automatic summary after a
    /// transcription or of an incoming entry; on this device or in the cloud): the chosen one, or with Automatic
    /// the one of the material, as before. The title, the tasks and the tags the summary brings follow it.
    static func forSummary(of material: String, chosen: String? = chosenCode()) -> SummaryLanguage {
        let detected = detect(in: material)
        guard let chosen, chosen != detected.code else { return detected }
        return SummaryLanguage(code: chosen, source: detected.code)
    }

    private static let headings: [String: (String, String, String, String)] = [
        "de": ("Zusammenfassung", "Wichtige Punkte", "Entscheidungen", "Aufgaben"),
        "fr": ("Résumé", "Points clés", "Décisions", "Actions à mener"),
        "es": ("Resumen", "Puntos clave", "Decisiones", "Tareas"),
        "it": ("Riepilogo", "Punti chiave", "Decisioni", "Attività"),
        "nl": ("Samenvatting", "Belangrijkste punten", "Besluiten", "Acties"),
        "pt": ("Resumo", "Pontos principais", "Decisões", "Tarefas"),
        "pl": ("Podsumowanie", "Najważniejsze punkty", "Decyzje", "Zadania"),
    ]

    init(code: String, source: String? = nil) {
        self.code = code
        name = Self.displayName(code)
        sourceName = source.map(Self.displayName) ?? name
        let h = Self.headings[code] ?? ("Summary", "Key Points", "Decisions", "Action Items")
        headings = (h.0, h.1, h.2, h.3)
    }

    /// A language's name in English ("German") whatever the app's language, for the prompts; "English" for an unknown code.
    static func displayName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code)?.capitalized ?? "English"
    }

    /// Detects the language from the transcript; falls back to the transcription language, then English.
    static func detect(in text: String) -> SummaryLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(8000)))
        if let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.6 {
            return SummaryLanguage(code: best.key.rawValue)
        }
        return SummaryLanguage(code: AppSettings.language?.rawValue ?? "en")
    }
}

extension Locale {
    /// For dates and amounts a model reads: English words whatever the app's language (the prompts are English), with
    /// the region's order and clock. The same as `current` while the app is in English.
    static var forModels: Locale { english(.current) }

    static func english(_ locale: Locale) -> Locale {
        guard locale.language.languageCode != .english else { return locale }
        var components = Locale.Components(locale: locale)
        components.languageComponents.languageCode = .english
        components.languageComponents.script = nil
        return Locale(components: components)
    }
}

extension Date {
    /// `formatted(date:time:)` for a model (`Locale.forModels`).
    func modelText(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: .forModels))
    }
}

@MainActor
enum SummaryService {
    /// True when a summary can start by itself: the chosen on-device model is already there, or a key is set.
    /// (Nothing is downloaded behind your back.)
    static var canRunWithoutAsking: Bool {
        switch SummaryModel.current {
        case .local(let model): model.isInstalled
        case .cloud(let provider, _): !provider.requiresKey || !provider.apiKey.isEmpty
        }
    }

    /// Summarizes a note into `note.summary`: its transcript (a recording) and its own text together.
    /// `progress` receives short status texts ("Reading part 2 of 5…") while the work is running.
    /// A template only shapes the summary of a recording; notes and links keep their own short format.
    /// `onlyIfEmpty` (a summary nobody asked for, `AutoSummary`): nothing is written when a summary was written or
    /// deleted meanwhile; the call ends with `CancellationError`.
    static func summarize(_ note: Note, template: SummaryTemplate = .general, model: SummaryModel? = nil, onlyIfEmpty: Bool = false, progress: @escaping (String) -> Void = { _ in }) async throws {
        // Without timestamps: the model does not need them, and they would take up a good part of its room.
        let transcript = note.transcriptText(timestamps: false)
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let own = ((note.titleIsCustom && !title.isEmpty ? title + "\n\n" : "") + note.text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTranscript = !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let page = (note.pageText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A page, or the text read out of shared files.
        let hasArticle = (note.isLink || note.attachmentsData != nil) && !page.isEmpty
        guard hasTranscript || hasArticle || !own.isEmpty else {
            // An image or a file has no note text to read: what counts is what was read out of it.
            if note.isStored { throw SummaryError.emptyFile(isImage: note.isImage) }
            throw note.isRecording ? SummaryError.emptyTranscript : SummaryError.emptyNote
        }

        let material: String
        if hasTranscript {
            material = transcript + (own.isEmpty ? "" : "\n\nNotes the user wrote down:\n" + own)
        } else if hasArticle {
            // The start of an article says what it is about; more only makes the model slow and hungry for memory.
            let ownNotes = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            material = (title.isEmpty ? "" : title + "\n\n") + String(page.prefix(maxArticleLength)) + (ownNotes.isEmpty ? "" : "\n\nNotes the user wrote down:\n" + ownNotes)
        } else {
            material = (title.isEmpty ? "" : title + "\n\n") + note.text
        }
        let language = SummaryLanguage.forSummary(of: material)
        let chosen = model ?? .current
        let stored = note.modelContext != nil
        // A note in the inbox gets a bowl suggested along with its summary.
        let buckets = Inbox.candidates(for: note)
        // An image or a file is asked what it is as a document as well (kind, date, sender, amount).
        let isDocument = note.isStored && !hasTranscript
        // How names and terms are spelled: in the header, so every part of a long transcript and every model reads it.
        // A recording names the people invited and the known voices too, anything else only the user's list.
        let spelling = Vocabulary.promptLine(hasTranscript ? Vocabulary.terms(for: note, in: note.modelContext) : VocabularyStore.shared.terms)
        // A long meeting gets a fuller summary and the room to write it; a short one stays as it was.
        let length = hasTranscript ? SummaryLength(material: material, isRoomLimited: chosen.isRoomLimited) : .short
        let answer = try await run(
            model: chosen,
            header: (hasTranscript ? header(for: note)
                : "Date: \(note.createdAt.modelText(date: .long, time: .shortened))" + (note.url.map { "\nSource: \($0)" } ?? "")) + spelling,
            material: material, language: language,
            system: (hasTranscript ? systemPrompt(language, template: template, length: length) : notePrompt(language, isLink: note.isSaved || note.isBriefing, isDocument: !note.isLink && !note.isBriefing))
                + Inbox.promptLine(buckets) + (isDocument ? DocumentLine.prompt : ""),
            noun: hasTranscript ? "meeting" : "note", focus: hasTranscript ? template.focus : "", length: length, progress: progress
        )

        // Deleted for good while the model was working (trash emptied, removed by sync): there is nothing to write to.
        guard !stored || note.modelContext != nil else { throw CancellationError() }
        if onlyIfEmpty, note.summary != nil || note.summarizedAt != nil { throw CancellationError() }
        let (answered, bucket) = Inbox.splitProject(answer, projects: buckets)
        let (raw, document) = isDocument ? DocumentLine.split(answered) : (answered, nil)
        if let document { Documents.apply(document, to: note) }
        // Only a suggestion: the note stays in the inbox until the user takes it on. Not when it was filed meanwhile.
        // Where documents of the same sender went before says more than the model's guess.
        // A suggestion the user dropped for this entry does not come back (`BowlRejections`).
        let sender = isDocument ? Documents.suggestedBowl(for: note, in: note.modelContext) : nil
        let modelBowl = bucket.map(Projects.key).flatMap { BowlRejections.shared.contains(note: note.id, bowl: $0) ? nil : $0 }
        if note.isInInbox, let bowl = sender ?? modelBowl {
            note.suggestedProjectIDs = [bowl]
        }
        let body: String
        if hasTranscript {
            let (newTitle, text) = splitTitle(raw)
            if let newTitle, !note.titleIsCustom { note.title = newTitle }
            body = text
        } else {
            body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let (summary, tags) = splitTags(body)
        note.summary = withListMarks(summary)
        // Its tasks are offered as to-dos on the page; nothing is made without a tap.
        TodoSuggestions.offer(note)
        // Suggested tags only fill an empty tag field; tags you set yourself stay as they are.
        if note.labels.isEmpty { note.labels = tags }
        note.summaryModel = chosen.label
        note.summarizedAt = Date()
        note.updatedAt = Date()
    }

    /// Takes the summary away. `summarizedAt` stays as it is: an entry whose written summary was deleted is not
    /// summarized again by itself (`AutoSummary`), on this device or another. (An editor opened and closed on no
    /// summary leaves it nil, so the automatic summary still comes.)
    static func removeSummary(_ note: Note) {
        note.summary = nil
        note.summaryModel = nil
        note.updatedAt = Date()
    }

    /// Edit Summary ended with Done (iPhone, iPad, Mac): the text edited in place becomes the summary, trimmed; an
    /// emptied one is removed (`removeSummary`). Nothing is written when the text is the same.
    static func saveEdited(_ note: Note, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            removeSummary(note)
        } else if note.summary != trimmed {
            note.summary = trimmed
            // A change like any other: the index wakes up, and an older copy from another device does not win.
            note.updatedAt = Date()
        }
    }

    /// The model the next summary is written with, as it is named next to a finished one.
    static var modelLabel: String { SummaryModel.current.label }

    /// Runs the model, on this device or with the user's own key.
    private static func run(model: SummaryModel, header: String, material: String, language: SummaryLanguage, system: String, noun: String, focus: String, length: SummaryLength, progress: @escaping (String) -> Void) async throws -> String {
        switch model {
        case .local(let local):
            return try await summarizeLocally(local, header: header, material: material, language: language, system: system, noun: noun, focus: focus, length: length, progress: progress)
        case .cloud(let provider, let id):
            let key = provider.apiKey
            if provider.requiresKey, key.isEmpty { throw SummaryError.missingAPIKey(provider.label) }
            progress(String(localized: "Writing summary…"))
            let intro = noun == "meeting" ? "Transcript:" : "Note:"
            // iOS suspends the app in the background after a while, which cuts the connection.
            return try await ForegroundWork.retrying(waitsFirst: false) {
                try await CloudLLM.complete(
                    provider: provider,
                    apiKey: key,
                    model: id,
                    system: system,
                    user: "\(header)\n\n\(intro)\n\(material)\n\n\(languageReminder(language))"
                )
            }
        }
    }

    // MARK: - On-device

    private static let maxArticleLength = 24_000

    /// The output limit of the final on-device pass: the Apple model keeps 1,500 (its window is about 4,000 tokens
    /// in all), the downloaded ones 3,000 as before, up to 5,000 for a long meeting, whose fuller summary (up to 30
    /// key points, in German about 1.5 tokens a word) would otherwise be cut before its tasks, appointments and tags.
    /// The cloud keeps its limits: Anthropic's 4,096 holds such a summary, the others write up to their model's own.
    static func localOutputTokens(_ local: LocalModel, length: SummaryLength) -> Int {
        local == .apple ? 1_500 : length.outputTokens(base: 3_000, cap: 5_000)
    }

    /// A transcript up to this many characters is summarized in one go (roughly 5,000 tokens; the Apple model has
    /// room for about 4,000 in all, its instructions and answer included).
    static func singlePassLimit(_ model: LocalModel) -> Int { model == .apple ? 5_000 : 14_000 }
    /// Longer transcripts are cut into parts of about this size; each part is condensed into notes first.
    static func partSize(_ model: LocalModel) -> Int { model == .apple ? 4_000 : 11_000 }

    private static func summarizeLocally(_ local: LocalModel, header: String, material: String, language: SummaryLanguage, system: String, noun: String, focus: String, length: SummaryLength, progress: @escaping (String) -> Void) async throws -> String {
        let models = ModelManager.shared
        models.beginLLMUse()
        defer { models.endLLMUse() }
        let installed = local.isInstalled
        progress(installed ? String(localized: "Loading model…") : String(localized: "Downloading model…"))
        try await models.ensureLLM(local) { fraction in
            // Loading an installed model reports progress too: only a missing one is downloaded.
            progress(!installed && fraction < 1 ? String(localized: "Downloading model … \(Int(fraction * 100)) %") : String(localized: "Loading model…"))
        }
        return try await condenseAndWrite(local, header: header, transcript: material, language: language, system: system, noun: noun, focus: focus, length: length, progress: progress)
    }

    private static func condenseAndWrite(_ local: LocalModel, header: String, transcript: String, language: SummaryLanguage, system: String, noun: String, focus: String, length: SummaryLength, progress: @escaping (String) -> Void) async throws -> String {
        let limit = singlePassLimit(local)
        var material = transcript
        var isNotes = false

        // A long text: every part is condensed into notes, each part getting its share of what the final pass can
        // read, so the notes of the whole meeting reach it side by side. (Before, the notes were condensed again and
        // again until a few thousand characters were left, and a long meeting came out as short as a short one.)
        if material.count > limit {
            let parts = partPrompts(of: material, header: header, size: partSize(local))
            let tokens = SummaryLength.noteTokens(parts: parts.count, finalLimit: limit)
            var notes: [String] = []
            for (index, part) in parts.enumerated() {
                progress(String(localized: "Reading part \(index + 1) of \(parts.count)…"))
                notes.append(try await LocalLLM.shared.generate(
                    model: local,
                    system: notesPrompt(language, noun: noun, focus: focus, tokens: tokens),
                    user: part,
                    maxTokens: tokens
                ))
            }
            // Still too much for one pass (the Apple model, a very long meeting): neighbouring notes are merged, every
            // task, decision, appointment and topic kept, until they fit.
            var round = 0
            while notes.count > 1, notes.joined(separator: "\n\n").count > limit, round < 6 {
                round += 1
                let groups = SummaryLength.groups(of: notes, size: partSize(local))
                let tokens = SummaryLength.noteTokens(parts: groups.count, finalLimit: limit)
                var merged: [String] = []
                var first = 1
                for (index, group) in groups.enumerated() {
                    progress(String(localized: "Reading part \(index + 1) of \(groups.count)…"))
                    merged.append(try await LocalLLM.shared.generate(
                        model: local,
                        system: mergePrompt(language, noun: noun, focus: focus, tokens: tokens),
                        user: mergeInput(group, header: header, first: first, total: notes.count),
                        maxTokens: tokens
                    ))
                    first += group.count
                }
                notes = merged
            }
            material = notes.joined(separator: "\n\n")
            isNotes = true
        }

        progress(String(localized: "Writing summary…"))
        let intro = isNotes ? "Notes on the \(noun), in order:" : (noun == "meeting" ? "Transcript:" : "Note:")
        let user = "\(header)\n\n\(intro)\n\(material)\n\n\(languageReminder(language))"
        // Room for a long list of appointments (a date plan) and for the fuller summary of a long meeting.
        return try await LocalLLM.shared.generate(model: local, system: system, user: user, maxTokens: localOutputTokens(local, length: length))
    }

    /// What a merge reads: the notes of consecutive parts in order, numbered as the notes before the merge.
    static func mergeInput(_ group: [String], header: String, first: Int, total: Int) -> String {
        let last = first + group.count - 1
        return "\(header)\n\nNotes \(first)–\(last) of \(total), in order:\n\n" + group.joined(separator: "\n\n")
    }

    /// What the model reads of each part: who and when, so a part makes sense on its own, and the end of the part
    /// before it, so a topic running across the cut stays whole.
    static func partPrompts(of material: String, header: String, size: Int) -> [String] {
        let parts = split(material, size: size)
        return parts.enumerated().map { index, part in
            var prompt = "\(header)\n\nPart \(index + 1) of \(parts.count):\n\n"
            if index > 0 {
                let tail = parts[index - 1].suffix(size / 10)
                // From a line start where there is one, so the repeated piece does not begin in mid-sentence.
                let start = tail.firstIndex(of: "\n").map { tail.index(after: $0) } ?? tail.startIndex
                prompt += "End of the previous part, only for context:\n\(tail[start...])\n\nThis part:\n"
            }
            return prompt + part
        }
    }

    /// Cuts at line breaks so no sentence is split in the middle.
    private static func split(_ text: String, size: Int) -> [String] {
        var parts: [String] = []
        var current = ""
        for rawLine in text.components(separatedBy: "\n") {
            // A single endless line (a page without line breaks) is cut hard, so a part never gets huge.
            var lines: [String] = []
            var rest = Substring(rawLine)
            while rest.count > size {
                lines.append(String(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            lines.append(String(rest))
            for line in lines {
                if !current.isEmpty, current.count + line.count + 1 > size {
                    parts.append(current)
                    current = ""
                }
                current += (current.isEmpty ? "" : "\n") + line
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func languageReminder(_ language: SummaryLanguage) -> String {
        "Write your answer in \(language.name)."
    }

    /// `tokens`: the room of the notes. Below the most a part ever had (700) the model is told how many words fit, so
    /// the notes end before the limit cuts them off.
    static func notesPrompt(_ language: SummaryLanguage, noun: String, focus: String = "", tokens: Int = SummaryLength.noteTokenRange.upperBound) -> String {
        """
        You take notes on one part of a \(noun == "meeting" ? "meeting transcript" : "long note"). The text may come from automatic speech recognition and contain errors.
        Write concise bullet notes in \(language.name): topics, decisions, action items with the responsible person, names, numbers and dates. Keep every appointment with its full date, time and place, start it with "APPOINTMENT:".\(noun == "meeting" ? " Start every decision with \"DECISION:\" and every task with \"TASK:\", then the responsible person and the due date if they are named." : "")
        Only use what is in the text. No introduction and no conclusion.
        The text is in \(language.sourceName); write the notes in \(language.name) only.\(focus.isEmpty ? "" : "\n" + focus)\(wordLimitLine(tokens))
        """
    }

    /// Merges the notes on consecutive parts of a long meeting (or note) into fewer notes without losing its detail:
    /// the marked tasks, decisions and appointments word for word, every topic in its order.
    static func mergePrompt(_ language: SummaryLanguage, noun: String, focus: String = "", tokens: Int = SummaryLength.noteTokenRange.upperBound) -> String {
        """
        You combine the notes on consecutive parts of a long \(noun == "meeting" ? "meeting" : "note") into one set of bullet notes in \(language.name).
        Keep every line that starts with "TASK:", "DECISION:" or "APPOINTMENT:" word for word, with its person, date, time and place.
        Keep every topic, in the order it came up, with its facts, names, numbers and dates; shorten only the discussion around them. Do not turn the notes into a short summary, and do not drop the later topics.
        Only use what is in the notes. No introduction and no conclusion.
        Write the notes in \(language.name) only.\(focus.isEmpty ? "" : "\n" + focus)\(wordLimitLine(tokens))
        """
    }

    private static func wordLimitLine(_ tokens: Int) -> String {
        tokens < SummaryLength.noteTokenRange.upperBound ? "\nKeep the notes under about \(SummaryLength.words(forTokens: tokens)) words." : ""
    }

    /// A saved page is only summarized: a page never gives the user tasks (`isLink`).
    static func notePrompt(_ language: SummaryLanguage, isLink: Bool, isDocument: Bool = false) -> String {
        let intro = isLink
            ? "You summarize \(isDocument ? "something the user saved: a document, a screenshot or a text shared from another app. Text read from images may contain recognition mistakes" : "a web page the user saved"). Write the whole summary in \(language.name) and in no other language, even though these instructions are in English.\nOnly use what is on the page. Do not write tasks or to-dos: a page is read, not worked on."
            : "You summarize a personal note. The note is written in \(language.sourceName). Write the whole summary in \(language.name) and in no other language, even though these instructions are in English.\nThe note may come from dictation and contain recognition mistakes; silently fix obvious ones. Only use what is in the note."
        let tasks = isLink ? "" : """

        ## \(language.headings.actionItems)
        - [ ] <a concrete task from the note> – <due date as YYYY-MM-DD, only if a date or deadline is named>
        (omit this heading if there are none; leave out the date when none is named; a task is never also listed under "\(SummaryEvents.heading(language.code))")

        """
        // A web page never gives appointments; a note, a file (a date plan as a PDF) or shared text does.
        let events = isLink && !isDocument ? "" : "\n" + eventsSection(language, source: isLink ? "document" : "note") + "\n"
        return """
        \(intro)

        Reply in exactly this format (Markdown), with all headings in \(language.name):

        ## \(language.headings.summary)
        <1–3 sentences>

        ## \(language.headings.keyPoints)
        - … (omit if the \(isLink ? "page" : "note") is very short)
        \(tasks)\(events)
        TAGS: <3 to 5 short keywords in \(language.name), separated by commas, without # signs>
        """
    }

    /// `length`: how much was said. A short meeting (the default) gets the prompt it always had; a longer one asks
    /// for more sentences and points that cover the whole meeting, in the same sections.
    static func systemPrompt(_ language: SummaryLanguage, template: SummaryTemplate = .general, length: SummaryLength = .short) -> String {
        let long = !length.isShort
        let sentences = length.summarySentences
        let keyPoints = length.keyPoints.map {
            "- <\($0.lowerBound)–\($0.upperBound) points in all: every topic of the meeting from beginning to end, in the order it came up, each with what was said or found and its figures, names and dates; begin each point with its topic in **bold**>"
        } ?? "- …"
        let sectionHint = long ? "omit if nothing fits; otherwise every point that fits, from the whole meeting" : "omit if nothing fits"
        let lengthLine = long
            ? "\nThis meeting is long (about \(length.minutes) minutes of talk), so its summary is longer than that of a short one: cover the whole meeting from beginning to end, not only its start, and leave out no decision and no task."
            : ""
        let sections = template.sections.map { $0.map { "## <\"\($0)\" in \(language.name)>\n- … (\(sectionHint))" }.joined(separator: "\n\n") } ?? """
        ## \(language.headings.keyPoints)
        \(keyPoints)

        ## \(language.headings.decisions)
        - <what was decided or agreed, one line each> (keep this heading; if nothing was decided, write one line saying so)
        """
        return """
        You summarize meeting transcripts. The meeting was held in \(language.sourceName). Write the whole summary in \(language.name) and in no other language, even though these instructions are in English.
        The transcript comes from automatic speech recognition and may contain errors; silently fix obvious recognition mistakes.
        Only use what is in the transcript; never invent tasks, owners, dates or decisions. A task is something a person committed to or was asked to do, not an idea or a topic. Resolve relative dates like "next Friday" from the meeting's "Date".
        If you are given notes, every line marked TASK:, DECISION: or APPOINTMENT: belongs in the matching section, without that mark.\(template.focus.isEmpty ? "" : "\n" + template.focus)\(lengthLine)

        Reply in exactly this format (Markdown). Keep the word "TITLE:" as written, everything after it and all headings are in \(language.name):
        TITLE: <short, concise title, at most 6 words>

        ## \(language.headings.summary)
        <\(sentences.lowerBound)–\(sentences.upperBound) sentences\(long ? ": what the meeting was for, its main topics in the order they came up, and what came out of it" : "")>

        \(sections)

        ## \(language.headings.actionItems)
        - [ ] <a concrete task from the transcript, as a short instruction that is clear on its own> – <owner> – <deadline as YYYY-MM-DD, if one was named>
        (one line for every task a person took on ("I'll do …", "can you …" – "yes"), also small ones; omit this heading if there are none. The owner is the person who takes the task on: the speaker who said they will do it, or the one who was asked and agreed, written as the transcript names them (a name from "Participants" or "Invited"). A task for the person who recorded, see "Recorded by", gets that name as owner. The deadline is the day the task is due, worked out from the meeting's "Date" ("next Friday", "end of the month", "by 3 December"), not the day of the meeting unless it is due that day; leave out the owner or the deadline only when they really are not clear, never write a placeholder)

        \(eventsSection(language, source: "meeting"))

        TAGS: <3 to 5 short keywords in \(language.name), separated by commas, without # signs>
        """
    }

    /// The appointments section of every prompt but a web page's (`SummaryEvents` reads it): one line per
    /// appointment with a concrete date, in a fixed form the app reads, every one of a long plan.
    static func eventsSection(_ language: SummaryLanguage, source: String) -> String {
        """
        ## \(SummaryEvents.heading(language.code))
        - <title> | <when> | <place> | <other details>
        (omit this heading if the \(source) names no appointment. One line for every appointment, meeting, event, class, trip or holiday period the \(source) gives a concrete date for, also when there are dozens: list them all, in order, none left out or merged; two on the same day are two lines. Never invent one, and nothing without a date: headings, a "Stand:"/"as of" date or the date the \(source) was written are no appointments. A deadline to hand in or pay something is a task, not an appointment, and is never in both lists.
        <when>: YYYY-MM-DD HH:MM–HH:MM, or YYYY-MM-DD HH:MM when only the start is named, or YYYY-MM-DD alone when no time is named (all day); several days: YYYY-MM-DD HH:MM – YYYY-MM-DD HH:MM, or YYYY-MM-DD – YYYY-MM-DD all day. Work out the full date: a two-digit year "03.01.27" is 2027-01-03, "Sa.,03.-04.04.27" is 2027-04-03 – 2027-04-04, "von 22.03 bis 02.04.27" is 2027-03-22 – 2027-04-02, a day without a year is the next such day after the \(source == "meeting" ? "meeting's" : "note's") "Date", relative days ("next Tuesday") are counted from that "Date". "10 Uhr bis 13 Uhr" is 10:00–13:00, "9 Uhr bis So. 16 Uhr" ends at 16:00 on that Sunday.
        <place>: only a place the \(source) names for it (usually the last part after a comma, "in Hude" is Hude), written exactly as given, abbreviations like "WST" unchanged; leave it empty when none is named. <other details>: names, "with picnic" and the like, else empty. Keep the " | " between the parts.)
        """
    }

    private static func header(for meeting: Note) -> String {
        var header = "Date: \(meeting.createdAt.modelText(date: .long, time: .shortened))\nDuration: \(meeting.duration.fixedDurationText)"
        let names = meeting.speakers.map(\.name)
        if !names.isEmpty {
            header += "\nParticipants: \(names.joined(separator: ", "))"
        }
        // The people of the calendar appointment the meeting was recorded for: the right spelling of their names.
        let invited = MeetingLinks.attendees(for: meeting)
        if !invited.isEmpty {
            header += "\nInvited: \(invited.joined(separator: ", "))"
        }
        if let me = AppSettings.myName {
            header += "\nRecorded by: \(me)"
        }
        return header
    }

    /// Small models sometimes drop the "- " of a task line; without it the task would not tick.
    static func withListMarks(_ summary: String) -> String {
        summary.components(separatedBy: "\n").map { line in
            line.hasPrefix("[ ]") || line.hasPrefix("[x]") ? "- " + line : line
        }.joined(separator: "\n")
    }

    /// Takes the "TAGS: a, b, c" line off the end of an answer.
    private static func splitTags(_ text: String) -> (String, [String]) {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TAGS:") }) else {
            return (text, [])
        }
        let line = lines.remove(at: index).trimmingCharacters(in: .whitespaces)
        let tags = line.dropFirst(5).split(whereSeparator: { ",;".contains($0) })
            .map { Note.cleanTag(String($0)) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = tags.filter { seen.insert($0.lowercased()).inserted }.prefix(5)
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), Array(unique))
    }

    private static func splitTitle(_ text: String) -> (String?, String) {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let first = lines.first else { return (nil, text) }
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        for prefix in ["TITEL:", "TITLE:", "Titel:", "Title:"] where trimmed.hasPrefix(prefix) {
            lines.removeFirst()
            let title = trimmed.dropFirst(prefix.count)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"*#"))
            return (title.isEmpty ? nil : title, lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (nil, text)
    }

    // MARK: - Enhance

    /// Rewrites the text of a plain note in place: fixes mistakes, gives it structure, marks tasks as checkboxes
    /// and fills an empty tag field. Returns the text from before, for undo.
    static func enhance(_ note: Note, model: SummaryModel? = nil, progress: @escaping (String) -> Void = { _ in }) async throws -> String {
        let original = note.text
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SummaryError.emptyNote }
        let language = SummaryLanguage.detect(in: text)
        let system = enhancePrompt(language)
        let user = "Note:\n\(text)\n\n\(languageReminder(language))"
        let stored = note.modelContext != nil
        let raw: String
        var truncated = false
        switch model ?? .current {
        case .local(let local):
            // The whole note has to fit in one pass: parts would come back as notes, not as the note.
            guard text.count <= singlePassLimit(local) else { throw SummaryError.tooLongToEnhance }
            let models = ModelManager.shared
            models.beginLLMUse()
            defer { models.endLLMUse() }
            let installed = local.isInstalled
            progress(installed ? String(localized: "Loading model…") : String(localized: "Downloading model…"))
            try await models.ensureLLM(local) { fraction in
                progress(!installed && fraction < 1 ? String(localized: "Downloading model … \(Int(fraction * 100)) %") : String(localized: "Loading model…"))
            }
            progress(String(localized: "Enhancing note…"))
            raw = try await LocalLLM.shared.generate(model: local, system: system, user: user, maxTokens: enhanceTokenLimit(text))
        case .cloud(let provider, let id):
            let key = provider.apiKey
            if provider.requiresKey, key.isEmpty { throw SummaryError.missingAPIKey(provider.label) }
            progress(String(localized: "Enhancing note…"))
            let answer = try await ForegroundWork.retrying(waitsFirst: false) {
                try await CloudLLM.completion(provider: provider, apiKey: key, model: id, system: system, user: user)
            }
            raw = answer.text
            truncated = answer.truncated
        }
        guard !stored || note.modelContext != nil else { throw CancellationError() }
        let (body, tags) = splitTags(withoutCodeFence(raw))
        let enhanced = withListMarks(body).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !enhanced.isEmpty else { throw SummaryError.emptyResponse }
        // The result replaces the note: one that ends in the middle would cost the rest of it.
        guard !truncated, !isCutShort(enhanced, original: text) else { throw SummaryError.truncated }
        // Typing went on meanwhile: the user's text wins.
        guard note.text == original else { throw SummaryError.noteChanged }
        note.text = enhanced
        if note.labels.isEmpty { note.labels = tags }
        note.updatedAt = Date()
        return original
    }

    /// Room for the whole note and its marks; a token is about three characters, less in German.
    static func enhanceTokenLimit(_ text: String) -> Int { min(8_000, text.count / 2 + 600) }

    /// An enhanced note keeps every fact, so it is about as long as the note. Much shorter: the model ran out of
    /// room or summarized. Short notes are left alone, a few words can shrink a lot.
    static func isCutShort(_ enhanced: String, original: String) -> Bool {
        original.count >= 400 && enhanced.count * 2 < original.count
    }

    static func enhancePrompt(_ language: SummaryLanguage) -> String {
        """
        You improve a personal note. The note is written in \(language.name). Write the improved note in \(language.name) only, even though these instructions are in English.
        - Fix spelling, grammar and punctuation, and silently fix obvious dictation mistakes.
        - Keep the meaning, every fact, name, number and date, and the author's voice. Do not summarize, leave nothing out and add nothing new.
        - Give it structure: short paragraphs, "- " lists for enumerations, and "## " headings only when the note covers several topics.
        - Write every concrete task (something the author has to do) as its own line "- [ ] <task>". Keep existing "- [ ]" and "- [x]" lines.
        - Use only these marks: "## ", "- ", "1. ", "- [ ] ", "- [x] ", "**bold**". No introduction, no comment, no code block.

        After the note, as the very last line:
        TAGS: <3 to 5 short keywords in \(language.name), separated by commas, without # signs>
        """
    }

    /// Some models wrap their answer in ``` although asked not to.
    private static func withoutCodeFence(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
