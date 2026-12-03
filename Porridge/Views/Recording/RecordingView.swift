import SwiftData
import SwiftUI

/// Full-screen meeting recorder with live transcript.
struct RecordingView: View {
    /// The appointment the meeting is named after.
    var title: String?
    /// The meeting this recording is added to.
    var continues: UUID?
    /// The recording, the names of a split stereo microphone's speakers, the live transcript and the notes written.
    var onFinish: (RecordingResult, [String], LiveTranscript, [RecordingNote]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ModelManager.self) private var models
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = AudioRecorder()
    @State private var live = LiveTranscriber()
    @State private var speakerNames = [1, 2].map { SpeakerName.display(SpeakerName.numbered($0)) }
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @State private var finished = false
    @State private var notes: [RecordingNote] = []
    @State private var noteDraft = ""
    /// Keeps the meeting if the app does not get to the end of it.
    @State private var journal: RecordingJournal?
    @FocusState private var writingNote: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var clockScale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.appBackground.ignoresSafeArea()

            VStack(spacing: Space.xl) {
                header

                Text(recorder.elapsed.clockString)
                    .font(.system(size: (writingNote ? 28 : 60) * clockScale, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(recorder.isPaused ? .secondary : .primary)
                    .contentTransition(.numericText())

                // While a note is being typed the keyboard needs the room.
                if !writingNote { meters }

                LiveTranscriptCard(live: live, isPaused: recorder.isPaused)
                    .onTapGesture { writingNote = false }

                noteList

                noteField

                if !writingNote, let hint {
                    Text(hint)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.pageMargin)
                }

                if !writingNote { recordingButtons }
            }
            .padding(Space.pageMargin)
            .animation(.snappy, value: writingNote)
        }
        .task { await start() }
        .onAppear {
            recorder.onInterrupted = { finish() }
            recorder.pausesForCalls = true
            recorder.onPauseChanged = { LiveRecording.setPaused(recorder.isPaused, elapsed: recorder.elapsed) }
        }
        .onChange(of: models.asr) { live.observeDownload(models.asr) }
        .onChange(of: notes) { journal?.setNotes(notes) }
        .onChange(of: speakerNames) { if recorder.isSplitStereo { journal?.setSpeakerNames(storedSpeakerNames) } }
        .alert("Discard Recording?", isPresented: $confirmDiscard) {
            Button("Cancel", role: .cancel) {}
            Button("Discard", role: .destructive) {
                recorder.cancel()
                live.cancel()
                journal?.finish()
                LiveRecording.end()
                dismiss()
            }
        }
        .alert("Can't Record", isPresented: .shown(errorMessage != nil, dismiss: { errorMessage = nil })) {
            Button("OK") { dismiss() }
        } message: {
            Text(errorMessage ?? "")
        }
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack {
            Button {
                confirmDiscard = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .background(Color.appSecondaryBackground, in: Circle())
            }
            .accessibilityLabel("Discard")

            Spacer()

            Label(recorder.isPausedForCall ? String(localized: "Paused for Call") : recorder.isPaused ? String(localized: "Paused") : inputLabel, systemImage: recorder.isPaused ? "pause.fill" : recorder.isExternal ? "mic.badge.plus" : "mic")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .background(Color.brandSky.opacity(0.14), in: Capsule())
        }
    }

    /// The notes so far as short bubbles, newest at the bottom.
    @ViewBuilder
    private var noteList: some View {
        if !notes.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .trailing, spacing: Space.s) {
                        ForEach(notes) { note in
                            noteBubble(note).id(note.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(maxHeight: writingNote ? 88 : 132)
                .fixedSize(horizontal: false, vertical: notes.count < 3)
                .onChange(of: notes.count) {
                    if let last = notes.last { withAnimation(.snappy) { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
    }

    private func noteBubble(_ note: RecordingNote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(note.at.clockString)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(note.text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Color.brandSky.opacity(0.16), in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
        .padding(.leading, 48)
        .contextMenu {
            Button(role: .destructive) {
                notes.removeAll { $0.id == note.id }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var noteField: some View {
        HStack(spacing: Space.m) {
            TextField("Add a note", text: $noteDraft)
                .focused($writingNote)
                .submitLabel(.send)
                .onSubmit(addNote)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .background(Color.appBackground, in: RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
                        .strokeBorder(Look.hairline, lineWidth: Look.outline)
                )
            Button(action: addNote) {
                Image(systemName: "arrow.up")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.brandOnFill)
                    .frame(width: 44, height: 44)
                    .background(Color.brandSky, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Add Note")

            // The big button makes room for the keyboard; the recording can still be stopped.
            if writingNote {
                Button(action: finish) {
                    Image(systemName: "stop.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(Color.brandDangerText)
                        .frame(width: 44, height: 44)
                        .background(Color.red.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!recorder.isRecording)
                .accessibilityLabel("Stop Recording")
            }
        }
    }

    /// Return with an empty field closes the keyboard, which brings the stop button back.
    private func addNote() {
        let text = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            writingNote = false
            return
        }
        notes.append(RecordingNote(at: recorder.elapsed, text: text))
        noteDraft = ""
        writingNote = true
    }

    private var inputLabel: String {
        guard !recorder.inputName.isEmpty else { return RecordingInput.display(RecordingInput.microphone) }
        let name = RecordingInput.display(recorder.inputName)
        return recorder.isSplitStereo ? String(localized: "\(name) · 2 channels") : name
    }

    @ViewBuilder
    private var meters: some View {
        if recorder.isSplitStereo {
            VStack(spacing: Space.s) {
                ForEach(0..<2, id: \.self) { index in
                    HStack(spacing: Space.m) {
                        Circle().fill(Color.speaker(index)).frame(width: 12, height: 12)
                        TextField("Name", text: $speakerNames[index])
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .submitLabel(.done)
                        LevelBar(level: index < recorder.levels.count ? recorder.levels[index] : 0)
                            .frame(width: 110)
                    }
                    .padding(Space.boxPadding)
                    .chunkyCard(padding: 0)
                }
            }
        } else {
            LevelBar(level: recorder.levels.max() ?? 0)
                .frame(height: 14)
                .padding(.horizontal, 40)
        }
    }

    private var hint: String? {
        if recorder.isSplitStereo {
            return String(localized: "Each microphone is assigned to one speaker. You can rename them now or later.")
        }
        // Other external microphones, AirPods among them, have no such switch.
        if recorder.isExternal, recorder.inputName.localizedCaseInsensitiveContains("DJI") {
            return String(localized: "Tip: switch your DJI receiver to stereo to separate speakers per microphone.")
        }
        return nil
    }

    private var recordingButtons: some View {
        HStack(spacing: Space.xxl) {
            pauseButton
            stopButton
        }
        .padding(.bottom, Space.s)
    }

    private var pauseButton: some View {
        Button(action: togglePause) {
            Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 64, height: 64)
                .brandSurface(Circle())
        }
        .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")
        .disabled(!recorder.isRecording || recorder.isPausedForCall)
    }

    private var stopButton: some View {
        Button {
            finish()
        } label: {
            ZStack {
                Circle().fill(Color.appBackground).brandSurface(Circle())
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.red)
                    .frame(width: 30, height: 30)
            }
            .frame(width: 84, height: 84)
        }
        .accessibilityLabel("Stop Recording")
        .disabled(!recorder.isRecording)
    }

    private func togglePause() {
        // It goes on by itself when the call ends.
        guard !recorder.isPausedForCall else { return }
        if recorder.isPaused { recorder.resume() } else { recorder.pause() }
        LiveRecording.setPaused(recorder.isPaused, elapsed: recorder.elapsed)
    }

    private func start() async {
        guard await AudioRecorder.requestPermission() else {
            errorMessage = String(localized: "Please allow microphone access in Settings.")
            return
        }
        // The task runs again when the presentation settles; a second start would leave the first file behind.
        guard !recorder.isRecording, !finished else { return }
        do {
            let journal = RecordingJournal(title: title, continues: continues)
            self.journal = journal
            recorder.onBuffer = live.feed
            // The safety copy keeps both microphones of a split stereo receiver apart.
            recorder.onRecordedBuffer = { buffer in journal.append(buffer) }
            try recorder.start()
            journal.setUnfinishedFile(recorder.fileName)
            journal.setInput(name: recorder.inputName, isSplitStereo: recorder.isSplitStereo, includesSystemAudio: recorder.includesSystemAudio)
            if recorder.isSplitStereo { journal.setSpeakerNames(storedSpeakerNames) }
            // Keeps recording visible on the Lock Screen; recording itself continues via the audio background mode.
            LiveRecording.start(kind: .meeting, title: String(localized: "Meeting"), onTogglePause: { togglePause() }) { finish() }
            // One microphone: its voices are told apart live where the device allows it (`LiveSpeakers`), not when
            // a split stereo receiver's two microphones are the speakers already.
            let layout = LiveLayout.single(separatesVoices: LiveSpeakers.isAvailable && !recorder.isSplitStereo)
            await live.start(language: AppSettings.language, layout: layout, knownVoices: LiveSpeakers.knownVoices(in: modelContext), terms: Vocabulary.terms(for: nil, in: modelContext))
        } catch {
            journal?.finish()
            errorMessage = error.localizedDescription
        }
    }

    /// The two speakers' names as Stop stores them.
    private var storedSpeakerNames: [String] {
        speakerNames.enumerated().map { index, name in
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? SpeakerName.numbered(index + 1) : SpeakerName.stored(for: trimmed)
        }
    }

    private func finish() {
        guard !finished, let result = recorder.stop() else { return }
        finished = true
        let names = storedSpeakerNames
        let transcript = live.transcript
        LiveRecording.end()
        live.cancel()
        var written = notes
        let unsent = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !unsent.isEmpty { written.append(RecordingNote(at: result.duration, text: unsent)) }
        onFinish(result, names, transcript, written)
        journal?.finish()
        dismiss()
    }
}

/// The live transcript as chat bubbles (`TranscriptBubbles`), newest at the bottom: it follows the newest text
/// unless the user has scrolled up, and again once they scroll back down. Text that may still change is dimmed.
struct LiveTranscriptCard: View {
    let live: LiveTranscriber
    var isPaused = false
    var minHeight: CGFloat = 120
    @State private var followsEnd = true
    @State private var userScrolls = false

    var body: some View {
        let bubbles = self.bubbles
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content(bubbles)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.boxPadding)
            }
            .frame(minHeight: minHeight)
            .chunkyCard(padding: 0)
            .onScrollPhaseChange { _, phase in
                userScrolls = phase == .interacting || phase == .tracking || phase == .decelerating
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY >= geometry.contentSize.height - 40
            } action: { _, atEnd in
                if userScrolls { followsEnd = atEnd }
            }
            .onChange(of: live.text) {
                guard followsEnd else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var bubbles: [TranscriptBubble] {
        let utterances = live.utterances
        let ids = Set(utterances.compactMap(\.speakerID))
        var speakers: [String: BubbleSpeaker] = [:]
        for id in ids {
            speakers[id] = TranscriptBubbles.liveSpeaker(
                id: id, allIDs: ids, knownNames: live.knownNames, meName: AppSettings.myName ?? SpeakerName.me,
                othersName: SpeakerName.others, isMeName: { AppSettings.isMe($0) }, userIDs: live.userIDs)
        }
        return TranscriptBubbles.bubbles(utterances.map {
            TranscriptBubbles.Item(
                id: $0.id, speakerID: $0.speakerID, text: $0.text, isFinal: $0.isFinal, start: $0.start, end: $0.end,
                speakerIsSure: $0.speakerIsSure)
        }, speakers: speakers)
    }

    @ViewBuilder
    private func content(_ bubbles: [TranscriptBubble]) -> some View {
        switch live.phase {
        case .idle, .preparing:
            Label("Starting live transcription…", systemImage: "waveform")
                .foregroundStyle(.secondary)
                .padding(Space.xs)
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Downloading speech model (one time)…")
                    .foregroundStyle(.secondary)
                ProgressView(value: progress)
                    .tint(Color.brandSky)
            }
            .padding(Space.xs)
        case .unavailable:
            Label("Live transcription unavailable. The transcript is created after recording.", systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
                .padding(Space.xs)
        case .running:
            if bubbles.isEmpty {
                Label(isPaused ? "Paused" : "Listening…", systemImage: "waveform")
                    .foregroundStyle(.secondary)
                    .symbolEffect(.variableColor.iterative, isActive: !isPaused)
                    .padding(Space.xs)
            } else {
                LazyVStack(alignment: .leading, spacing: Space.s) {
                    ForEach(bubbles) { bubble in
                        LiveBubble(bubble: bubble)
                    }
                }
            }
        }
    }
}

/// One bubble of the live transcript: the speaker's name where it changes, confirmed text, then dimmed text that
/// may still change.
private struct LiveBubble: View {
    let bubble: TranscriptBubble

    var body: some View {
        let trailing = bubble.side == .trailing
        VStack(alignment: trailing ? .trailing : .leading, spacing: Space.xs) {
            if bubble.showsName, let speaker = bubble.speaker {
                Text(speaker.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.xs)
                    .padding(.top, Space.s)
            }
            BubbleRowLayout(trailing: trailing) {
                bubble.parts.enumerated().reduce(Text("")) { result, item in
                    result + Text((item.offset == 0 ? "" : " ") + item.element.text)
                        .foregroundStyle(item.element.isFinal ? Color.primary : Color.secondary)
                }
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(
                    (bubble.speaker.map { Color.speaker($0.colorIndex) } ?? .gray).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([bubble.speaker?.displayName, bubble.text].compactMap { $0 }.joined(separator: ": "))
    }
}

struct LevelBar: View {
    let level: Float

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Look.hairline)
                Capsule()
                    .fill(Color.brandSky)
                    .frame(width: max(8, proxy.size.width * CGFloat(level)))
                    .animation(.linear(duration: 0.08), value: level)
            }
        }
        .frame(minHeight: 10, maxHeight: 14)
    }
}
