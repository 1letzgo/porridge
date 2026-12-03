import AppKit
import AVFoundation
import SwiftData

/// Recording, in the sections of the iPhone's: Transcription (the speech model and language, always on this Mac, the
/// microphone), Audio (Keep Audio, `AudioRetention`), Speakers (detection with its model, then the known voices) and Meeting Alerts.
final class RecordingSettingsPane: SettingsPane {
    private let models = ModelManager.shared
    private let failures = FailureWatch()
    private var libraryToken: UUID?

    private lazy var enginePopUp = SettingsPopUp { [weak self] index in
        let engines = SpeechEngine.available
        guard index >= 0, index < engines.count else { return }
        UserDefaults.standard.set(engines[index].rawValue, forKey: AppSettings.speechEngineKey)
        self?.refreshASR()
    }
    private let engineLabel = NSTextField.label(color: .secondaryLabelColor)
    private lazy var appleRow = ModelStateRow(title: "Apple Speech", subtitle: "On this device · built into the system") { [weak self] in
        Task { try? await self?.models.ensureLocalASR() }
    }
    private lazy var parakeetRow = ModelStateRow(
        title: "Parakeet TDT v3", subtitle: "On this device · 25 languages · approx. 480 MB",
        onDelete: { [weak self] in self?.confirmDelete("Parakeet TDT v3") { await ModelManager.shared.deleteASR() } },
        onCancel: { Task { await ModelManager.shared.deleteASR() } }
    ) {
        Task {
            let models = ModelManager.shared
            if AppSettings.speechEngine == .parakeet { try? await models.ensureLocalASR() } else { await models.downloadSpareParakeet() }
        }
    }
    private lazy var languagePopUp = SettingsPopUp { [weak self] index in
        let languages = AppSettings.languages
        guard index >= 0, index < languages.count else { return }
        UserDefaults.standard.set(languages[index].code, forKey: AppSettings.languageKey)
        self?.refreshASR()
    }
    private let microphoneLabel = NSTextField.label(color: .secondaryLabelColor)
    private lazy var recordsNewNotes = SettingsCheckbox("Record New Notes Automatically") {
        UserDefaults.standard.set($0, forKey: AppSettings.recordsNewNotesKey)
    }
    /// Recordings stay on this Mac after their transcript (`AudioRetention`); off: they are deleted.
    private lazy var keepAudio = SettingsCheckbox(AudioRetention.settingTitle) { [weak self] on in
        UserDefaults.standard.set(on, forKey: AudioRetention.keepAudioKey)
        self?.countOldRecordings()
    }
    /// Recordings from before that "Delete Old Recordings…" would delete (`RecordingCleanup`); the row shows while
    /// there are some and Keep Audio is off.
    private var oldRecordings = 0
    private var oldRecordingsRow: NSGridRow?
    private let oldRecordingsLabel = NSTextField.label(color: .secondaryLabelColor)
    private lazy var oldRecordingsButton = NSButton.push(RecordingCleanup.settingsAction) { [weak self] in
        guard let self, self.oldRecordings > 0 else { return }
        Alerts.askRecordingCleanup(count: self.oldRecordings, in: self.view.window)
    }
    private var cleanupToken: Observing?
    private let vocabularyCount = NSTextField.label(color: .secondaryLabelColor)
    private lazy var vocabularyButton = NSButton.push("Edit…") { [weak self] in
        self?.presentSheet(VocabularySheetController { [weak self] in self?.render() })
    }
    private lazy var speakerRow = ModelStateRow(
        title: "Speaker Model", subtitle: "pyannote · on this device · approx. 30 MB",
        onDelete: { [weak self] in self?.confirmDelete("Speaker Detection") { await ModelManager.shared.deleteDiarizer() } }
    ) {
        Task { try? await ModelManager.shared.ensureDiarizer() }
    }
    private lazy var detectSpeakers = SettingsCheckbox("Detect Speakers") { [weak self] on in
        UserDefaults.standard.set(on, forKey: AppSettings.speakerDetectionKey)
        self?.render()
    }
    private lazy var recognizeVoices = SettingsCheckbox("Recognize Known Voices") {
        UserDefaults.standard.set($0, forKey: AppSettings.voiceRecognitionKey)
    }
    private let voiceCount = NSTextField.label(color: .secondaryLabelColor)
    private lazy var voicesButton = NSButton.push("Show…") { [weak self] in
        self?.presentSheet(VoicesSheetController())
    }

    private lazy var meetingAlerts = SettingsCheckbox("Alert Before Meetings") { [weak self] on in
        if on {
            Task { @MainActor in
                await MeetingAlertScheduler.shared.enable()
                self?.render()
            }
        } else {
            MeetingAlertScheduler.shared.disable()
        }
    }
    private lazy var countdown = SettingsCheckbox("Show Countdown in Menu Bar") {
        UserDefaults.standard.set($0, forKey: MeetingAlerts.countdownKey)
        MeetingAlertController.shared.tick()
    }
    private lazy var callOffer = SettingsCheckbox("Offer to Record When a Call Starts") { on in
        UserDefaults.standard.set(on, forKey: CallDetector.enabledKey)
        CallOfferController.shared.applySetting()
    }
    private let calendarList = NSStackView.vertical([], spacing: 6)
    private var calendarIDs: [String] = []
    private lazy var calendarAccessOff = NSStackView.vertical([
        SettingsForm.footnote("Calendar access is off. Allow it in System Settings to get meeting alerts."),
        NSButton.push("Open Privacy Settings") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        },
    ], spacing: Space.s)
    private var meetingRows: [NSGridRow] = []
    private var accessRow: NSGridRow?

    private var engineRow: NSGridRow?
    private var engineLabelRow: NSGridRow?
    private var voiceRows: [NSGridRow] = []

    override func build() {
        // The sections of the iPhone's Recording: Transcription, Audio, Speakers, Meeting Alerts.
        form.section("Transcription")
        let available = SpeechEngine.available
        engineRow = form.row("Default Model", enginePopUp)
        engineLabelRow = form.row("Default Model", engineLabel)
        engineRow?.isHidden = available.count <= 1
        engineLabelRow?.isHidden = available.count > 1

        var rows: [NSView] = []
        if available.contains(.apple) { rows.append(appleRow) }
        rows.append(parakeetRow)
        form.row("Models", NSStackView.vertical(rows, spacing: Space.m), top: true)
        form.row("Language", languagePopUp)
        form.row("Microphone", microphoneLabel)
        form.row("", recordsNewNotes)
        form.row("Vocabulary", NSStackView.horizontal([vocabularyCount, vocabularyButton], spacing: Space.m))
        form.note("Names and terms Porridge should spell this way.")

        form.section("Audio")
        form.row("", keepAudio)
        oldRecordingsRow = form.row("Old Recordings", NSStackView.horizontal([oldRecordingsLabel, oldRecordingsButton], spacing: Space.m))
        oldRecordingsRow?.isHidden = true
        form.note(AudioRetention.settingFootnote)

        form.section("Speakers")
        form.row("Model", speakerRow, top: true)
        form.row("", detectSpeakers)
        voiceRows.append(form.row("", recognizeVoices))
        voiceRows.append(form.row("Known Voices", NSStackView.horizontal([voiceCount, voicesButton], spacing: Space.m)))

        form.section("Meeting Alerts")
        form.row("", meetingAlerts)
        form.note("A small window a minute before an appointment with other people or a video call, with Record and Join. Porridge only reads your calendars.")
        meetingRows.append(form.row("Calendars", calendarList, top: true))
        meetingRows.append(form.row("", countdown))
        accessRow = form.row("", calendarAccessOff)
        form.row("", callOffer)
        form.note("A small window when Zoom, Teams, FaceTime or another call app starts using the microphone, and again when the call seems to have ended. Porridge never starts or stops a recording by itself.")

        libraryToken = Library.shared.observe { [weak self] in self?.setNeedsRender() }
        // Counted again after a clean-up, and shown as running meanwhile.
        cleanupToken = Observing { [weak self] in
            _ = RecordingCleanupOffer.shared.runs
            _ = RecordingCleanupOffer.shared.isRunning
            self?.countOldRecordings()
        }
    }

    private func countOldRecordings() {
        Task { @MainActor [weak self] in
            let count = await RecordingCleanup.countForSettings()
            self?.oldRecordings = count
            self?.setNeedsRender()
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        countOldRecordings()
        microphoneLabel.stringValue = AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default Microphone"
        refreshASR()
    }

    override func render() {
        let defaults = UserDefaults.standard
        let engine = AppSettings.speechEngine
        let available = SpeechEngine.available
        enginePopUp.set(available.map(\.shortLabel), selected: available.firstIndex(of: engine))
        engineLabel.stringValue = engine.shortLabel

        appleRow.update(engine == .apple ? models.asr : .installed)
        parakeetRow.update(engine == .parakeet ? models.asr : models.spareParakeet)
        speakerRow.update(models.diarizer)

        let language = defaults.string(forKey: AppSettings.languageKey) ?? "auto"
        languagePopUp.set(AppSettings.languages.map(\.name), selected: AppSettings.languages.firstIndex { $0.code == language })
        if microphoneLabel.stringValue.isEmpty {
            microphoneLabel.stringValue = AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default Microphone"
        }
        recordsNewNotes.isOn = defaults.bool(forKey: AppSettings.recordsNewNotesKey)
        keepAudio.isOn = AudioRetention.keepsAudio(defaults)
        let running = RecordingCleanupOffer.shared.isRunning
        let showsOld = !keepAudio.isOn && (oldRecordings > 0 || running)
        if oldRecordingsRow?.isHidden != !showsOld { oldRecordingsRow?.isHidden = !showsOld }
        oldRecordingsLabel.stringValue = running ? "Deleting…" : "\(oldRecordings) transcribed"
        oldRecordingsButton.isEnabled = !running
        vocabularyCount.stringValue = Vocabulary.countText(VocabularyStore.shared.terms.count)

        let detection = defaults.bool(forKey: AppSettings.speakerDetectionKey)
        detectSpeakers.isOn = detection
        recognizeVoices.isOn = defaults.bool(forKey: AppSettings.voiceRecognitionKey)
        voiceCount.stringValue = "\((try? Library.shared.context.fetchCount(FetchDescriptor<VoiceProfile>())) ?? 0)"
        if voiceRows.first?.isHidden != !detection {
            voiceRows.forEach { $0.isHidden = !detection }
            contentChanged()
        }

        renderMeetingAlerts()

        if let message = failures.newFailure(["asr": models.asr, "spare": models.spareParakeet, "diarizer": models.diarizer]) {
            Alerts.inform("Download Failed", message: message, in: view.window)
        }
    }

    private func renderMeetingAlerts() {
        let enabled = MeetingAlerts.isEnabled
        meetingAlerts.isOn = enabled
        countdown.isOn = MeetingAlerts.showsCountdown
        callOffer.isOn = CallDetector.isEnabled()
        // Calendars of CalDAV accounts alert without EventKit's access.
        let access = CalendarHub.hasCalendars ? .granted : CalendarAccess.status
        // Only the calendars that show (Settings › Calendars & To-dos): a hidden one is not read, so it never alerts.
        let calendars = access == .granted ? CalendarAccess.eventCalendars().filter { CalendarVisibilityStore.shared.isVisible($0.id) } : []
        if calendars.map(\.id) != calendarIDs {
            calendarIDs = calendars.map(\.id)
            calendarList.setViews(calendars.map { calendar in
                let title = calendar.account.isEmpty ? calendar.title : "\(calendar.title) (\(calendar.account))"
                let box = SettingsCheckbox(title) { on in
                    var excluded = MeetingAlerts.excludedCalendars
                    if on { excluded.remove(calendar.id) } else { excluded.insert(calendar.id) }
                    MeetingAlerts.excludedCalendars = excluded
                    MeetingAlertScheduler.shared.refresh()
                }
                box.identifier = .init(calendar.id)
                return box
            }, in: .top)
        }
        let excluded = MeetingAlerts.excludedCalendars
        for case let box as SettingsCheckbox in calendarList.arrangedSubviews {
            box.isOn = !excluded.contains(box.identifier?.rawValue ?? "")
        }
        let showsList = enabled && access == .granted
        let showsAccess = enabled && access == .denied
        if meetingRows.first?.isHidden != !showsList || accessRow?.isHidden != !showsAccess {
            meetingRows.forEach { $0.isHidden = !showsList }
            accessRow?.isHidden = !showsAccess
            contentChanged()
        }
    }

    private func refreshASR() {
        Task { await ModelManager.shared.refreshASR() }
    }

    private func confirmDelete(_ name: String, delete: @escaping @MainActor () async -> Void) {
        Alerts.confirm("Delete \(name)?", message: "You can download it again at any time.", action: "Delete", in: view.window) {
            Task { await delete() }
        }
    }
}
