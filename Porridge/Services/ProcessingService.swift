import Foundation
import Observation
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

/// Serial queue that turns recordings into transcripts and notes into summaries. It outlives every screen.
@MainActor
@Observable
final class ProcessingService {
    enum Job: Hashable {
        /// A recording that gets a transcript with speakers (`Note.audioFileName`).
        case transcript(UUID)
        /// Dictation audio that is appended to the text of the note (`Note.pendingAudioFileName`).
        case note(UUID)
        /// A saved web link: load the page, then (optionally) summarize it.
        case link(UUID, summarize: Bool)
        /// The summary somebody asked for, in the note or with its template.
        /// `model` is nil for the default.
        case summary(UUID, SummaryTemplate, SummaryModel?)
        /// A plain note whose own text is rewritten by AI (`SummaryService.enhance`).
        case enhance(UUID, SummaryModel?)
        /// A note with attachments: read the text in its images and PDFs, then summarize it.
        case attachment(UUID)
        /// The summary of an incoming entry nobody asked for (`AutoSummary`).
        case autoSummary(UUID)

        var id: UUID {
            switch self {
            case .transcript(let id), .note(let id), .link(let id, _), .summary(let id, _, _), .enhance(let id, _), .attachment(let id), .autoSummary(let id): id
            }
        }

        /// What is done, without the options: two of a kind for one note are the same work.
        var kind: Int {
            switch self {
            case .transcript: 0
            case .note: 1
            case .link: 2
            case .summary: 3
            case .enhance: 4
            case .attachment: 5
            case .autoSummary: 6
            }
        }
    }

    /// Human readable progress per note id.
    private(set) var stages: [UUID: String] = [:]
    /// Notes whose requested summary is waiting or being written.
    private(set) var summarizing: Set<UUID> = []
    /// The model chosen for a summary that is waiting or being written, when it is not the default.
    private(set) var summaryModels: [UUID: SummaryModel] = [:]
    /// Why a summary failed, until the note has shown it (its screen may have been closed by then).
    private(set) var summaryErrors: [UUID: String] = [:]
    /// Notes whose text is waiting to be enhanced or being enhanced.
    private(set) var enhancing: Set<UUID> = []
    /// Why enhancing failed, until the note has shown it.
    private(set) var enhanceErrors: [UUID: String] = [:]
    /// The text before the last enhance, while this app runs: undo applies only while the enhanced text is unchanged.
    private(set) var enhanceUndo: [UUID: EnhanceUndo] = [:]

    struct EnhanceUndo: Equatable {
        let original: String
        let enhanced: String
    }

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var running: Job?
    @ObservationIgnored private var autoAttempts = AutoSummary.Attempts()
    @ObservationIgnored private var sweepTask: Task<Void, Never>?
    /// Renamed speakers wait here a moment for more renames before the summary is written again (`SummaryRefresh`).
    @ObservationIgnored private var refreshTasks: [UUID: Task<Void, Never>] = [:]
    /// The documents read before this version got their first guess in this launch (`Documents.backfill`).
    @ObservationIgnored private var didBackfillDocuments = false

    init(container: ModelContainer) {
        self.container = container
    }

    private var context: ModelContext { container.mainContext }

    func enqueue(_ job: Job) {
        // The same kind of work for the same note is asked for once; another kind waits its turn.
        guard !queue.contains(where: { $0.id == job.id && $0.kind == job.kind }), running.map({ $0.id == job.id && $0.kind == job.kind }) != true else { return }
        queue.append(job)
        // A transcription is this device's work from now on: never released at launch by another device's rule.
        if job.kind == 0 || job.kind == 1 { StuckWork.markStarted(job.id) }
        if stages[job.id] == nil { stages[job.id] = String(localized: "Waiting…") }
        if case .summary(_, let template, let model) = job {
            summarizing.insert(job.id)
            summaryModels[job.id] = model
            // A new summary after a rename of the speakers takes the same template (`SummaryRefresh`).
            SummaryRefresh.rememberTemplate(template.id, for: job.id)
        }
        if case .enhance = job { enhancing.insert(job.id) }
        runIfNeeded()
    }

    func clearSummaryError(_ id: UUID) {
        summaryErrors[id] = nil
    }

    func clearEnhanceError(_ id: UUID) {
        enhanceErrors[id] = nil
    }

    /// Whether the note still shows the text of its last enhance, so undo can bring back the original.
    func canUndoEnhance(_ note: Note) -> Bool {
        enhanceUndo[note.id]?.enhanced == note.text
    }

    /// Asked of the note's page before an enhance is undone, so typing still on its way to the note is handed over
    /// first (the undo then rightly does nothing). The object is the note's id.
    static let willUndoEnhance = Notification.Name("ProcessingService.willUndoEnhance")

    /// The note's text is the enhanced one now: the original is kept, and the one undo toast offers it back (on the
    /// Mac ⌘Z too), from wherever the user is by then.
    func enhanced(_ note: Note, original: String, toast: UndoToast = .shared) {
        enhanceUndo[note.id] = EnhanceUndo(original: original, enhanced: note.text)
        let title = note.displayTitle
        toast.offer(String(localized: "Enhanced “\(title)”"), systemImage: "wand.and.stars") { [weak self, weak note] in
            guard let self, let note else { return }
            NotificationCenter.default.post(name: Self.willUndoEnhance, object: note.id)
            self.undoEnhance(note)
        }
    }

    /// Puts back the text from before the last enhance.
    func undoEnhance(_ note: Note) {
        guard let undo = enhanceUndo[note.id], undo.enhanced == note.text else { return }
        note.text = undo.original
        note.updatedAt = Date()
        enhanceUndo[note.id] = nil
        save()
    }

    /// Picks up recordings that were interrupted (app killed while transcribing).
    func resumePending() {
        let fetched = try? context.fetch(FetchDescriptor<Note>())
        let notes = fetched ?? []
        // Recordings whose deleting a crash cut short after the save (`AudioRetention.deleteAfterSave`): only with a
        // fetch that worked, never in the unit tests' host.
        if let fetched, !RecordingCleanup.isTestHost {
            AudioRetention.finishInterruptedDeletes(referenced: Set(fetched.flatMap(\.storedFileNames)))
        }
        // Only a recording in the folder on this device was made here and is this device's work. One in iCloud
        // belongs to a note that was done before; another device may be the one working on it now.
        for note in notes where [.recorded, .transcribing].contains(note.status) && AudioStore.isLocal(note.audioFileName) && note.pendingAudioFileName == nil {
            enqueue(.transcript(note.id))
        }
        // Nothing left to work on (the file is gone): such a note would wait forever and never sync. Only what this
        // device took on, or another device's after a long while (`StuckWork`): that device may still be at it.
        var released = false
        let startedHere = StuckWork.startedHere()
        for note in notes where !note.isLink && note.attachmentsData == nil {
            let pendingLost = note.pendingAudioFileName != nil && !AudioStore.exists(note.pendingAudioFileName)
            let stuck = [.recorded, .transcribing].contains(note.status) && !AudioStore.isLocal(note.audioFileName) && !AudioStore.exists(note.pendingAudioFileName)
            guard pendingLost || stuck, StuckWork.mayRelease(note, startedHere: startedHere.contains(note.id.uuidString)) else { continue }
            if pendingLost { note.pendingAudioFileName = nil }
            if note.segments.isEmpty, note.text.isEmpty, note.audioFileName == nil {
                note.status = .failed
                note.errorMessage = ASRPipelineError.missingAudio.localizedDescription
            } else {
                note.status = .ready
                // Its recording was never transcribed: the mark keeps it on every device (`AudioRetention`) until a
                // transcript replaces the live one.
                if stuck, note.audioFileName != nil { note.errorMessage = AudioRetention.liveTranscriptOnly }
            }
            released = true
        }
        if released { save() }
        for note in notes where AudioStore.exists(note.pendingAudioFileName) {
            enqueue(.note(note.id))
        }
        // Once: files an earlier version could not read (Word, OpenDocument, rich text) are read again, so the search
        // and the chat find what is in them.
        if !UserDefaults.standard.bool(forKey: "documentsReadAgain") {
            UserDefaults.standard.set(true, forKey: "documentsReadAgain")
            var forgotten = false
            for note in notes where note.attachmentsData != nil && !note.isDeleted && !note.isRecording && note.pageText == "" {
                note.pageText = nil
                forgotten = true
            }
            if forgotten { save() }
        }
        // Attachments whose text was not read yet (the app was closed before it got to them).
        for note in notes where note.attachmentsData != nil && !note.isDeleted && !note.isRecording
            && (note.pageText == nil || note.status == .recorded) {
            enqueue(.attachment(note.id))
        }
        // Links whose page was not loaded yet (the app was closed before it got to them).
        for note in notes where note.isLink && !note.isDeleted && note.status != .failed && (note.pageText == nil || note.status == .recorded) {
            enqueue(.link(note.id, summarize: true))
        }
        AutoSummary.pruneOrigins(keeping: notes)
        StuckWork.prune(keeping: notes)
        // Recordings of transcribed notes from before `AudioRetention`: the question once per device, a while later.
        RecordingCleanup.start(container: container, processing: self)
        summarizeIncoming()
    }

    // MARK: - Summaries of incoming entries

    /// Queues the summary of every incoming entry that is due (`AutoSummary.isDue`). Called at launch, when the app
    /// comes to the front, and when the notes change (new entries, sync): cheap when nothing is due.
    func summarizeIncoming() {
        // Looked at again from time to time: a failed one is retried, another device's entry may be due to catch up,
        // a model may have arrived.
        if sweepTask == nil {
            sweepTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AutoSummary.retryDelay))
                guard !Task.isCancelled else { return }
                self?.sweepTask = nil
                self?.summarizeIncoming()
            }
        }
        // Files read before documents were looked at (or synced from a device that does not read them) get their
        // first guess, once per launch.
        if !didBackfillDocuments {
            didBackfillDocuments = true
            Documents.backfill(in: context)
            // PDF files replaced by a new version, once every device had the time to sync the new name.
            DocumentFiles.purgeReplaced(in: context)
        }
        guard AppSettings.summarizeIncoming, SummaryService.canRunWithoutAsking else { return }
        let notes = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.summary == nil && $0.summarizedAt == nil && $0.deletedAt == nil }))) ?? []
        let origins = AutoSummary.origins()
        for note in notes where autoAttempts.mayTry(note.id) && AutoSummary.isDue(note, isOrigin: origins.contains(note.id.uuidString)) {
            enqueue(.autoSummary(note.id))
        }
    }

    /// Right after an entry's content arrived (page loaded, text read, transcript done).
    private func summarizeIfIncoming(_ note: Note) {
        guard AppSettings.summarizeIncoming, SummaryService.canRunWithoutAsking, autoAttempts.mayTry(note.id),
              AutoSummary.isDue(note, isOrigin: AutoSummary.isOrigin(note.id)) else { return }
        enqueue(.autoSummary(note.id))
    }

    private func processAutoSummary(_ id: UUID) async {
        // Checked again: it may have been summarized, edited or deleted while it waited.
        guard let note = fetchNote(id), SummaryService.canRunWithoutAsking,
              AutoSummary.isDue(note, isOrigin: AutoSummary.isOrigin(id)) else { return }
        stages[id] = String(localized: "Summarizing…")
        do {
            try await SummaryService.summarize(note, onlyIfEmpty: true) { [weak self] status in self?.stages[id] = status }
            autoAttempts.succeeded(id)
            AutoSummary.clearOrigin(id)
            SummaryRefresh.recordWritten(id, summary: note.summary)
            save()
        } catch is CancellationError {
            // Gone, or summarized or edited meanwhile: nothing to do.
        } catch {
            // No model, no connection, no answer: quietly again later (`AutoSummary.retryDelay`).
            autoAttempts.failed(id)
        }
    }

    private func runIfNeeded() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            while !queue.isEmpty {
                let job = queue.removeFirst()
                running = job
                await withBackgroundTime {
                    switch job {
                    case .transcript(let id): await processTranscript(id)
                    case .note(let id): await processNote(id)
                    case .link(let id, let summarize): await processLink(id, summarize: summarize)
                    case .summary(let id, let template, let model): await processSummary(id, template: template, model: model)
                    case .enhance(let id, let model): await processEnhance(id, model: model)
                    case .attachment(let id): await processAttachments(id)
                    case .autoSummary(let id): await processAutoSummary(id)
                    }
                }
                running = nil
                // Another job for this note may still wait: its marks stay.
                let waiting = queue.filter { $0.id == job.id }
                stages[job.id] = waiting.isEmpty ? nil : String(localized: "Waiting…")
                if !waiting.contains(where: { $0.kind == 3 }) {
                    summarizing.remove(job.id)
                    summaryModels[job.id] = nil
                }
                if !waiting.contains(where: { $0.kind == 4 }) { enhancing.remove(job.id) }
            }
            isRunning = false
        }
    }

    // MARK: - Recordings with a transcript

    private func processTranscript(_ id: UUID) async {
        guard let meeting = fetchNote(id) else { return }
        guard let fileName = meeting.audioFileName, AudioStore.isObtainable(fileName) else {
            meeting.status = .failed
            meeting.errorMessage = ASRPipelineError.missingAudio.localizedDescription
            save()
            return
        }
        if !AudioStore.exists(fileName) {
            // In iCloud only ("Detect Speakers Again" on another device than the one it was recorded on).
            stages[id] = String(localized: "Downloading recording…")
            do {
                try await AudioStore.download(fileName)
            } catch {
                guard exists(id) else { return }
                meeting.status = .failed
                meeting.errorMessage = error.localizedDescription
                save()
                return
            }
            guard exists(id) else { return }
        }
        meeting.status = .transcribing
        meeting.errorMessage = nil
        save()

        do {
            try await transcribe(meeting, fileName: fileName, stageID: id)
            // A new transcript is a change: without this an older copy from another device would win over it.
            meeting.updatedAt = Date()
        } catch {
            guard exists(id) else { return }
            meeting.status = .failed
            meeting.errorMessage = error.localizedDescription
        }
        // Checked: the recording goes only once the transcript is stored.
        let saved = trySave()
        releaseRecording(meeting, saved: saved)
        // Imported audio is summarized by itself; the user's own recordings when asked.
        summarizeIfIncoming(meeting)
    }

    /// The recording of a note whose transcript was just stored is deleted unless it is still needed or "Keep Audio"
    /// is on (`AudioRetention`).
    private func releaseRecording(_ note: Note, saved: Bool) {
        AudioRetention.releaseAfterTranscript(
            note, facts: AudioRetention.facts(of: note, hasMoreWork: hasAudioWork(note.id), isSaved: saved),
            save: { try context.save() })
    }

    /// Another transcription of the note waits (the one running is the caller's).
    private func hasAudioWork(_ id: UUID) -> Bool {
        queue.contains { $0.id == id && ($0.kind == 0 || $0.kind == 1) }
    }

    /// Fills `meeting` with the transcript and speakers of the recording.
    private func transcribe(_ meeting: Note, fileName: String, stageID id: UUID) async throws {
        #if DEBUG
        // `-transcriptStub YES`, on test data only: a fixed transcript instead of the speech model (UI checks).
        if UserDefaults.standard.bool(forKey: "transcriptStub"), CloudKeyValue.isTestData {
            stages[id] = String(localized: "Transcribing…")
            try await Task.sleep(for: .milliseconds(800))
            try stillThere(meeting, id)
            meeting.segments = [TranscriptSegment(speakerId: nil, start: 0, end: 4, text: "This is the stand-in transcript of a test recording.")]
            meeting.speakers = []
            meeting.speakerMode = .none
            meeting.errorMessage = nil
            meeting.duration = AudioStore.audioInfo(for: fileName)?.duration ?? 4
            meeting.status = .ready
            return
        }
        #endif
        stages[id] = String(localized: "Preparing audio…")
        let splitChannels = meeting.speakerMode == .channels
        // The Mac's sound of a call: the user's microphone and the others are recognized each on its own, and the
        // others' voices are told apart on their channel alone.
        let systemAudio = splitChannels && SystemAudioMix.isSystemAudio(inputName: meeting.inputName)
        let source = AudioStore.url(for: fileName)
        let prepared = try await Task.detached(priority: .userInitiated) {
            try AudioPreprocessor.prepare(
                source: source, measureChannels: splitChannels, keepRightChannel: systemAudio, keepLeftChannel: systemAudio)
        }.value
        defer { prepared.removeFiles() }

        stages[id] = String(localized: "Loading speech model…")
        try await ModelManager.shared.ensureASR()
        stages[id] = String(localized: "Transcribing…")
        // The names and terms this recording may hold: the user's list, the people invited, the known voices. A part
        // recorded later is a scratch note: its meeting knows the appointment.
        let terms = Vocabulary.terms(for: fetchNote(id) ?? meeting, in: context)
        // An invited person's first name alone is respelled with more care ("mark" is a word too).
        let firstNames = Vocabulary.bareFirstNames(for: fetchNote(id) ?? meeting, in: context)
        let output: TranscriptionOutput
        var channelIds: [String]?
        if systemAudio, let leftURL = prepared.leftURL, let rightURL = prepared.rightURL, let energy = prepared.channelEnergy {
            let language = AppSettings.language
            let mine = try await TranscriptionEngine.shared.transcribe(leftURL, language: language, terms: terms)
            try stillThere(meeting, id)
            let others = try await TranscriptionEngine.shared.transcribe(rightURL, language: language, terms: terms)
            // The others from the loudspeaker, picked up by the microphone, are no words of the user.
            let kept = SpeakerAssigner.droppingEcho(left: mine.words, right: others.words, energy: energy)
            let merged = SpeakerAssigner.mergeChannels(left: kept, right: others.words)
            channelIds = merged.ids
            let text = merged.words.isEmpty
                ? [mine.text, others.text].filter { !$0.isEmpty }.joined(separator: " ")
                : merged.words.map(\.text).joined(separator: " ")
            output = TranscriptionOutput(text: text, words: merged.words)
        } else {
            output = try await TranscriptionEngine.shared.transcribe(prepared.monoURL, language: AppSettings.language, terms: terms)
        }
        try stillThere(meeting, id)

        var speakers = meeting.speakers
        // What the speakers were called when this pass took them: a name given while speakers are detected is kept.
        let taken = speakers
        var mode = meeting.speakerMode
        var diagnostics: String?
        var speakerIds: [String?] = output.words.map { _ in nil }
        // The people invited to the meeting's appointment cap the voices speaker detection may find. A part recorded
        // later is a scratch note: its meeting knows the appointment.
        let invited = MeetingLinks.attendees(for: fetchNote(id) ?? meeting).count

        if let energy = prepared.channelEnergy {
            speakerIds = channelIds ?? SpeakerAssigner.byChannel(output.words, energy: energy)
            for (index, channelID) in [SpeakerAssigner.leftChannelID, SpeakerAssigner.rightChannelID].enumerated()
            where !speakers.contains(where: { $0.id == channelID }) {
                speakers.append(Speaker(id: channelID, name: SpeakerName.numbered(index + 1), colorIndex: index))
            }
            if SystemAudioMix.isSystemAudio(inputName: meeting.inputName), AppSettings.speakerDetectionEnabled,
               SystemAudioMix.splitsOthers(speakers.first(where: { $0.id == SpeakerAssigner.rightChannelID })) {
                // The Mac's sound may carry several people: told apart by speaker detection, the user stays on the left.
                stages[id] = String(localized: "Detecting speakers…")
                do {
                    try await ModelManager.shared.ensureDiarizer()
                    let diarization = try await TranscriptionEngine.shared.diarize(
                        prepared.rightURL ?? prepared.monoURL,
                        maxSpeakers: SpeakerAssigner.maxSpeakers(invited: invited, othersOnly: prepared.rightURL != nil))
                    let split = SpeakerAssigner.splitChannel(
                        output.words, ids: speakerIds, channel: SpeakerAssigner.rightChannelID,
                        segments: diarization.segments, voices: diarization.voices)
                    if !split.added.isEmpty {
                        speakerIds = split.ids
                        if let index = speakers.firstIndex(where: { $0.id == SpeakerAssigner.rightChannelID }),
                           speakers[index].name == SpeakerName.others {
                            speakers[index].name = SpeakerName.numbered(2)
                        }
                        for sid in split.added where !speakers.contains(where: { $0.id == sid }) {
                            speakers.append(Speaker(id: sid, name: SpeakerName.numbered(speakers.count + 1), colorIndex: speakers.count))
                        }
                    }
                } catch {
                    diagnostics = String(localized: "Speaker detection failed: \(error.localizedDescription)")
                }
            }
            // Live heard more voices on the Mac's sound ("Speaker 2", `LiveTranscript.store`), this pass one: the
            // others are "Others" again.
            if SystemAudioMix.isSystemAudio(inputName: meeting.inputName),
               !speakerIds.contains(where: { $0?.hasPrefix(SpeakerAssigner.rightChannelID + ".") == true }),
               let index = speakers.firstIndex(where: { $0.id == SpeakerAssigner.rightChannelID }),
               speakers[index].profileID == nil, speakers[index].name == SpeakerName.numbered(2) {
                speakers[index].name = SpeakerName.others
            }
        } else if AppSettings.speakerDetectionEnabled, !output.words.isEmpty {
            stages[id] = String(localized: "Detecting speakers…")
            do {
                try await ModelManager.shared.ensureDiarizer()
                let segments = try await TranscriptionEngine.shared.diarize(
                    prepared.monoURL, maxSpeakers: SpeakerAssigner.maxSpeakers(invited: invited, othersOnly: false)).segments
                let assignment = SpeakerAssigner.byDiarization(output.words, segments: segments)
                // A single voice is kept too, so it can be recognized or named like any other.
                diagnostics = assignment.speakers.isEmpty
                    ? String(localized: "Speaker detection found no speech (\(segments.count) segments).") : nil
                if !assignment.speakers.isEmpty {
                    speakerIds = assignment.ids
                    speakers = assignment.speakers.enumerated().map { index, sid in
                        speakers.first(where: { $0.id == sid })
                            ?? Speaker(id: sid, name: SpeakerName.numbered(index + 1), colorIndex: index)
                    }
                    mode = .diarized
                } else {
                    speakers = []
                    mode = .none
                }
            } catch {
                // Speaker detection is optional; keep the plain transcript.
                diagnostics = String(localized: "Speaker detection failed: \(error.localizedDescription)")
                speakers = []
                mode = .none
            }
        }
        try stillThere(meeting, id)
        meeting.speakerMode = mode

        meeting.segments = respelled(SpeakerAssigner.group(output.words, speakerIds: speakerIds), terms: terms, firstNames: firstNames)
        // Drop speakers that ended up without any text (e.g. brief false detections).
        let used = Set(meeting.segments.compactMap(\.speakerId))
        meeting.speakers = Self.keepingRenames(speakers.filter { used.contains($0.id) }, taken: taken, now: meeting.speakers)
        if meeting.speakerMode == .diarized, meeting.speakers.isEmpty {
            meeting.speakers = []
            meeting.speakerMode = .none
            meeting.segments = meeting.segments.map { var s = $0; s.speakerId = nil; return s }
        }
        meeting.errorMessage = diagnostics
        if meeting.segments.isEmpty, !output.text.isEmpty {
            meeting.segments = respelled(
                [TranscriptSegment(speakerId: nil, start: 0, end: prepared.duration, text: output.text)], terms: terms, firstNames: firstNames)
        }
        if AppSettings.voiceRecognitionEnabled, !meeting.speakers.isEmpty {
            stages[id] = String(localized: "Recognizing voices…")
            let handed = meeting.speakers
            let identified = await VoiceProfiles.identify(
                handed, segments: meeting.segments, audio: prepared.monoURL, rightChannelAudio: prepared.rightURL,
                leftChannelAudio: prepared.leftURL, context: context)
            try stillThere(meeting, id)
            // One person split in two by speaker detection becomes one again (`SpeakerMerge.sameVoiceThreshold`).
            let merged = SpeakerMerge.mergingSameVoices(
                Self.keepingRenames(identified, taken: handed, now: meeting.speakers), segments: meeting.segments)
            meeting.speakers = merged.speakers
            if merged.segments != meeting.segments { meeting.segments = merged.segments }
        }
        meeting.duration = prepared.duration
        meeting.status = .ready
    }

    /// The transcript with the recording's names and terms spelled the user's way (`Vocabulary.respell`): only the
    /// text changes, never the times or the audio. The system's spelling checker for the transcript's language keeps
    /// ordinary words as they are; without one only capitals, accents and umlauts are put right.
    private func respelled(_ segments: [TranscriptSegment], terms: [String], firstNames: Set<String>) -> [TranscriptSegment] {
        guard !terms.isEmpty, !segments.isEmpty else { return segments }
        let checker = SystemWordChecker.make(language: AppSettings.language?.rawValue, text: segments.map(\.text).joined(separator: " "))
        return Vocabulary.respell(segments, terms: terms, bareFirstNames: firstNames, checker: checker)
    }

    /// `result` (the speakers a pass of `transcribe` worked out from `taken`) with the names the user gave meanwhile:
    /// a speaker whose name in `now` (the meeting's speakers by then) differs from the one in `taken` was renamed
    /// while the recording was processed (the live speakers are shown and can be named), so that name wins over a
    /// default or recognized one. Speakers `result` does not have stay gone.
    nonisolated static func keepingRenames(_ result: [Speaker], taken: [Speaker], now: [Speaker]) -> [Speaker] {
        result.map { speaker in
            guard let before = taken.first(where: { $0.id == speaker.id }),
                  let current = now.first(where: { $0.id == speaker.id }),
                  current.name != before.name else { return speaker }
            var renamed = speaker
            renamed.name = current.name
            renamed.profileID = current.profileID
            return renamed
        }
    }

    /// A meeting that was recorded further: the new part gets its own transcript, then joins the meeting. What was
    /// there (names, corrections) stays. The part waits in `pendingAudioFileName`, so a failure or restart loses nothing.
    private func processContinuation(_ meeting: Note, fileName: String) async {
        let id = meeting.id
        // The meeting's own recording is judged by what it was before this part (its words, its error), never by the
        // joined transcript; a transcript of it still waiting keeps it.
        let baseReleasable = AudioRetention.isReleasable(meeting) && !queue.contains { $0.id == id && $0.kind == 0 }
        let baseError = meeting.errorMessage
        meeting.status = .transcribing
        meeting.errorMessage = nil
        save()
        do {
            let part = Note()
            part.createdAt = Date()
            part.audioFileName = fileName
            part.speakerMode = AudioStore.audioInfo(for: fileName)?.channels == 2 ? .channels : .none
            // A part of a Mac meeting with the Mac's sound goes the same way as the meeting (each channel on its own).
            if part.speakerMode == .channels { part.inputName = meeting.inputName }
            try await transcribe(part, fileName: fileName, stageID: id)
            guard exists(id) else { return }
            stages[id] = String(localized: "Adding to the meeting…")
            meeting.errorMessage = baseError
            try await Self.finishContinuation(part, of: meeting, baseReleasable: baseReleasable, save: { try context.save() })
        } catch {
            guard exists(id) else { return }
            meeting.status = .failed
            meeting.errorMessage = error.localizedDescription
            save()
        }
    }

    /// The transcribed `part` joins `meeting` (`NoteMerger.append`), which is saved (checked); then the recordings no
    /// longer needed go. Each recording is judged by itself: the part's by its own words and error, the meeting's by
    /// `baseReleasable` (what it was before the part); without "Keep Audio" and with both no longer needed, only the
    /// ones on this device only go (`AudioRetention.canDeleteAfterTranscript`). A part without words or with an error
    /// keeps both (joined, or named in `audioFileNames`). A failed save deletes nothing. Returns the deleted names.
    @discardableResult
    static func finishContinuation(
        _ part: Note, of meeting: Note, baseReleasable: Bool, keepAudio: Bool = AudioRetention.keepsAudio(),
        canDelete: (String) -> Bool = { AudioRetention.canDeleteAfterTranscript($0) },
        save: () throws -> Void, delete: (String) -> Void = { AudioStore.deleteLocal($0) },
        defaults: UserDefaults = .standard
    ) async throws -> [String] {
        let partReleasable = part.status == .ready && AudioRetention.hasTranscript(part.segments)
            && !AudioRetention.hasWords(part.errorMessage)
        let obsolete = try await NoteMerger.append(
            part, to: meeting, keepAudio: keepAudio, releasable: { $0 === part ? partReleasable : baseReleasable },
            canDelete: canDelete)
        meeting.pendingAudioFileName = nil
        meeting.updatedAt = Date()
        // The parts go only once the joined transcript is stored; a failed save keeps them.
        return AudioRetention.deleteAfterSave(obsolete, save: save, delete: delete, defaults: defaults) ? obsolete : []
    }

    // MARK: - Notes

    private func processNote(_ id: UUID) async {
        guard let note = fetchNote(id),
              let fileName = note.pendingAudioFileName,
              AudioStore.exists(fileName) else { return }
        if note.isRecording {
            await processContinuation(note, fileName: fileName)
            return
        }
        note.status = .transcribing
        note.errorMessage = nil
        save()

        var dropped: String?
        do {
            stages[id] = String(localized: "Preparing audio…")
            let source = AudioStore.url(for: fileName)
            let prepared = try await Task.detached(priority: .userInitiated) {
                try AudioPreprocessor.prepare(source: source, measureChannels: false)
            }.value
            defer { try? FileManager.default.removeItem(at: prepared.monoURL) }

            stages[id] = String(localized: "Loading speech model…")
            try await ModelManager.shared.ensureASR()
            stages[id] = String(localized: "Transcribing…")
            let terms = Vocabulary.terms(for: nil, in: context)
            let output = try await TranscriptionEngine.shared.transcribe(prepared.monoURL, language: AppSettings.language, terms: terms)
            guard exists(id) else { return }

            let heard = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = Paragraphs.format(terms.isEmpty ? heard : Vocabulary.respell(
                heard, terms: terms, checker: SystemWordChecker.make(language: AppSettings.language?.rawValue, text: heard)))
            if !text.isEmpty {
                note.text = note.text.isEmpty ? text : note.text + "\n\n" + text
            }
            // Its words are in the text now: without "Keep Audio" the recording goes once that is stored
            // (`AudioRetention`), when it is on this device only; nothing heard keeps it.
            if text.isEmpty || AudioRetention.keepsAudio() || !AudioRetention.canDeleteAfterTranscript(fileName) {
                note.audioFileNames.append(fileName)
            } else {
                dropped = fileName
            }
            note.pendingAudioFileName = nil
            note.updatedAt = Date()
            note.status = .ready
        } catch {
            guard exists(id) else { return }
            note.status = .failed
            note.errorMessage = error.localizedDescription
        }
        if let dropped {
            if !AudioRetention.deleteAfterSave([dropped], save: { try context.save() }) {
                // Not stored: the note keeps the recording, as before.
                note.audioFileNames.append(dropped)
                save()
            }
        } else {
            save()
        }
    }

    // MARK: - Links

    private func processLink(_ id: UUID, summarize: Bool) async {
        guard let note = fetchNote(id), let address = note.url else { return }

        // The page is loaded once; "Load Page Again" and a new link (status .recorded) load it.
        if note.pageText == nil || note.status == .recorded {
            stages[id] = String(localized: "Loading page…")
            do {
                let page = try await LinkFetcher.fetch(address)
                guard exists(id) else { return }
                note.pageText = page.text
                if let title = page.title, note.title.isEmpty || note.title == address || note.title == note.domain {
                    note.title = title
                }
                note.status = .ready
                note.errorMessage = nil
            } catch {
                guard exists(id) else { return }
                note.status = .failed
                note.errorMessage = error.localizedDescription
                save()
                return
            }
            save()
        }

        if summarize { summarizeIfIncoming(note) }
    }

    // MARK: - Attachments

    /// Reads the text of the note's images, PDFs and text files into `pageText` and summarizes it, like a saved page.
    private func processAttachments(_ id: UUID) async {
        guard let note = fetchNote(id) else { return }
        stages[id] = String(localized: "Reading text…")
        // A scanned PDF gets its text as an invisible layer first, so the file is searchable anywhere; the text is then
        // read from the layer, without reading the pages twice.
        if await DocumentFiles.makeSearchable(note) {
            guard exists(id) else { return }
            save()
        }
        let text = await readAttachments(of: note)
        guard exists(id) else { return }
        // A document: what it is (kind, date, sender, amount) guessed on the device right away, and the bowl its
        // sender's documents went into suggested. The summary's model refines both.
        if note.pageText != nil, Documents.read(note, text: text), note.suggestedProjectIDs.isEmpty,
           let bowl = Documents.suggestedBowl(for: note, in: context) {
            note.suggestedProjectIDs = [bowl]
        }
        note.status = .ready
        note.errorMessage = nil
        note.updatedAt = Date()
        save()

        if !text.isEmpty { summarizeIfIncoming(note) }
    }

    /// Reads the text of the note's files into `pageText` and returns it. Files in iCloud are downloaded first. While
    /// a file is missing (it is only on another device, or iCloud could not deliver it) and nothing was read, the note
    /// counts as not looked at yet (`pageText` stays nil).
    @discardableResult
    private func readAttachments(of note: Note) async -> String {
        let id = note.id
        let attachments = note.attachments
        // One iCloud does not have yet is not waited for: the queue would stand still. It is read another time.
        for attachment in attachments where AttachmentStore.isInCloud(attachment) {
            do {
                try await AttachmentStore.download(attachment, timeout: 180)
            } catch {
                print("[files] \(attachment.fileName) not downloaded: \(error.localizedDescription)")
            }
        }
        guard exists(id) else { return "" }
        let present = attachments.filter(AttachmentStore.exists)
        let text = await AttachmentText.read(present.map { (url: AttachmentStore.url(for: $0), attachment: $0) })
        guard exists(id) else { return text }
        // "" = looked at, nothing to read (a photo without text).
        if !text.isEmpty || present.count == attachments.count { note.pageText = text }
        return text
    }

    // MARK: - Summaries

    private func processSummary(_ id: UUID, template: SummaryTemplate, model: SummaryModel?) async {
        guard let note = fetchNote(id) else { return }
        #if os(iOS)
        var continued: AnyObject?
        if #available(iOS 26, *), case .local(let local) = model ?? .current, local != .apple {
            continued = ContinuedSummaryTask.begin(title: String(localized: "Summarizing"), subtitle: note.title)
        }
        #endif
        var succeeded = false
        do {
            // An image or a file is summarized from what was read out of it: read now when that has not happened yet
            // (the file came from another device, or reading was cut short).
            if note.attachmentsData != nil, !note.isRecording, (note.pageText ?? "").isEmpty {
                stages[id] = String(localized: "Reading text…")
                await readAttachments(of: note)
                save()
            }
            try await SummaryService.summarize(note, template: template, model: model) { [weak self] status in
                self?.stages[id] = status
                #if os(iOS)
                if #available(iOS 26, *) { (continued as? ContinuedSummaryTask)?.update(status) }
                #endif
            }
            succeeded = true
            SummaryRefresh.recordWritten(id, summary: note.summary)
            save()
        } catch is CancellationError {
            // The note is gone; nobody is left to tell.
        } catch {
            summaryErrors[id] = error.localizedDescription
        }
        #if os(iOS)
        if #available(iOS 26, *) { (continued as? ContinuedSummaryTask)?.end(success: succeeded) }
        #endif
    }

    private func processEnhance(_ id: UUID, model: SummaryModel?) async {
        guard let note = fetchNote(id) else { return }
        do {
            let original = try await SummaryService.enhance(note, model: model) { [weak self] status in
                self?.stages[id] = status
            }
            enhanced(note, original: original)
            save()
        } catch is CancellationError {
            // The note is gone; nobody is left to tell.
        } catch {
            enhanceErrors[id] = error.localizedDescription
        }
    }

    // MARK: - Speakers renamed

    /// A speaker of `note` was renamed from `oldName`. The summary gets the new name in its text right away (an
    /// edited summary keeps the user's work this way), and is written again a moment later when nothing else is
    /// renamed meanwhile and `SummaryRefresh.shouldRefresh` allows it.
    func speakersRenamed(_ note: Note, from oldName: String, to newName: String) {
        if let summary = note.summary {
            let untouched = SummaryRefresh.isUntouched(summary, writtenHash: SummaryRefresh.writtenHash(note.id))
            let renamed = SummaryRefresh.replacingName(oldName, with: newName, in: summary)
            if renamed != summary {
                note.summary = renamed
                note.updatedAt = Date()
                // Still as the model wrote it, only with the name: it may be written again.
                if untouched, SummaryRefresh.writtenHash(note.id) != nil { SummaryRefresh.recordWritten(note.id, summary: renamed) }
                save()
            }
        }
        scheduleSummaryRefresh(note.id)
    }

    private func scheduleSummaryRefresh(_ id: UUID) {
        refreshTasks[id]?.cancel()
        refreshTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: SummaryRefresh.debounce)
            guard !Task.isCancelled, let self else { return }
            self.refreshTasks[id] = nil
            // A summary being written now read the old names: wait for it, then look again.
            if self.summarizing.contains(id) || self.running?.id == id {
                self.scheduleSummaryRefresh(id)
                return
            }
            self.refreshSummaryIfAllowed(id)
        }
    }

    private func refreshSummaryIfAllowed(_ id: UUID) {
        guard let note = fetchNote(id), !note.isDeleted, note.isRecording, note.status == .ready else { return }
        let model = SummaryRefresh.model(
            lastLabel: note.summaryModel, available: SummaryModel.available, isUsable: \.isUsable,
            fallback: SummaryService.canRunWithoutAsking ? .current : nil
        )
        guard SummaryRefresh.shouldRefresh(
            summary: note.summary, writtenHash: SummaryRefresh.writtenHash(id),
            autoEnabled: AppSettings.summarizeIncoming, hasModel: model != nil
        ) else { return }
        let template = SummaryRefresh.templateID(id).flatMap { chosen in SummaryTemplate.all.first { $0.id == chosen } } ?? .general
        enqueue(.summary(id, template, model == .current ? nil : model))
    }

    // MARK: - Helpers

    private func fetchNote(_ id: UUID) -> Note? {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func save() {
        context.saveOrLog()
    }

    /// Saves and says whether it worked: what deletes a recording afterwards asks.
    private func trySave() -> Bool {
        do {
            try context.save()
            return true
        } catch {
            print("[processing] not saved: \(error.localizedDescription)")
            return false
        }
    }

    /// A note deleted for good meanwhile (trash emptied, removed by sync) must not be written to any more.
    private func exists(_ id: UUID) -> Bool { fetchNote(id) != nil }

    /// `note` may be a scratch note that was never stored (a part recorded later); then `id` is its meeting.
    private func stillThere(_ note: Note, _ id: UUID) throws {
        if note.id == id, !exists(id) { throw CancellationError() }
    }

    #if canImport(UIKit)
    @MainActor
    private final class BackgroundTime {
        var id = UIBackgroundTaskIdentifier.invalid

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
    #endif

    private func withBackgroundTime(_ work: () async -> Void) async {
        #if canImport(UIKit)
        let time = BackgroundTime()
        // Out of time: the task has to end or iOS kills the app. A job cut off this way resumes at the next launch.
        time.id = UIApplication.shared.beginBackgroundTask(withName: "transcription") {
            MainActor.assumeIsolated { time.end() }
        }
        await work()
        time.end()
        #else
        await work()
        #endif
    }
}

/// Recordings and dictations whose transcription this device took on (`ProcessingService.enqueue`), kept on this
/// device only (no synced field). At launch a note that waits for a transcription whose file is not here is released
/// (`resumePending`) only if this device took it on: the file of another device's note stays on that device until its
/// work is done (`CloudFiles`), so it is never here, and releasing it would end that device's work through the sync
/// (its part recorded later would be left behind). Another device's note is released only after `foreignGrace`
/// without a change: that device is gone or wiped, and the note would wait forever.
enum StuckWork {
    static let key = "transcriptionsStartedHere"
    /// A week: long enough for a phone that stayed off over a holiday weekend to come back and finish its own work.
    static let foreignGrace: TimeInterval = 7 * 86400

    static func startedHere(_ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func markStarted(_ id: UUID, _ defaults: UserDefaults = .standard) {
        var all = startedHere(defaults)
        guard all.insert(id.uuidString).inserted else { return }
        defaults.set(Array(all), forKey: key)
    }

    /// Whether a note found stuck at launch may be released here.
    static func mayRelease(_ note: Note, startedHere: Bool, now: Date = Date()) -> Bool {
        startedHere || now.timeIntervalSince(note.updatedAt) > foreignGrace
    }

    /// Marks of notes that are gone or no longer wait for a transcription are dropped.
    static func prune(keeping notes: [Note], _ defaults: UserDefaults = .standard) {
        let waiting = Set(notes.filter { [.recorded, .transcribing].contains($0.status) || $0.pendingAudioFileName != nil }.map(\.id.uuidString))
        let all = startedHere(defaults)
        let kept = all.intersection(waiting)
        if kept != all { defaults.set(Array(kept), forKey: key) }
    }
}
