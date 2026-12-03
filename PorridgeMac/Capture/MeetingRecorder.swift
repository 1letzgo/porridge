import AppKit
import AVFoundation

/// Where a meeting is recorded: in the inspector's Record mode of the main window it was started from (`MainSplitViewController`),
/// so the rest of the window stays usable; in a window of its own only when no main window is open (a global
/// shortcut, the last main window closed while recording). Only one recording at a time.
@MainActor
enum MeetingRecorder {
    struct Finished {
        let result: RecordingResult
        let speakerNames: [String]
        /// The live transcript, kept until the final one is ready.
        let live: LiveTranscript
        let written: [RecordingNote]
    }

    private static var current: RecordingViewController?
    private static weak var pane: MainWindowController?
    private static var window: RecordingWindow?

    /// A recording is running somewhere.
    static var isRecording: Bool { current != nil }

    /// Posted when a recording starts or ends (the toolbar's counter follows it).
    static let didChange = Notification.Name("PorridgeMeetingRecorderDidChange")

    /// How long the running recording is, for the toolbar's counter.
    static var elapsed: TimeInterval? { current?.elapsed }

    #if DEBUG
    /// `DebugDriver`'s `replay-live`: a meeting recorded with the Mac's sound, from `file` (a stereo file: the
    /// microphone on the left, the Mac's sound on the right) played in real time instead of the microphone: the
    /// recording, the live transcript and the journal get it. Stop makes the meeting (`onFinish`) and it is
    /// processed like a real one.
    static func replay(_ file: URL, title: String, in controller: MainWindowController?, onFinish: @escaping (Finished) -> Void) {
        RecordingViewController.nextReplayFile = file
        start(title: title, in: controller, onFinish: onFinish)
    }

    /// `DebugDriver`'s `live-dump`: the live utterances of the running recording, one per line.
    static var liveLines: [String] { current?.liveLines ?? [] }

    /// `DebugDriver`'s `stop-recording`: ends the running recording (a replay too) as Stop does. False when none runs.
    static func stopCurrent() -> Bool {
        guard let current else { return false }
        current.stop()
        return true
    }

    /// `DebugDriver`'s `discard-recording`: discards the running recording (a replay too) as Discard does, without
    /// asking. False when none runs.
    static func discardCurrent() -> Bool {
        guard let current else { return false }
        current.discard()
        return true
    }
    #endif

    /// Ends the running recording as Stop does, so the meeting is kept (before quitting).
    static func stopAll() {
        current?.stop()
    }

    /// Starts recording in the right column of `controller` (the front main window when nil). A recording that runs
    /// already comes to the front instead.
    static func start(title: String?, continues: UUID? = nil, in controller: MainWindowController? = nil, onFinish: @escaping (Finished) -> Void) {
        guard current == nil else {
            reveal()
            return
        }
        let recording = RecordingViewController(title: title, continues: continues, onFinish: onFinish)
        recording.onClose = { close() }
        current = recording
        host(recording, in: controller ?? MainWindowController.frontIfAny)
        NotificationCenter.default.post(name: didChange, object: nil)
        Task { @MainActor in await recording.begin() }
    }

    /// Shows the running recording.
    static func reveal() {
        if let pane, let window = pane.window {
            pane.split.show(.record)
            window.makeKeyAndOrderFront(nil)
        } else {
            window?.showWindow(nil)
            window?.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// The main window that shows the recording is closing: the recording goes on in a window of its own.
    static func mainWindowWillClose(_ controller: MainWindowController) {
        guard let current, pane === controller else { return }
        controller.split.endRecord()
        pane = nil
        host(current, in: nil)
    }

    private static func host(_ recording: RecordingViewController, in controller: MainWindowController?) {
        if let controller {
            pane = controller
            controller.split.showRecord(recording)
            controller.window?.makeKeyAndOrderFront(nil)
        } else {
            let window = RecordingWindow(recording)
            self.window = window
            window.showWindow(nil)
            window.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// The recording ended (stopped or discarded): its column closes, or its window.
    private static func close() {
        current?.tearDown()
        current = nil
        NotificationCenter.default.post(name: didChange, object: nil)
        if let pane { pane.split.endRecord() }
        pane = nil
        let window = self.window
        self.window = nil
        window?.closeAfterRecording()
    }
}

/// The window of a recording when no main window shows it. Closing it asks whether to discard the recording.
final class RecordingWindow: NSWindowController, NSWindowDelegate {
    private let recording: RecordingViewController
    private var closing = false

    init(_ recording: RecordingViewController) {
        self.recording = recording
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = recording.meetingTitle.map { String(localized: "Recording · \($0)") } ?? String(localized: "Recording")
        window.minSize = NSSize(width: 360, height: 520)
        window.tabbingMode = .disallowed
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        recording.view.removeFromSuperview()
        recording.removeFromParent()
        window.contentViewController = recording
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func closeAfterRecording() {
        closing = true
        close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if closing { return true }
        recording.confirmDiscard()
        return false
    }
}

/// A meeting being recorded: the clock, the levels (two named speakers on a split stereo microphone, or the user and
/// the others when the Mac's sound is recorded too, see `SystemAudioTap`), the live transcript, notes typed along
/// the way, pause and stop. Shown by `MeetingRecorder`.
final class RecordingViewController: NSViewController, NSTextFieldDelegate {
    typealias Finished = MeetingRecorder.Finished

    /// Called once the recording ended (stopped or discarded).
    var onClose: (() -> Void)?

    let meetingTitle: String?
    private let continues: UUID?
    private let onFinish: (Finished) -> Void
    private let recorder = AudioRecorder()
    private let live = LiveTranscriber()
    private var journal: RecordingJournal?
    private var notes: [RecordingNote] = []
    private var finished = false
    private var observers: [Observing] = []
    private var timer: Timer?
    #if DEBUG
    static var nextReplayFile: URL?
    private let replayFile: URL?
    private var replayTask: Task<Void, Never>?
    private var replayFeed: (@Sendable (AVAudioPCMBuffer) -> Void)?
    #endif

    private let inputLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .controlAccentColor)
    private let clock = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 54, weight: .bold))
    private let meter = LevelBarView()
    private let stereo = NSStackView()
    private let nameFields = [1, 2].map { NSTextField(string: SpeakerName.display(SpeakerName.numbered($0))) }
    private let stereoMeters = [LevelBarView(), LevelBarView()]
    private let transcript = LiveBubblesView()
    private let notesList = NSStackView()
    private let noteField = NSTextField()
    private let hint = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 0)
    private let pauseButton = NSButton()
    private let stopButton = NSButton()

    private let heading = NSTextField.label(font: MacType.font(.title2, weight: .bold), lines: 2)

    init(title: String?, continues: UUID?, onFinish: @escaping (Finished) -> Void) {
        meetingTitle = title
        self.continues = continues
        self.onFinish = onFinish
        #if DEBUG
        replayFile = Self.nextReplayFile
        Self.nextReplayFile = nil
        #endif
        super.init(nibName: nil, bundle: nil)
        self.title = title.map { String(localized: "Recording · \($0)") } ?? String(localized: "Recording")
        // Meetings only: the Mac's sound on the right channel, the microphone (the user) on the left.
        #if DEBUG
        if replayFile != nil {
            // Recorded as such a meeting, from the file (`AudioRecorder.startReplay`), whatever the setting says.
            nameFields[0].stringValue = SpeakerName.display(AppSettings.myName ?? SpeakerName.me)
            nameFields[1].stringValue = SpeakerName.display(SpeakerName.others)
            return
        }
        #endif
        if MeetingAudio.includesSystemAudio {
            recorder.secondChannel = SystemAudioTap()
            nameFields[0].stringValue = SpeakerName.display(AppSettings.myName ?? SpeakerName.me)
            nameFields[1].stringValue = SpeakerName.display(SpeakerName.others)
        }
    }

    override func loadView() {
        view = buildContent()
    }

    /// Wrapping labels no wider than the column (their height comes from the width they are laid out at; that they
    /// never make the window taller is the bottom's low priority, see `buildContent`).
    override func viewDidLayout() {
        super.viewDidLayout()
        let width = max(100, view.bounds.width - 40)
        for label in [heading, hint] where abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Building

    private func buildContent() -> NSView {
        let root = NSView()
        heading.stringValue = meetingTitle ?? String(localized: "Recording")
        hint.lineBreakMode = .byWordWrapping
        heading.alignment = .center
        clock.alignment = .center
        clock.setAccessibilityLabel(String(localized: "Elapsed Time"))

        stereo.orientation = .vertical
        stereo.spacing = 8
        for index in 0..<2 {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 6
            dot.layer?.backgroundColor = NSColor.speaker(index).cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 12).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 12).isActive = true
            let field = nameFields[index]
            field.font = .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .semibold)
            field.placeholderString = String(localized: "Name")
            field.setAccessibilityLabel(String(localized: "Name of Speaker \(index + 1)"))
            let meter = stereoMeters[index]
            meter.widthAnchor.constraint(equalToConstant: 120).isActive = true
            stereo.addArrangedSubview(NSStackView.horizontal([dot, field, meter], spacing: 10))
        }
        stereo.isHidden = true

        // The names show in the live bubbles as they are typed.
        for field in nameFields { field.delegate = self }
        let transcriptScroll = transcript

        notesList.orientation = .vertical
        notesList.alignment = .trailing
        notesList.spacing = 6
        noteField.placeholderString = String(localized: "Add a note")
        noteField.delegate = self
        noteField.target = self
        noteField.action = #selector(addNote)
        noteField.setAccessibilityLabel(String(localized: "Note", comment: "Kind of entry"))
        let addButton = NSButton(image: .symbol("arrow.up.circle.fill", size: 20, weight: .semibold, label: String(localized: "Add Note")), target: self, action: #selector(addNote))
        addButton.isBordered = false
        addButton.contentTintColor = .brandSky
        addButton.toolTip = String(localized: "Add Note")
        let noteRow = NSStackView.horizontal([noteField, addButton], spacing: Space.s)

        pauseButton.bezelStyle = .circular
        pauseButton.controlSize = .large
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        pauseButton.contentTintColor = .controlAccentColor
        stopButton.bezelStyle = .push
        stopButton.controlSize = .large
        stopButton.title = String(localized: "Stop")
        stopButton.image = .symbol("stop.fill", size: 13, weight: .bold)
        stopButton.imagePosition = .imageLeading
        stopButton.contentTintColor = .systemRed
        stopButton.target = self
        stopButton.action = #selector(stop)
        stopButton.setAccessibilityLabel(String(localized: "Stop Recording"))
        let discard = ActionButton(title: String(localized: "Discard")) { [weak self] in self?.confirmDiscard() }
        let buttons = NSStackView.horizontal([discard, NSView(), pauseButton, stopButton], spacing: Space.m)

        let stack = NSStackView.vertical([heading, inputLabel, clock, meter, stereo, transcriptScroll, notesList, noteRow, hint, buttons], spacing: 14, alignment: .centerX)
        root.addSubview(stack)
        // Nothing in the column decides the window's height: a wrapping label laid out while the inspector opens (a
        // few pt wide) counts one character per line (the hint became some 2700 pt high and the window 2799).
        stack.pinEdgesKeepingWindowSize(to: root, insets: NSEdgeInsets(top: Space.macWindowMargin, left: Space.macWindowMargin, bottom: Space.macWindowMargin, right: Space.macWindowMargin))
        NSLayoutConstraint.activate([
            meter.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.7),
            heading.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            meter.heightAnchor.constraint(equalToConstant: 12),
            transcriptScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            transcriptScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            notesList.widthAnchor.constraint(equalTo: stack.widthAnchor),
            noteRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
        transcriptScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        return root
    }

    // MARK: Recording

    func begin() async {
        guard await AudioRecorder.requestPermission() else {
            fail(String(localized: "Please allow microphone access in System Settings, under Privacy & Security."))
            return
        }
        guard !recorder.isRecording, !finished else { return }
        recorder.onInterrupted = { [weak self] in self?.stop() }
        recorder.pausesForCalls = true
        recorder.onPauseChanged = { [weak self] in
            guard let self else { return }
            LiveRecording.setPaused(self.recorder.isPaused, elapsed: self.recorder.elapsed)
        }
        do {
            let journal = RecordingJournal(title: meetingTitle, continues: continues)
            self.journal = journal
            recorder.onBuffer = live.feed
            // The safety copy keeps both channels of a split stereo recording (the user and the Mac's sound).
            recorder.onRecordedBuffer = { buffer in journal.append(buffer) }
            // A call: the microphone and the Mac's sound each get a recognizer of their own (the user and the others).
            recorder.onChannelBuffers = live.feedChannels
            #if DEBUG
            if let replayFile {
                // The file takes the microphone's and the Mac's place: in the recording, the live transcript and
                // the journal alike, so what is processed after Stop is what was heard live. No microphone opens.
                let sampleRate = try AVAudioFile(forReading: replayFile).processingFormat.sampleRate
                replayFeed = try recorder.startReplay(sampleRate: sampleRate)
            } else {
                try recorder.start()
            }
            #else
            try recorder.start()
            #endif
            journal.setUnfinishedFile(recorder.fileName)
            journal.setInput(name: recorder.inputName, isSplitStereo: recorder.isSplitStereo, includesSystemAudio: recorder.includesSystemAudio)
            if recorder.isSplitStereo { journal.setSpeakerNames(speakerNames) }
            LiveRecording.start(kind: .meeting, title: String(localized: "Meeting"), onTogglePause: { [weak self] in self?.togglePause() }) { [weak self] in self?.stop() }
            observers.append(Observing { [weak self] in self?.render() })
            observers.append(Observing { [weak self] in
                guard let self else { return }
                self.live.observeDownload(ModelManager.shared.asr)
            })
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            await live.start(language: AppSettings.language, layout: liveLayout, knownVoices: LiveSpeakers.knownVoices(in: Library.shared.context), terms: Vocabulary.terms(for: nil, in: Library.shared.context))
            #if DEBUG
            if let replayFile, let replayFeed { replay(replayFile, into: replayFeed) }
            #endif
        } catch {
            journal?.finish()
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        finished = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Can't Record")
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        if let window = view.window {
            alert.beginSheetModal(for: window) { [weak self] _ in self?.onClose?() }
        } else {
            alert.runModal()
            onClose?()
        }
    }

    private func tick() {
        clock.stringValue = recorder.elapsed.clockString
        clock.textColor = recorder.isPaused ? .secondaryLabelColor : .labelColor
        meter.level = CGFloat(recorder.levels.max() ?? 0)
        for index in 0..<2 {
            stereoMeters[index].level = CGFloat(index < recorder.levels.count ? recorder.levels[index] : 0)
        }
    }

    private func render() {
        let name = RecordingInput.display(recorder.inputName.isEmpty ? RecordingInput.microphone : recorder.inputName)
        let input = !recorder.inputName.isEmpty && recorder.isSplitStereo && !recorder.includesSystemAudio ? String(localized: "\(name) · 2 channels") : name
        inputLabel.stringValue = recorder.isPausedForCall ? String(localized: "Paused for Call") : recorder.isPaused ? String(localized: "Paused") : input
        stereo.isHidden = !recorder.isSplitStereo
        meter.isHidden = recorder.isSplitStereo
        if recorder.includesSystemAudio {
            hint.stringValue = String(localized: "Your microphone is you, the Mac's sound is the others. If their bar stays still while they talk, allow Porridge in System Settings under Privacy & Security, Screen & System Audio Recording.")
        } else if let error = recorder.secondChannelError {
            hint.stringValue = String(localized: "\(error) Recording the microphone only.")
        } else if recorder.isSplitStereo {
            hint.stringValue = String(localized: "Each microphone is assigned to one speaker. You can rename them now or later.")
        } else if recorder.isExternal, recorder.inputName.localizedCaseInsensitiveContains("DJI") {
            hint.stringValue = String(localized: "Tip: switch your DJI receiver to stereo to separate speakers per microphone.")
        } else {
            hint.stringValue = ""
        }
        hint.isHidden = hint.stringValue.isEmpty
        pauseButton.image = .symbol(recorder.isPaused ? "play.fill" : "pause.fill", size: 15, weight: .bold, label: recorder.isPaused ? String(localized: "Resume Recording") : String(localized: "Pause Recording"))
        pauseButton.toolTip = recorder.isPaused ? String(localized: "Resume Recording") : String(localized: "Pause Recording")
        pauseButton.isEnabled = recorder.isRecording && !recorder.isPausedForCall
        stopButton.isEnabled = recorder.isRecording
        renderTranscript()
    }

    /// How the live transcript listens: a recognizer per side of a call; a microphone alone has its voices told
    /// apart live, unless two microphones (a split stereo receiver) are the speakers already.
    private var liveLayout: LiveLayout {
        #if DEBUG
        if replayFile != nil { return .microphoneAndSystem(separatesVoices: LiveSpeakers.isAvailable) }
        #endif
        if recorder.includesSystemAudio { return .microphoneAndSystem(separatesVoices: LiveSpeakers.isAvailable) }
        return .single(separatesVoices: LiveSpeakers.isAvailable && !recorder.isSplitStereo)
    }

    /// The live transcript as chat bubbles: the user on the right, the others on the left.
    private func renderTranscript() {
        switch live.phase {
        case .idle, .preparing:
            transcript.show(message: String(localized: "Starting live transcription…"), bubbles: [])
        case .downloading(let progress):
            transcript.show(message: String(localized: "Downloading speech model (one time)… \(Int(progress * 100)) %"), bubbles: [])
        case .unavailable:
            transcript.show(message: String(localized: "Live transcription unavailable. The transcript is created after recording."), bubbles: [])
        case .running:
            let utterances = live.utterances
            if utterances.isEmpty {
                transcript.show(message: recorder.isPaused ? String(localized: "Paused") : String(localized: "Listening…"), bubbles: [])
            } else {
                transcript.show(message: nil, bubbles: Self.bubbles(utterances, knownNames: live.knownNames, userIDs: live.userIDs, names: currentNames))
            }
        }
    }

    /// The names typed for the microphone and the Mac's sound.
    private var currentNames: (me: String, others: String) {
        let me = nameFields[0].stringValue.trimmingCharacters(in: .whitespaces)
        let others = nameFields[1].stringValue.trimmingCharacters(in: .whitespaces)
        return (
            me.isEmpty ? (AppSettings.myName ?? SpeakerName.me) : SpeakerName.stored(for: me),
            others.isEmpty ? SpeakerName.others : SpeakerName.stored(for: others)
        )
    }

    static func bubbles(
        _ utterances: [LiveUtterance], knownNames: [String: String], userIDs: Set<String> = [], names: (me: String, others: String)
    ) -> [TranscriptBubble] {
        let ids = Set(utterances.compactMap(\.speakerID))
        var speakers: [String: BubbleSpeaker] = [:]
        for id in ids {
            speakers[id] = TranscriptBubbles.liveSpeaker(
                id: id, allIDs: ids, knownNames: knownNames, meName: names.me, othersName: names.others,
                isMeName: { AppSettings.isMe($0) }, userIDs: userIDs)
        }
        let items = utterances.map {
            TranscriptBubbles.Item(
                id: $0.id, speakerID: $0.speakerID, text: $0.text, isFinal: $0.isFinal, start: $0.start, end: $0.end,
                speakerIsSure: $0.speakerIsSure)
        }
        return TranscriptBubbles.bubbles(items, speakers: speakers)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, nameFields.contains(field) else { return }
        renderTranscript()
        if recorder.isSplitStereo { journal?.setSpeakerNames(speakerNames) }
    }

    /// The two speakers' names as Stop stores them.
    private var speakerNames: [String] {
        nameFields.enumerated().map { index, field in
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? SpeakerName.numbered(index + 1) : SpeakerName.stored(for: trimmed)
        }
    }

    @objc private func togglePause() {
        // It goes on by itself when the call ends.
        guard !recorder.isPausedForCall else { return }
        if recorder.isPaused { recorder.resume() } else { recorder.pause() }
        LiveRecording.setPaused(recorder.isPaused, elapsed: recorder.elapsed)
    }

    @objc private func addNote() {
        let text = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, recorder.isRecording else { return }
        let note = RecordingNote(at: recorder.elapsed, text: text)
        notes.append(note)
        journal?.setNotes(notes)
        noteField.stringValue = ""
        let bubble = NSTextField.label("\(note.at.clockString)  \(note.text)", font: .systemFont(ofSize: NSFont.systemFontSize), lines: 0)
        bubble.wantsLayer = true
        bubble.layer?.backgroundColor = NSColor.brandSky.withAlphaComponent(0.16).cgColor
        bubble.layer?.cornerRadius = 10
        bubble.identifier = .init(note.id.uuidString)
        let menu = NSMenu()
        menu.add(String(localized: "Delete"), symbol: "trash", isDestructive: true) { [weak self, weak bubble] in
            self?.notes.removeAll { $0.id == note.id }
            if let self { self.journal?.setNotes(self.notes) }
            bubble?.removeFromSuperview()
        }
        bubble.menu = menu
        notesList.addArrangedSubview(bubble)
    }

    @objc func stop() {
        guard !finished, let result = recorder.stop() else { return }
        finished = true
        let names = speakerNames
        let transcript = live.transcript
        LiveRecording.end()
        live.cancel()
        #if DEBUG
        replayTask?.cancel()
        #endif
        var written = notes
        let unsent = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !unsent.isEmpty { written.append(RecordingNote(at: result.duration, text: unsent)) }
        onFinish(Finished(result: result, speakerNames: names, live: transcript, written: written))
        journal?.finish()
        onClose?()
    }

    func confirmDiscard() {
        guard !finished else { onClose?(); return }
        Alerts.confirm(String(localized: "Discard Recording?"), message: String(localized: "The recording and the notes written during it are deleted."), action: String(localized: "Discard"), in: view.window) { [weak self] in
            self?.discard()
        }
    }

    /// Deletes the recording and its notes without asking (`confirmDiscard`, and the debug driver).
    func discard() {
        guard !finished else { onClose?(); return }
        finished = true
        recorder.cancel()
        live.cancel()
        #if DEBUG
        replayTask?.cancel()
        #endif
        journal?.finish()
        LiveRecording.end()
        onClose?()
    }

    #if DEBUG
    /// Silence fed after the replayed file: more than a decode interval (0.9 s) and a pause (0.6 s) of
    /// `RollingRecognizer`, so the last piece is confirmed.
    private static let replayTailSeconds = 2.5

    /// Feeds the file to the recording (and so to the live transcript and the journal) at the pace it plays.
    private func replay(_ url: URL, into feed: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        let tail = Self.replayTailSeconds
        replayTask = Task.detached {
            guard let file = try? AVAudioFile(forReading: url),
                  let stereo = AVAudioFormat(standardFormatWithSampleRate: file.processingFormat.sampleRate, channels: 2) else {
                print("[live] replay: cannot read \(url.path)")
                return
            }
            let format = file.processingFormat
            let last = Int(format.channelCount) - 1
            let began = Date()
            var played = 0.0
            while !Task.isCancelled {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
                      (try? file.read(into: buffer, frameCount: 4096)) != nil, buffer.frameLength > 0 else { break }
                // Left the microphone, right the Mac's sound (a mono file on both).
                if let out = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: buffer.frameLength),
                   let src = buffer.floatChannelData, let dst = out.floatChannelData {
                    out.frameLength = buffer.frameLength
                    dst[0].update(from: src[0], count: Int(buffer.frameLength))
                    dst[1].update(from: src[min(1, last)], count: Int(buffer.frameLength))
                    feed(out)
                }
                played += Double(buffer.frameLength) / format.sampleRate
                let wait = played - Date().timeIntervalSince(began)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
            // Then a little silence, as a meeting goes on after the last word: the recognizers decode their last
            // piece once more and close it at the pause (with nothing more coming, the last sentence stayed as it
            // was decoded a second before, or not there at all, until Stop).
            let fileSeconds = played
            while !Task.isCancelled, played < fileSeconds + tail {
                guard let silence = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 4096) else { break }
                silence.frameLength = 4096
                for channel in 0..<2 {
                    silence.floatChannelData?[channel].update(repeating: 0, count: 4096)
                }
                feed(silence)
                played += 4096 / format.sampleRate
                let wait = played - Date().timeIntervalSince(began)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
            print("[live] replay: done after \(Int(fileSeconds)) s (and \(Int(played - fileSeconds)) s of silence)")
        }
    }

    var liveLines: [String] {
        live.utterances.map {
            "\(String(format: "%7.1f", $0.start))  \($0.speakerID ?? "-")\(live.knownNames[$0.speakerID ?? ""].map { " (\($0))" } ?? "")\($0.isFinal ? "" : " …")  \($0.text)"
        }
    }
    #endif

    /// Ends the clock, the observers and the stop notification (`MeetingRecorder` when the recording ended).
    /// How long it is recording.
    var elapsed: TimeInterval { recorder.elapsed }

    func tearDown() {
        timer?.invalidate()
        observers.cancelAll()
        NotificationCenter.default.removeObserver(self)
    }
}

/// The level of a microphone as a growing bar.
final class LevelBarView: NSView {
    var level: CGFloat = 0 { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 10).isActive = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let width = max(8, bounds.width * min(1, level))
        NSColor.brandSky.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height), xRadius: radius, yRadius: radius).fill()
    }
}
