import AVFoundation
import SwiftUI

/// First-launch wizard: welcome, microphone access, choose the speech model and download it.
struct OnboardingView: View {
    var onFinish: () -> Void

    @Environment(ModelManager.self) private var models
    @AppStorage(AppSettings.speechEngineKey) private var engine = SpeechEngine.parakeet
    @AppStorage(AppSettings.speakerDetectionKey) private var speakerDetection = true

    @State private var step = 0
    @State private var micGranted: Bool?
    @State private var isDownloading = false

    private let lastStep = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                ForEach(0...lastStep, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Color.brandSky : Look.hairline)
                        .frame(height: 6)
                }
            }
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.xl)

            Group {
                switch step {
                case 0: welcome
                case 1: microphone
                case 2: modelStep
                default: ready
                }
            }
            .frame(maxWidth: 520, maxHeight: .infinity)
            .padding(.horizontal, Space.xxl)
            .transition(Motion.slide(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading))))
            .id(step)

            Button(action: next) {
                Text(buttonTitle)
            }
            .buttonStyle(ChunkyButtonStyle())
            .disabled(isDownloading)
            .padding(.horizontal, Space.xxl)
            .padding(.bottom, canSkipModel ? Space.s : Space.xxl)
            .frame(maxWidth: 520)

            // Never stuck here without a connection: the model can also come later, and a running download goes on.
            if canSkipModel {
                Button("Later") { step = lastStep }
                    .frame(minHeight: 44)
                    .padding(.bottom, Space.m)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appGroupedBackground)
        .interactiveDismissDisabled()
        .animation(.snappy, value: step)
        .task { await models.refreshASR() }
    }

    // MARK: - Steps

    private var welcome: some View {
        page(icon: "text.bubble.fill", title: String(localized: "Welcome to Porridge"),
             text: String(localized: "Record meetings and notes. Porridge turns speech into text right on your device, with speaker names.")) {
            EmptyView()
        }
    }

    private var microphone: some View {
        page(icon: "mic.fill", title: String(localized: "Microphone"),
             text: String(localized: "Porridge needs the microphone to record. Audio stays on your device. DJI Mic receivers and other USB microphones work too.")) {
            if let micGranted {
                Label(micGranted ? "Access granted" : "Access denied – you can change this in Settings.",
                      systemImage: micGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(micGranted ? Color.brandSkyText : .brandLinkText)
                    .font(.headline)
                if !micGranted {
                    Button("Open Settings", action: openMicrophoneSettings)
                        .buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    private var modelStep: some View {
        page(icon: "arrow.down.circle.fill", title: String(localized: "Speech Model"),
             text: String(localized: "Choose the model that turns speech into text. It runs completely on your device and is downloaded once, preferably over Wi‑Fi.")) {
            VStack(spacing: Space.m) {
                let engines = SpeechEngine.available
                if engines.count > 1 {
                    engineCard(.parakeet, title: "Parakeet v3", detail: String(localized: "Most accurate · 25 languages · about 480 MB"))
                    if engines.contains(.apple) {
                        engineCard(.apple, title: String(localized: "Apple (built in)"), detail: String(localized: "Built into iOS · small language pack"))
                    }
                    if engines.contains(.whisper) {
                        engineCard(.whisper, title: "Whisper", detail: String(localized: "99 languages · about 630 MB"))
                    }
                }
                Toggle("Detect speakers (about 30 MB)", isOn: $speakerDetection)
                    .padding(Space.cardPadding)
                    .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                modelStatus
            }
        }
    }

    /// The last page shows the tab bar from left to right (the places, Search with “✦ Ask” in its field, "+") and what each
    /// is for.
    private var ready: some View {
        page(icon: "checkmark.seal.fill", title: String(localized: "All Set"),
             text: String(localized: "Porridge has four tabs, with “+” beside them to add and Chat in Search:")) {
            VStack(alignment: .leading, spacing: Space.m) {
                ForEach(WhatsNew.places(mac: false), id: \.self) { place in
                    HStack(alignment: .top, spacing: Space.m) {
                        SymbolImage(place.symbol, textStyle: .body)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.brandSkyText)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text(place.title).font(.headline)
                            Text(place.text).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(Space.cardPadding)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - Pieces

    private func page<Content: View>(icon: String, title: String, text: String,
                                      @ViewBuilder extra: () -> Content) -> some View {
        // Centred while it fits; with large text it scrolls instead of being cut off.
        let content = VStack(spacing: Space.l) {
            Image(systemName: icon)
                .font(.system(size: 64))
                .foregroundStyle(Color.brandSkyText)
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            extra()
        }
        .padding(.vertical, Space.xl)
        return ViewThatFits(in: .vertical) {
            VStack { Spacer(minLength: 0); content; Spacer(minLength: 0) }
            ScrollView { content }
        }
    }

    private func engineCard(_ option: SpeechEngine, title: String, detail: String) -> some View {
        Button {
            engine = option
            Task { await models.refreshASR() }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: engine == option ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(engine == option ? Color.brandSkyText : .secondary)
                    .font(.title3)
            }
            .padding(Space.cardPadding)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(engine == option ? Color.brandSky : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var modelStatus: some View {
        switch models.asr {
        case .downloading(let progress):
            VStack(spacing: Space.s) {
                ProgressView(value: progress)
                Text("Downloading… \(Int(progress * 100)) %").font(.caption).foregroundStyle(.secondary)
            }
        case .loading:
            HStack { ProgressView(); Text("Preparing…").font(.caption).foregroundStyle(.secondary) }
        case .ready, .installed:
            Label("Model is on your device", systemImage: "checkmark.circle.fill").foregroundStyle(Color.brandSkyText)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.brandDangerText).font(.footnote)
        case .notInstalled:
            EmptyView()
        }
    }

    private var canSkipModel: Bool {
        step == 2 && models.asr != .ready && models.asr != .installed
    }

    private func openMicrophoneSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private var buttonTitle: String {
        switch step {
        case 0: String(localized: "Get Started")
        case 1: micGranted == nil ? String(localized: "Allow Microphone") : String(localized: "Continue")
        case 2:
            if isDownloading { String(localized: "Downloading…") }
            else if case .failed = models.asr { String(localized: "Try Again") }
            else if models.asr == .ready || models.asr == .installed { String(localized: "Continue") }
            else { String(localized: "Download & Continue") }
        default: String(localized: "Done")
        }
    }

    private func next() {
        switch step {
        case 1 where micGranted == nil:
            Task { micGranted = await AudioRecorder.requestPermission() }
        case 2:
            Task { await downloadModels() }
        case lastStep:
            onFinish()
        default:
            step += 1
        }
    }

    private func downloadModels() async {
        if models.asr == .ready || models.asr == .installed, !speakerDetection || models.diarizer != .notInstalled {
            step += 1
            return
        }
        isDownloading = true
        defer { isDownloading = false }
        do {
            try await models.ensureASR()
            if speakerDetection { try? await models.ensureDiarizer() }
            // "Later" may have gone on already.
            if step == 2 { step = lastStep }
        } catch {
            // The error is shown in the status area; the button turns into "Try Again".
        }
    }
}
