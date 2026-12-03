import AppKit
import SwiftData

/// The voices Porridge has learned: which one is yours, what they are called, merging two that are one person, and
/// forgetting one. The Mac form of `VoicesView`.
final class VoicesSheetController: NSViewController {
    private var list = NSStackView()
    private var libraryToken: UUID?
    private static let width = SettingsMetrics.sheetWidth.regular

    override func loadView() {
        let (scroll, stack) = SettingsSheet.scrollingStack(spacing: Space.m)
        list = stack
        let done = SettingsSheet.defaultButton(String(localized: "Done")) { [weak self] in self?.dismiss(nil) }
        view = SettingsSheet.page(
            title: String(localized: "Known Voices"), content: scroll, footer: SettingsSheet.footer(right: [done]), width: Self.width, height: 480
        )
        render()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // The same person taught on two devices becomes one where that is sure; the rest is offered on the page.
        if VoiceProfiles.mergeDuplicates(context: context) > 0 { render() }
        libraryToken = Library.shared.observe { [weak self] in self?.render() }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        Library.shared.stopObserving(libraryToken)
        libraryToken = nil
    }

    private var context: ModelContext { Library.shared.context }

    /// By name, the user's own voice on top.
    private var voices: [VoiceProfile] {
        let myVoice = UserDefaults.standard.string(forKey: AppSettings.myVoiceKey) ?? ""
        let all = (try? context.fetch(FetchDescriptor<VoiceProfile>(sortBy: [SortDescriptor(\.name)]))) ?? []
        return all.sorted { ($0.id.uuidString == myVoice ? 0 : 1) < ($1.id.uuidString == myVoice ? 0 : 1) }
    }

    private func render() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let width = SettingsSheet.contentWidth(Self.width)
        let voices = voices
        for group in VoiceProfiles.sameNameGroups(voices) {
            list.addArrangedSubview(sameNameHint(group, width: width))
        }
        for voice in voices {
            list.addArrangedSubview(row(voice, among: voices, width: width))
            list.addArrangedSubview(SettingsSheet.hairline(width: width))
        }
        // Without voices the page would otherwise be empty, with nothing to say how one gets there.
        if voices.isEmpty {
            SettingsSheet.addEmptyMessage(
                to: list, title: String(localized: "No Voices"), message: String(localized: "Naming a speaker in a meeting teaches Porridge the voice."), symbol: "person.wave.2"
            )
        }
    }

    private func row(_ voice: VoiceProfile, among voices: [VoiceProfile], width: CGFloat) -> NSView {
        let isMe = voice.id.uuidString == UserDefaults.standard.string(forKey: AppSettings.myVoiceKey)
        let shown = SpeakerName.display(voice.name)
        // The name alone: the line below tells voices of one name apart by their speech.
        let name = NSTextField.label(isMe ? String(localized: "\(shown) (me)") : shown)
        let detail = NSTextField.label(String(localized: "\(voice.seconds.clockString) of speech"), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
        let me = NSButton.symbolButton(
            isMe ? "person.crop.circle.fill" : "person.crop.circle", label: isMe ? String(localized: "Not Me") : String(localized: "This Is Me"),
            tint: isMe ? .brandTaskText : .controlAccentColor
        ) { [weak self] in
            AppSettings.setMyVoice(isMe ? nil : voice)
            self?.render()
        }
        let rename = NSButton.symbolButton("pencil", label: String(localized: "Rename")) { [weak self] in self?.rename(voice) }
        let forget = NSButton.symbolButton("trash", label: String(localized: "Forget Voice"), tint: .brandDangerText) { [weak self] in self?.forget(voice) }
        var buttons: [NSView] = [me, rename]
        if voices.count > 1 {
            weak var mergeButton: NSButton?
            let merge = NSButton.symbolButton("arrow.triangle.merge", label: String(localized: "Merge With")) { [weak self] in
                guard let self, let mergeButton else { return }
                self.offerMerge(voice, among: voices, at: mergeButton)
            }
            mergeButton = merge
            buttons.append(merge)
        }
        return SettingsSheet.listRow(text: [name, detail], trailing: buttons + [forget], width: width, spacing: Space.m)
    }

    private func rename(_ voice: VoiceProfile) {
        Alerts.ask(String(localized: "Rename Voice"), placeholder: String(localized: "Name"), value: SpeakerName.display(voice.name), action: String(localized: "Save"), in: view.window) { [weak self] text in
            guard let self else { return }
            let name = SpeakerName.stored(for: text.trimmingCharacters(in: .whitespaces), current: voice.name)
            guard !name.isEmpty else { return }
            VoiceProfiles.rename(voice, to: name, context: self.context)
            self.render()
        }
    }

    /// A voice's name, with its speech where another voice has the same name: the choices of "Merge With".
    private func label(_ voice: VoiceProfile, among voices: [VoiceProfile]) -> String {
        let key = VoiceProfiles.nameKey(voice.name)
        let twins = voices.filter { VoiceProfiles.nameKey($0.name) == key }.count
        let name = SpeakerName.display(voice.name)
        return twins > 1 ? "\(name) · \(voice.seconds.clockString)" : name
    }

    /// "2 voices are named Anna · Merge": a quiet line above the list while two or more voices share a name.
    private func sameNameHint(_ group: [VoiceProfile], width: CGFloat) -> NSView {
        let text = NSTextField.label(
            String(localized: "\(group.count) voices are named \(SpeakerName.display(group.first?.name ?? ""))"),
            font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        let merge = NSButton.push(String(localized: "Merge")) { [weak self] in self?.mergeAll(group) }
        merge.controlSize = .small
        let row = NSStackView.horizontal([text, merge], spacing: Space.m)
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }

    /// "Merge With": the other voices as a menu under the button.
    private func offerMerge(_ source: VoiceProfile, among voices: [VoiceProfile], at button: NSView) {
        let menu = NSMenu()
        let head = NSMenuItem(title: String(localized: "Merge “\(SpeakerName.display(source.name))” With"), action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        // By the object: copies of one voice (the sync brought it twice) share their `id`.
        for target in voices where target.persistentModelID != source.persistentModelID {
            menu.add(label(target, among: voices)) { [weak self] in self?.confirmMerge(source, into: target) }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    private func confirmMerge(_ source: VoiceProfile, into target: VoiceProfile) {
        let message = VoiceProfiles.mergeMessage(source, into: target, context: context)
        Alerts.confirm(String(localized: "Merge Voices?"), message: message, action: String(localized: "Merge"), isDestructive: false, in: view.window) { [weak self] in
            guard let self else { return }
            VoiceProfiles.merge(source, into: target, context: self.context)
            self.render()
        }
    }

    private func mergeAll(_ group: [VoiceProfile]) {
        guard let name = group.first.map({ SpeakerName.display($0.name) }) else { return }
        let message = String(localized: "The \(group.count) voices named \(name) become one. Merge them only if they are the same person.")
        Alerts.confirm(String(localized: "Merge Voices?"), message: message, action: String(localized: "Merge"), isDestructive: false, in: view.window) { [weak self] in
            guard let self else { return }
            VoiceProfiles.mergeAll(group, context: self.context)
            self.render()
        }
    }

    private func forget(_ voice: VoiceProfile) {
        Alerts.confirm(String(localized: "Forget Voice?"), message: String(localized: "Names already given in meetings stay."), action: String(localized: "Forget Voice"), in: view.window) { [weak self] in
            guard let self else { return }
            VoiceProfiles.delete(voice, context: self.context)
            self.render()
        }
    }
}
