import AVFoundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The areas the settings are split into; one shows at a time, chosen with the pills on top. Calendars and To-dos
/// are one area again, of rows leading to each account's calendars and lists (owner, 2026-12-03: "Die Settings für
/// Calender und todo sollten auf einer seite zusammengefügt sein, aber aufgebaut wie bei todos mit untermenü"; two
/// areas from 2026-12-02).
enum SettingsArea: String, CaseIterable {
    case general, calendarsTodos, recording, ai

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .calendarsTodos: "Calendars & To-dos"
        case .recording: "Recording"
        case .ai: "AI"
        }
    }

    /// The title at the accessibility text sizes: in two lines where one would be wider than an iPhone SE (test run on
    /// afc0fe8: "Calendars & To-" was cut).
    var compactTitle: LocalizedStringKey {
        self == .calendarsTodos ? "Calendars &\nTo-dos" : title
    }
}

struct SettingsView: View {
    @Environment(ModelManager.self) private var models
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.usesSystemBars) private var usesSystemBars

    @AppStorage(AppSettings.languageKey) private var language = "auto"
    @AppStorage(AppSettings.speechEngineKey) private var engine = SpeechEngine.parakeet
    @AppStorage(AppSettings.speakerDetectionKey) private var speakerDetection = true
    @AppStorage(AppSettings.recordsNewNotesKey) private var recordsNewNotes = false
    @AppStorage(AppSettings.summarizeIncomingKey) private var summarizeIncoming = true
    /// "Summary Language": empty is Automatic (`SummaryLanguage.forSummary`).
    @AppStorage(SummaryLanguage.settingKey) private var summaryLanguage = ""
    @AppStorage(AppSettings.voiceRecognitionKey) private var voiceRecognition = true
    /// Recordings stay on this device after their transcript (`AudioRetention`); off: they are deleted.
    @AppStorage(AudioRetention.keepAudioKey) private var keepAudio = false
    /// Recordings from before that "Delete Old Recordings" would delete (`RecordingCleanup`).
    @State private var oldRecordings = 0
    @State private var askOldRecordings = false
    @State private var showTemplates = false
    @State private var showVocabulary = false
    @State private var vocabularyCount = VocabularyStore.shared.terms.count
    @State private var summaryTemplateCount = SummaryTemplate.custom.count
    /// The area of the settings that shows. Every opening of Settings starts on General (owner decision of
    /// 2026-11-27, nothing remembered between openings); a subpage or sheet pushed on top keeps the chosen one.
    @State private var area = SettingsArea.general
    @AppStorage(AppSettings.myNameKey) private var myName = ""

    @State private var defaultModel = SummaryModel.current
    @State private var chatModel = SummaryModel.chatChoice
    @State private var externalModels = SummaryModel.external
    @State private var showAddModel = false
    @State private var inputDescription = ""
    @State private var pendingDeletion: ModelKind?
    @State private var modelError: String?
    @State private var modelToRemove: SummaryModel?

    /// A downloaded model that can be deleted.
    private enum ModelKind: Identifiable {
        case speech(SpeechEngine)
        case speakers
        case summary(LocalModel)

        var id: String {
            switch self {
            case .speech(let engine): "speech.\(engine.rawValue)"
            case .speakers: "speakers"
            case .summary(let model): "summary.\(model.rawValue)"
            }
        }

        var name: String {
            switch self {
            case .speech(let engine): engine == .whisper ? "Whisper Large v3 Turbo" : "Parakeet TDT v3"
            case .speakers: String(localized: "Speaker Detection")
            case .summary(let model): model.displayName
            }
        }
    }

    /// A page of the list column (iOS), under its bar: no own stack or Done button.
    var isEmbedded = false

    /// Air above the first section, under the bar.
    private var settingsTopPadding: CGFloat {
        4
    }

    var body: some View {
        if isEmbedded {
            page
        } else {
            NavigationStack {
                page.toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    private var page: some View {
        VStack(spacing: 0) {
            // The areas of the settings as pills, like the kinds in a bowl: one area shows at a time.
            Group {
                if typeSize.isAccessibilitySize {
                    // The largest text sizes: the pills wrap, so "AI" is not hidden past the edge.
                    FlowLayout(spacing: Space.s) {
                        ForEach(SettingsArea.allCases, id: \.self) { areaPill($0) }
                    }
                    .padding(.horizontal, Space.pageMargin)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.s) {
                                ForEach(SettingsArea.allCases, id: \.self) { areaPill($0) }
                            }
                            .padding(.horizontal, Space.pageMargin)
                            .chipRowInside()
                        }
                        // The chosen area is never half past the edge (longer words than the English ones).
                        .onAppear { proxy.scrollTo(area, anchor: .center) }
                        .onChange(of: area) { withAnimation(.snappy) { proxy.scrollTo(area, anchor: .center) } }
                    }
                    .padding(.vertical, -Space.chipTapInset)
                }
            }
            .padding(.top, settingsTopPadding)
            .padding(.bottom, Look.headerGap)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            ScrollView {
                VStack(spacing: Space.sectionGap) { cards }
                    .padding(.horizontal, Space.pageMargin)
                    .padding(.top, Space.s)
                    .padding(.bottom, Space.xxxl)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
            }
        }
        .background(Color.appBackground)
        .brandNavigationTitle(String(localized: "Settings"))
        // Pushed (phone): our own bar (ChromeBar) replaces the system one; the iPad's Settings sheet keeps the system's.
        .toolbar(isEmbedded && !usesSystemBars ? .hidden : .automatic, for: .navigationBar)
        .onAppear {
            refreshInput()
            models.refreshLLM()
            refreshSummaryModels()
            summaryTemplateCount = SummaryTemplate.custom.count
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable { refreshInput() }
        }
        .alert(
            "Delete \(pendingDeletion?.name ?? String(localized: "model"))?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
        ) {
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
            Button("Delete", role: .destructive) {
                guard let kind = pendingDeletion else { return }
                pendingDeletion = nil
                Task {
                    switch kind {
                    case .speech(let engine): await models.deleteSpeech(engine)
                    case .speakers: await models.deleteDiarizer()
                    case .summary(let model): await models.deleteLLM(model)
                    }
                }
            }
        } message: {
            Text("You can download it again at any time.")
        }
        .sheet(isPresented: $showTemplates, onDismiss: { summaryTemplateCount = SummaryTemplate.custom.count }) {
            SummaryTemplatesView()
        }
        .sheet(isPresented: $showVocabulary, onDismiss: { vocabularyCount = VocabularyStore.shared.terms.count }) {
            VocabularyView()
        }
        .sheet(isPresented: $showAddModel, onDismiss: refreshSummaryModels) {
            AddModelSheet(onChange: refreshSummaryModels)
        }
        .alert("Download Failed", isPresented: Binding(get: { modelError != nil }, set: { if !$0 { modelError = nil } })) {
            Button("OK") { modelError = nil }
        } message: {
            Text(modelError ?? "")
        }
        .onChange(of: models.llm) {
            reportFailure(in: Array(models.llm.values))
            refreshSummaryModels()
        }
        .onChange(of: models.speechState(.apple)) { reportFailure(in: [models.speechState(.apple)]) }
        .onChange(of: models.speechState(.parakeet)) { reportFailure(in: [models.speechState(.parakeet)]) }
        .onChange(of: models.speechState(.whisper)) { reportFailure(in: [models.speechState(.whisper)]) }
        .onChange(of: models.diarizer) { reportFailure(in: [models.diarizer]) }
        .onChange(of: language) { Task { await models.refreshASR() } }
        .onChange(of: engine) { Task { await models.refreshASR() } }
    }

    /// The cards of the chosen area. Transcription always runs on the device.
    @ViewBuilder
    private var cards: some View {
        switch area {
        case .general:
            // The order of the Mac's General pane: who you are, sync, how bowls are sorted, note templates, hints,
            // export, about.
            youCard
            SyncCard()
            BowlsCard()
            NoteTemplatesCard()
            HintCard()
            ExportCard()
            aboutCard
        case .calendarsTodos:
            // The accounts, each leading to its calendars and to its lists with where each goes; the to-dos' own
            // settings.
            CalendarsTodosCards()
        case .recording:
            transcriptionCard
            audioCard
            speakersCard
            MeetingAlertsCard()
        case .ai:
            summaryCard
            chatCard
            modelsCard
        }
    }

    private func areaPill(_ option: SettingsArea) -> some View {
        let isOn = area == option
        return Button { withAnimation(.snappy) { area = option } } label: {
            Text(typeSize.isAccessibilitySize ? option.compactTitle : option.title)
                .multilineTextAlignment(.center)
                .font(.control)
                .foregroundStyle(isOn ? Color.brandOnNavy : .primary)
                .padding(.horizontal, Space.chipHorizontal)
                .padding(.vertical, Space.chipVertical)
                .background(isOn ? Color.brandNavy : Color.brandNavy.opacity(0.1), in: Capsule())
                .chipTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("SettingsArea-\(option.rawValue)")
    }

    // MARK: - Cards

    /// Who the user is: the summaries name them.
    private var youCard: some View {
        SettingsCard(title: String(localized: "You")) {
            TextField("Your Name", text: $myName)
                .textContentType(.name)
                .autocorrectionDisabled()
                .brandField()
        }
    }

    private var transcriptionCard: some View {
        SettingsCard(title: String(localized: "Transcription")) {
            // Built like the Models card: the default on top, then the models on this device.
            if SpeechEngine.available.count > 1 {
                MenuRow(
                    title: String(localized: "Default Model"),
                    selection: $engine,
                    options: SpeechEngine.available.map { (value: $0, title: $0.shortLabel) }
                )
            } else {
                ValueRow(title: String(localized: "Default Model"), value: engine.shortLabel)
            }
            CardDivider()

            if SpeechEngine.available.contains(.apple) {
                // Not the default: the system has it, its language pack loads once it is chosen.
                ModelRow(
                    title: String(localized: "Apple Speech"), subtitle: String(localized: "On this device · built into the system"),
                    state: engine == .apple ? models.speechState(.apple) : .installed
                ) {
                    Task { await models.downloadSpeech(.apple) }
                }
            }
            ModelRow(
                title: "Parakeet TDT v3", subtitle: String(localized: "On this device · 25 languages · approx. 480 MB"),
                state: models.speechState(.parakeet),
                onDelete: { pendingDeletion = .speech(.parakeet) },
                onCancel: { Task { await models.deleteSpeech(.parakeet) } }
            ) {
                Task { await models.downloadSpeech(.parakeet) }
            }
            if SpeechEngine.available.contains(.whisper) {
                ModelRow(
                    title: "Whisper Large v3 Turbo", subtitle: String(localized: "On this device · 99 languages · approx. 630 MB"),
                    state: models.speechState(.whisper),
                    onDelete: { pendingDeletion = .speech(.whisper) },
                    onCancel: { Task { await models.deleteSpeech(.whisper) } }
                ) {
                    Task { await models.downloadSpeech(.whisper) }
                }
            }
            CardDivider()
            MenuRow(
                title: String(localized: "Language"),
                selection: $language,
                options: AppSettings.languages.map { (value: $0.code, title: $0.name) }
            )
            CardDivider()
            ValueRow(title: String(localized: "Microphone"), value: inputDescription)
            CardDivider()
            SettingsToggle(String(localized: "Record New Notes Automatically"), isOn: $recordsNewNotes)
            CardDivider()
            // Names and terms Porridge should spell the user's way (`Vocabulary`).
            SettingsActionRow(title: String(localized: "Vocabulary"), subtitle: Vocabulary.countText(vocabularyCount)) {
                Button("Edit") { showVocabulary = true }
                    .accessibilityIdentifier("EditVocabulary")
            }
        }
    }

    /// What becomes of a recording after its transcript (`AudioRetention`): deleted, or kept on this device only.
    private var audioCard: some View {
        SettingsCard(title: String(localized: "Audio")) {
            SettingsToggle(AudioRetention.settingTitle, isOn: $keepAudio)
                .accessibilityIdentifier("KeepAudio")
            // While there are recordings from before to delete and Keep Audio is off: the same question as at launch.
            if !keepAudio, oldRecordings > 0 || cleanup.isRunning {
                CardDivider()
                SettingsActionRow(
                    title: String(localized: "Old Recordings"),
                    subtitle: cleanup.isRunning ? String(localized: "Deleting…") : String(localized: "\(oldRecordings) transcribed")
                ) {
                    // "Delete Old Recordings" takes two lines in the pill; the row's title says what it deletes.
                    Button("Delete") { askOldRecordings = true }
                        .accessibilityLabel(RecordingCleanup.settingsAction)
                        .disabled(cleanup.isRunning)
                        .accessibilityIdentifier("DeleteOldRecordings")
                }
            }
            SettingsFootnote(AudioRetention.settingFootnote)
        }
        .task(id: "\(keepAudio)-\(cleanup.runs)") { oldRecordings = await RecordingCleanup.countForSettings() }
        .alert(RecordingCleanup.title, isPresented: $askOldRecordings) {
            Button(RecordingCleanup.deleteAction, role: .destructive) { RecordingCleanup.answer(.delete) }
            Button(RecordingCleanup.keepAction) { RecordingCleanup.answer(.keepAudio) }
            Button(RecordingCleanup.laterAction, role: .cancel) { RecordingCleanup.answer(.notNow) }
        } message: {
            Text(RecordingCleanup.message(count: oldRecordings))
        }
    }

    private var cleanup: RecordingCleanupOffer { RecordingCleanupOffer.shared }

    /// Who said what: speaker detection with its model, then known voices.
    private var speakersCard: some View {
        SettingsCard(title: String(localized: "Speakers")) {
            ModelRow(
                title: String(localized: "Speaker Model"), subtitle: String(localized: "pyannote · on this device · approx. 30 MB"), state: models.diarizer,
                onDelete: { pendingDeletion = .speakers }
            ) {
                Task { try? await models.ensureDiarizer() }
            }
            CardDivider()
            SettingsToggle(String(localized: "Detect Speakers"), isOn: $speakerDetection)
            if speakerDetection {
                CardDivider()
                SettingsToggle(String(localized: "Recognize Known Voices"), isOn: $voiceRecognition)
                CardDivider()
                VoicesRow()
            }
        }
    }

    private var summaryCard: some View {
        SettingsCard(title: String(localized: "Summary")) {
            if SummaryModel.available.isEmpty {
                ValueRow(title: String(localized: "Default Model"), value: String(localized: "None added"))
            } else {
                MenuRow(
                    title: String(localized: "Default Model"),
                    selection: Binding(get: { defaultModel }, set: {
                        defaultModel = $0
                        SummaryModel.current = $0
                    }),
                    options: SummaryModel.available.map { (value: $0, title: $0.name) }
                )
            }
            CardDivider()

            // Links, images, files, shared text and imported audio are summarized as they come in (`AutoSummary`).
            SettingsToggle(String(localized: "Summarize Incoming Entries"), isOn: $summarizeIncoming)
            CardDivider()
            // The language every summary is written in; Automatic writes in the language of what is summarized.
            MenuRow(
                title: String(localized: "Summary Language"),
                selection: Binding(get: { SummaryLanguage.choices.contains(summaryLanguage) ? summaryLanguage : "" }, set: { summaryLanguage = $0 }),
                options: SummaryLanguage.settingOptions.map { (value: $0.code, title: $0.name) }
            )
            .accessibilityIdentifier("SummaryLanguage")
            CardDivider()
            SettingsActionRow(title: String(localized: "Summary Templates"), subtitle: settingsTemplateCount(summaryTemplateCount)) {
                Button("Edit") { showTemplates = true }
            }
        }
    }

    private var chatCard: some View {
        SettingsCard(title: String(localized: "Chat")) {
            if SummaryModel.available.isEmpty {
                ValueRow(title: String(localized: "Chat Model"), value: String(localized: "None added"))
            } else {
                // The chat may answer with another model than the summaries ("Same as Default" is the default).
                MenuRow(
                    title: String(localized: "Chat Model"),
                    selection: Binding(get: { chatModel }, set: {
                        chatModel = $0
                        SummaryModel.chatChoice = $0
                    }),
                    options: [(value: SummaryModel?.none, title: String(localized: "Same as Default"))]
                        + SummaryModel.available.map { (value: Optional($0), title: $0.name) }
                )
                if let hint = SummaryModel.chat.sendsHint(.question) {
                    SettingsFootnote(hint)
                }
            }
        }
    }

    /// The models on this device and in the cloud (the default model is the first row of the Summary card).
    private var modelsCard: some View {
        SettingsCard(title: String(localized: "Models")) {
            if AppleLLM.availability == .available {
                ModelRow(
                    title: LocalModel.apple.displayName, subtitle: String(localized: "On this device · built into the system"),
                    state: .installed
                ) {}
            }
            ForEach(addedLocalModels) { model in
                ModelRow(
                    title: model.displayName,
                    subtitle: String(localized: "On this device · \(model.sizeText)"),
                    state: models.llmState(model),
                    onDelete: { pendingDeletion = .summary(model) },
                    onCancel: { Task { await models.deleteLLM(model) } }
                ) {
                    Task { await models.downloadLLM(model) }
                }
            }
            ForEach(externalModels) { model in
                ModelRow(
                    title: model.name, subtitle: model.place, state: .installed,
                    onDelete: { modelToRemove = model }
                ) {}
                .alert(
                    "Remove \(model.name)?",
                    isPresented: .init(get: { modelToRemove?.id == model.id }, set: { if !$0 { modelToRemove = nil } })
                ) {
                    Button("Cancel", role: .cancel) {}
                    Button("Remove", role: .destructive) {
                        SummaryModel.remove(model)
                        refreshSummaryModels()
                    }
                } message: {
                    Text("You can add it again at any time.")
                }
            }
            CardDivider()
            SettingsActionRow(title: String(localized: "Add Model")) {
                Button("Add") { showAddModel = true }
            }
        }
    }

    /// On the device or on the way there. The others are offered in `AddModelSheet`.
    private var addedLocalModels: [LocalModel] {
        LocalModel.downloadable.filter { model in
            switch models.llmState(model) {
            case .installed, .ready, .downloading, .loading: true
            default: false
            }
        }
    }

    /// The default must be something that can be chosen.
    private func refreshSummaryModels() {
        SummaryModel.repairCurrent()
        defaultModel = SummaryModel.current
        chatModel = SummaryModel.chatChoice
        externalModels = SummaryModel.external
    }

    private var aboutCard: some View {
        SettingsCard(title: String(localized: "About")) {
            ValueRow(
                title: String(localized: "Version"),
                value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
            )
            CardDivider()
            AcknowledgementsRow()
        }
    }

    /// A failed download or load is shown as a warning, not only as small text in the row.
    private func reportFailure(in states: [ModelManager.State]) {
        for state in states {
            if case .failed(let message) = state {
                modelError = message
                return
            }
        }
    }

    /// Shows which microphone would be used right now (e.g. a plugged-in DJI receiver).
    private func refreshInput() {
        let session = AVAudioSession.sharedInstance()
        let isRecording = RecordingCenter.stop != nil
        if !isRecording {
            // The system only lists external inputs once the session is set up for recording. Only set up, not
            // activated: activating would stop the music or podcast of other apps just for showing this row.
            try? session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothHFP])
        }
        let inputs = session.availableInputs ?? []
        let current = session.currentRoute.inputs.first
        let input = inputs.first { $0.portType != .builtInMic } ?? current ?? inputs.first
        if let input {
            let channels = isRecording && input.uid == current?.uid ? session.inputNumberOfChannels : (input.channels?.count ?? 1)
            inputDescription = channels > 1 ? String(localized: "\(input.portName) · \(channels) channels") : input.portName
        } else {
            inputDescription = String(localized: "Default Microphone")
        }
    }
}

// MARK: - Building blocks

/// Whether the notes sync through iCloud between the user's Apple devices. Switching asks first (the switch stays
/// until confirmed) and takes effect at the next launch.
private struct SyncCard: View {
    @AppStorage(SyncSettings.key) private var mode: SyncMode = .iCloud
    /// The mode the user switched to, while the question is open.
    @State private var asking: SyncMode?

    var body: some View {
        SettingsCard(title: String(localized: "Sync")) {
            SettingsToggle(String(localized: "iCloud Sync"), isOn: Binding(get: { mode == .iCloud }, set: { asking = $0 ? .iCloud : .off }))
            // On, but the store could not be set up with iCloud in this run (`AppContainer.syncProblem`).
            if let problem = AppContainer.syncProblem {
                SettingsFootnote(problem, isError: true)
            }
        }
        .alert(
            asking?.confirmTitle ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            presenting: asking
        ) { target in
            Button(target.confirmAction, role: target == .off ? .destructive : nil) { mode = target }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text(target.confirmMessage)
        }
    }
}

/// "To-do Reminders": the notifications of to-dos with a reminder, on this device (on by default). Off plans none and
/// keeps the times; on asks for notifications the first time when a reminder is set. Denied: where to allow them.
/// Then Today's evening (`TodaySettings`, this device only): "Day Ends At" (18:00–23:30) and "Evening Review", the card
/// "Still Open Today" from two hours before.
struct TodoRemindersCard: View {
    @AppStorage(TodoReminders.enabledKey) private var enabled = true
    @AppStorage(TodaySettings.dayEndsAtKey) private var dayEndsAt = TodaySettings.defaultDayEndsAt
    @AppStorage(TodaySettings.eveningReviewKey) private var eveningReview = true
    private let scheduler = TodoReminderScheduler.shared

    var body: some View {
        SettingsCard(title: String(localized: "To-dos")) {
            SettingsToggle(String(localized: "To-do Reminders"), isOn: Binding(get: { enabled }, set: { scheduler.setEnabled($0) }))
            if enabled, scheduler.permission == .denied {
                SettingsFootnote(String(localized: "Notifications are off for Porridge. Allow them in the Settings app to be reminded."), isError: true)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
            CardDivider()
            MenuRow(
                title: String(localized: "Day Ends At"),
                selection: Binding(get: { TodaySettings.clamped(dayEndsAt) }, set: { TodaySettings.setDayEndsAt($0) }),
                options: TodaySettings.dayEndChoices.map { (value: $0, title: TodaySettings.timeTitle($0)) }
            )
            CardDivider()
            SettingsToggle(String(localized: "Evening Review"), isOn: Binding(get: { eveningReview }, set: { TodaySettings.setEveningReview($0) }))
        }
        .task { await scheduler.refresh() }
    }
}

/// How the bowls are ordered in the Bowls place and the Mac's sidebar, the pinned ones always first (on this device).
private struct BowlsCard: View {
    @AppStorage(HomeList.bowlOrderKey) private var order = HomeList.BowlOrder.lastChange

    var body: some View {
        SettingsCard(title: String(localized: "Bowls")) {
            MenuRow(
                title: String(localized: "Sort Bowls By"),
                selection: $order,
                options: HomeList.BowlOrder.allCases.map { (value: $0, title: $0.title) }
            )
        }
    }
}

/// The quiet hint of the day at the top of Today ("12 entries in the Inbox"): on or off, on this device.
private struct HintCard: View {
    @AppStorage(DailyHint.enabledKey) private var enabled = true

    var body: some View {
        SettingsCard(title: String(localized: "Hints")) {
            SettingsToggle(String(localized: "Daily Hint in Today"), isOn: $enabled)
        }
    }
}
