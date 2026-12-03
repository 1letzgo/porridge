import AppKit
import AVFoundation

/// First launch: welcome, microphone access, the speech model and its download, done. The AppKit form of
/// `OnboardingView`, as a sheet on the main window.
@MainActor
enum Onboarding {
    static func showIfNeeded(in window: NSWindow?) {
        guard !UserDefaults.standard.bool(forKey: AppSettings.onboardingDoneKey) else { return }
        let controller = OnboardingController {
            // The last step showed the places: no "What's New" card after it.
            WhatsNew.dismiss()
            UserDefaults.standard.set(true, forKey: AppSettings.onboardingDoneKey)
        }
        if let content = window?.contentViewController {
            content.presentAsSheet(controller)
        } else {
            let panel = NSWindow(contentViewController: controller)
            panel.styleMask = [.titled]
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }
}

final class OnboardingController: NSViewController {
    private let onFinish: () -> Void
    private let models = ModelManager.shared
    private var observers: [Observing] = []
    private var step = 0
    private var micGranted: Bool?
    private var isDownloading = false
    private let lastStep = 3

    private let progress = NSStackView.horizontal([], spacing: Space.s)
    private let content = NSView()
    private lazy var mainButton = NSButton.push(String(localized: "Get Started")) { [weak self] in self?.next() }
    private lazy var laterButton = NSButton.push(String(localized: "Later")) { [weak self] in
        self?.step = self?.lastStep ?? 3
        self?.showStep()
    }

    // The parts of a step that change while it shows.
    private var micStatus: NSStackView?
    private var engineButtons: [SpeechEngine: NSButton] = [:]
    private var modelStatus = NSStackView()

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        for _ in 0...lastStep {
            let bar = NSBox()
            bar.boxType = .custom
            bar.borderWidth = 0
            bar.cornerRadius = 3
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.heightAnchor.constraint(equalToConstant: 6).isActive = true
            progress.addArrangedSubview(bar)
        }
        progress.distribution = .fillEqually
        progress.setAccessibilityElement(true)
        progress.setAccessibilityRole(.progressIndicator)

        content.translatesAutoresizingMaskIntoConstraints = false
        mainButton.keyEquivalent = "\r"
        mainButton.controlSize = .large
        laterButton.isBordered = false
        laterButton.contentTintColor = .controlAccentColor

        let root = NSView()
        for view in [progress, content, mainButton, laterButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 520),
            // At least this tall; a step with more text (the places of the last one, in German say) makes it taller.
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 600),
            progress.topAnchor.constraint(equalTo: root.topAnchor, constant: Space.xl),
            progress.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.xxl),
            progress.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.xxl),
            content.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: Space.m),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.xxxl),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.xxxl),
            content.bottomAnchor.constraint(equalTo: mainButton.topAnchor, constant: -Space.l),
            mainButton.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            mainButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            mainButton.bottomAnchor.constraint(equalTo: laterButton.topAnchor, constant: -6),
            laterButton.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            laterButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Space.l),
        ])
        view = root
        showStep()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await ModelManager.shared.refreshASR() }
        observers.append(Observing { [weak self] in self?.render() })
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        observers.cancelAll()
    }

    /// No Escape: the steps end with Done.
    override func cancelOperation(_ sender: Any?) {}

    // MARK: - Steps

    #if DEBUG
    /// The debug driver's `onboarding-step <n>`: that step as it shows, without asking for or downloading anything.
    func debugShow(step: Int) {
        self.step = min(max(step, 0), lastStep)
        showStep()
    }
    #endif

    private func showStep() {
        content.subviews.forEach { $0.removeFromSuperview() }
        micStatus = nil
        engineButtons = [:]
        modelStatus = NSStackView.vertical([], spacing: 6, alignment: .centerX)
        let page: NSView
        switch step {
        case 0:
            page = makePage(icon: "text.bubble.fill", title: String(localized: "Welcome to Porridge"),
                            text: String(localized: "Record meetings and notes. Porridge turns speech into text right on your device, with speaker names."))
        case 1:
            let status = NSStackView.vertical([], spacing: 10, alignment: .centerX)
            micStatus = status
            page = makePage(icon: "mic.fill", title: String(localized: "Microphone"),
                            text: String(localized: "Porridge needs the microphone to record. Audio stays on your device. DJI Mic receivers and other USB microphones work too."),
                            extra: [status])
        case 2:
            var extra: [NSView] = []
            let engines = SpeechEngine.available
            if engines.count > 1 {
                extra.append(engineChoice(.parakeet, title: "Parakeet v3", detail: String(localized: "Most accurate · 25 languages · about 480 MB")))
                if engines.contains(.apple) {
                    extra.append(engineChoice(.apple, title: String(localized: "Apple (built in)"), detail: String(localized: "Built into macOS · small language pack")))
                }
                if engines.contains(.whisper) {
                    extra.append(engineChoice(.whisper, title: "Whisper", detail: String(localized: "99 languages · about 630 MB")))
                }
            }
            let speakers = SettingsCheckbox(String(localized: "Detect speakers (about 30 MB)")) {
                UserDefaults.standard.set($0, forKey: AppSettings.speakerDetectionKey)
            }
            speakers.isOn = AppSettings.speakerDetectionEnabled
            extra.append(speakers)
            extra.append(modelStatus)
            page = makePage(icon: "arrow.down.circle.fill", title: String(localized: "Speech Model"),
                            text: String(localized: "Choose the model that turns speech into text. It runs completely on your device and is downloaded once, preferably over Wi‑Fi."),
                            extra: extra)
        default:
            // The places of the sidebar and what each is for.
            let rows: [NSView] = WhatsNew.places(mac: true).map { place in
                let icon = NSImageView(image: .symbol(place.symbol, size: 15, weight: .semibold))
                icon.contentTintColor = .brandSkyText
                icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
                let title = NSTextField.label(place.title, font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold))
                let text = NSTextField(wrappingLabelWithString: place.text)
                text.textColor = .secondaryLabelColor
                text.isSelectable = false
                text.preferredMaxLayoutWidth = 340
                let texts = NSStackView.vertical([title, text], spacing: 1)
                let row = NSStackView.horizontal([icon, texts], spacing: 10)
                row.alignment = .top
                row.widthAnchor.constraint(equalToConstant: 380).isActive = true
                return row
            }
            let list = NSStackView.vertical(rows, spacing: 10)
            page = makePage(icon: "checkmark.seal.fill", title: String(localized: "All Set"),
                            text: String(localized: "Porridge has three places in the sidebar, plus Chat and Search or Ask. Everything can be changed later in Settings."),
                            extra: [list])
        }
        content.addSubview(page)
        NSLayoutConstraint.activate([
            page.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor),
            page.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
        ])
        render()
        NSAccessibility.post(element: page, notification: .layoutChanged)
    }

    private func makePage(icon: String, title: String, text: String, extra: [NSView] = []) -> NSView {
        let image = NSImageView(image: .symbol(icon, size: 56))
        image.contentTintColor = .brandSkyText
        let titleLabel = NSTextField.label(title, font: MacType.font(.largeTitle, weight: .bold))
        titleLabel.alignment = .center
        let body = NSTextField(wrappingLabelWithString: text)
        body.textColor = .secondaryLabelColor
        body.alignment = .center
        body.preferredMaxLayoutWidth = 440
        body.isSelectable = false
        let stack = NSStackView.vertical([image, titleLabel, body] + extra, spacing: Space.l, alignment: .centerX)
        stack.setCustomSpacing(22, after: body)
        return stack
    }

    private func engineChoice(_ option: SpeechEngine, title: String, detail: String) -> NSView {
        let button = ActionButton(title: title, handler: { [weak self] in
            UserDefaults.standard.set(option.rawValue, forKey: AppSettings.speechEngineKey)
            Task { await ModelManager.shared.refreshASR() }
            self?.render()
        })
        button.setButtonType(.radio)
        button.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        engineButtons[option] = button
        let detailLabel = NSTextField.label(detail, font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor, lines: 2)
        detailLabel.preferredMaxLayoutWidth = 298
        let stack = NSStackView.vertical([button, detailLabel], spacing: Space.xxs)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        detailLabel.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 22).isActive = true
        stack.widthAnchor.constraint(equalToConstant: 320).isActive = true
        return stack
    }

    // MARK: - State

    private var asr: ModelManager.State { models.asr }

    private var canSkipModel: Bool {
        step == 2 && asr != .ready && asr != .installed
    }

    private func render() {
        guard isViewLoaded else { return }
        let state = asr
        for (index, bar) in progress.arrangedSubviews.enumerated() {
            (bar as? NSBox)?.fillColor = index <= step ? .brandSky : .separatorColor
        }
        progress.setAccessibilityLabel(String(localized: "Step \(step + 1) of \(lastStep + 1)"))

        mainButton.title = buttonTitle(state)
        mainButton.isEnabled = !isDownloading
        // Never stuck here without a connection: the model can also come later, and a running download goes on.
        laterButton.isHidden = !canSkipModel

        if let micStatus {
            micStatus.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if let micGranted {
                let label = NSTextField.label(
                    micGranted ? String(localized: "Access granted") : String(localized: "Access denied – you can change this in Settings."),
                    font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
                    color: micGranted ? .brandSkyText : .brandLinkText,
                    lines: 2
                )
                label.preferredMaxLayoutWidth = 420
                let icon = NSImageView(image: .symbol(micGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", size: 14, weight: .semibold))
                icon.contentTintColor = label.textColor
                micStatus.addArrangedSubview(NSStackView.horizontal([icon, label], spacing: 6))
                if !micGranted {
                    micStatus.addArrangedSubview(NSButton.push(String(localized: "Open Settings")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    })
                }
            }
        }

        let engine = AppSettings.speechEngine
        for (option, button) in engineButtons { button.state = option == engine ? .on : .off }

        if step == 2 {
            modelStatus.arrangedSubviews.forEach { $0.removeFromSuperview() }
            switch state {
            case .downloading(let value):
                let bar = NSProgressIndicator()
                bar.style = .bar
                bar.isIndeterminate = false
                bar.minValue = 0
                bar.maxValue = 1
                bar.doubleValue = value
                bar.translatesAutoresizingMaskIntoConstraints = false
                bar.widthAnchor.constraint(equalToConstant: 320).isActive = true
                modelStatus.addArrangedSubview(bar)
                modelStatus.addArrangedSubview(NSTextField.label(
                    String(localized: "Downloading… \(Int(value * 100)) %"), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor
                ))
            case .loading:
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.startAnimation(nil)
                modelStatus.addArrangedSubview(NSStackView.horizontal([
                    spinner, NSTextField.label(String(localized: "Preparing…"), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor),
                ]))
            case .ready, .installed:
                modelStatus.addArrangedSubview(statusLine(String(localized: "Model is on your device"), symbol: "checkmark.circle.fill", color: .brandSkyText))
            case .failed(let message):
                modelStatus.addArrangedSubview(statusLine(message, symbol: "exclamationmark.triangle.fill", color: .brandDangerText))
            case .notInstalled:
                break
            }
        }
    }

    private func statusLine(_ text: String, symbol: String, color: NSColor) -> NSView {
        let icon = NSImageView(image: .symbol(symbol, size: 13, weight: .semibold))
        icon.contentTintColor = color
        let label = NSTextField.label(text, color: color, lines: 3)
        label.preferredMaxLayoutWidth = 380
        return NSStackView.horizontal([icon, label], spacing: 6, alignment: .firstBaseline)
    }

    private func buttonTitle(_ state: ModelManager.State) -> String {
        switch step {
        case 0: return String(localized: "Get Started")
        case 1: return micGranted == nil ? String(localized: "Allow Microphone") : String(localized: "Continue")
        case 2:
            if isDownloading { return String(localized: "Downloading…") }
            if case .failed = state { return String(localized: "Try Again") }
            if state == .ready || state == .installed { return String(localized: "Continue") }
            return String(localized: "Download & Continue")
        default: return String(localized: "Done")
        }
    }

    private func next() {
        switch step {
        case 1 where micGranted == nil:
            Task {
                micGranted = await AudioRecorder.requestPermission()
                render()
            }
        case 2:
            Task { await downloadModels() }
        case lastStep:
            onFinish()
            dismiss(nil)
            if presentingViewController == nil, view.window?.sheetParent == nil { view.window?.close() }
        default:
            step += 1
            showStep()
        }
    }

    private func downloadModels() async {
        let speakerDetection = AppSettings.speakerDetectionEnabled
        if asr == .ready || asr == .installed, !speakerDetection || models.diarizer != .notInstalled {
            step += 1
            showStep()
            return
        }
        isDownloading = true
        render()
        defer {
            isDownloading = false
            render()
        }
        do {
            try await models.ensureASR()
            if speakerDetection { try? await models.ensureDiarizer() }
            // "Later" may have gone on already.
            if step == 2 {
                step = lastStep
                showStep()
            }
        } catch {
            // The error is shown in the status area; the button turns into "Try Again".
        }
    }
}
