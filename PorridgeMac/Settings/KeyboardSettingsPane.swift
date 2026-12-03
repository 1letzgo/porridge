import AppKit
import AVFoundation
import Carbon.HIToolbox

/// Settings › Keyboard (the former Dictation and Shortcuts tabs in one): dictation anywhere on the Mac (its shortcut,
/// how it behaves, the two permissions it needs), then the other system-wide shortcuts (recording a meeting now, Search
/// or Ask), each changed by clicking it and pressing new keys. A shortcut that clashes with another one, with macOS or
/// with a menu command is refused and the reason shows below it; one another app holds is reported after registering.
/// The settings keep their keys (`DictationSettings`, `GlobalShortcutAction`).
final class KeyboardSettingsPane: SettingsPane {
    private let controller = DictationController.shared

    private lazy var enabled = SettingsCheckbox(String(localized: "Dictate with a Shortcut")) { [weak self] on in
        UserDefaults.standard.set(on, forKey: DictationSettings.enabledKey)
        DictationController.shared.reloadShortcut()
        self?.render()
    }
    private lazy var recorder = ShortcutRecorderControl { [weak self] in self?.render() }
    private var hint = NSTextField()
    private var hintRow: NSGridRow?
    private lazy var modePopUp = SettingsPopUp { index in
        let modes = DictationMode.allCases
        guard index >= 0, index < modes.count else { return }
        UserDefaults.standard.set(modes[index].rawValue, forKey: DictationSettings.modeKey)
        DictationController.shared.reloadShortcut()
    }
    private lazy var sounds = SettingsCheckbox(String(localized: "Play Sounds")) {
        UserDefaults.standard.set($0, forKey: DictationSettings.soundsKey)
    }
    private lazy var keepClipboard = SettingsCheckbox(String(localized: "Restore the Clipboard After Pasting")) {
        UserDefaults.standard.set($0, forKey: DictationSettings.keepClipboardKey)
    }
    private let microphone = PermissionControl()
    private let accessibility = PermissionControl()
    private var accessibilityHintRow: NSGridRow?
    /// The other system-wide shortcuts (dictation's is above).
    private var shortcutRecorders: [GlobalShortcutAction: ShortcutRecorderControl] = [:]
    private var shortcutNotes: [GlobalShortcutAction: (row: NSGridRow, label: NSTextField)] = [:]
    private var clearButtons: [GlobalShortcutAction: NSButton] = [:]
    private static let otherShortcuts = GlobalShortcutAction.allCases.filter { $0 != .dictation }
    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?

    override func build() {
        form.section(String(localized: "Dictation"))
        form.row("", enabled)
        form.row(String(localized: "Shortcut"), recorder)
        let hintNote = form.note()
        hint = hintNote.label
        hintRow = hintNote.row
        form.row(String(localized: "Mode"), modePopUp)
        form.row("", sounds)
        form.row("", keepClipboard)

        form.section(String(localized: "Permissions"))
        form.row(String(localized: "Microphone"), microphone)
        form.row(String(localized: "Accessibility"), accessibility)
        let note = form.note(
            String(localized: "Switch Porridge on under Accessibility in System Settings. If it is already on there, switch it off and on again — macOS forgets the permission when the app was replaced.")
        )
        accessibilityHintRow = note.row

        form.section(String(localized: "Shortcuts"))
        for action in Self.otherShortcuts {
            let recorder = ShortcutRecorderControl(action: action) { [weak self] in self?.render() }
            shortcutRecorders[action] = recorder
            let clear = NSButton.push(String(localized: "Clear")) { [weak self] in
                self?.shortcutRecorders[action]?.stop()
                action.set(nil)
                self?.render()
            }
            clear.controlSize = .small
            clearButtons[action] = clear
            form.row(action.title, NSStackView.horizontal([recorder, clear], spacing: Space.s))
            shortcutNotes[action] = form.note()
        }

        microphone.onAllow = { [weak self] in
            if AVAudioApplication.shared.recordPermission == .undetermined {
                Task {
                    _ = await AVAudioApplication.requestRecordPermission()
                    self?.permissionsChanged()
                }
            } else {
                Self.openPrivacy("Privacy_Microphone")
            }
        }
        accessibility.onAllow = { TextInserter.requestAccess() }
        accessibility.setAccessibilityHelp(String(localized: "Needed to paste the dictated text"))

        // Back from System Settings: a permission may have been given in the meantime.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.permissionsChanged() }
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // The permissions are given outside the app: re-read them every second until they are there.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard !TextInserter.canPaste || AVAudioApplication.shared.recordPermission != .granted else { return }
                self?.permissionsChanged()
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        timer?.invalidate()
        timer = nil
        stopRecording()
    }

    func stopRecording() {
        recorder.stop()
        shortcutRecorders.values.forEach { $0.stop() }
    }

    private func permissionsChanged() {
        if DictationController.shared.shortcutNeedsAccessibility, TextInserter.canPaste {
            DictationController.shared.reloadShortcut()
        }
        render()
    }

    override func render() {
        let defaults = UserDefaults.standard
        let isEnabled = defaults.bool(forKey: DictationSettings.enabledKey)
        enabled.isOn = isEnabled
        recorder.refresh()

        if let problem = recorder.problem {
            hint.stringValue = problem
            hint.textColor = .brandDangerText
        } else if controller.shortcutUnavailable, isEnabled {
            hint.stringValue = String(localized: "Another app already uses this shortcut. Choose a different one.")
            hint.textColor = .brandDangerText
        } else if controller.shortcutNeedsAccessibility, isEnabled {
            hint.stringValue = String(localized: "A modifier key on its own needs the Accessibility permission (below).")
            hint.textColor = .secondaryLabelColor
        } else {
            hint.stringValue = ""
        }
        // The line shows only while there is something wrong to say.
        let hidesHint = hint.stringValue.isEmpty
        if hintRow?.isHidden != hidesHint {
            hintRow?.isHidden = hidesHint
            contentChanged()
        }

        let mode = DictationSettings.mode
        modePopUp.set(DictationMode.allCases.map(\.label), selected: DictationMode.allCases.firstIndex(of: mode))
        sounds.isOn = defaults.bool(forKey: DictationSettings.soundsKey)
        keepClipboard.isOn = defaults.bool(forKey: DictationSettings.keepClipboardKey)

        microphone.show(granted: AVAudioApplication.shared.recordPermission == .granted, allowLabel: String(localized: "Allow Microphone"))
        let canPaste = TextInserter.canPaste
        accessibility.show(granted: canPaste, allowLabel: String(localized: "Allow Accessibility (to paste)"))
        if accessibilityHintRow?.isHidden != canPaste {
            accessibilityHintRow?.isHidden = canPaste
            contentChanged()
        }
        renderShortcuts()
    }

    private func renderShortcuts() {
        let shortcuts = GlobalShortcuts.shared
        var changed = false
        for action in Self.otherShortcuts {
            shortcutRecorders[action]?.refresh()
            clearButtons[action]?.isEnabled = action.key != nil
            guard let (row, note) = shortcutNotes[action] else { continue }
            // A line under the shortcut only for a problem.
            if let problem = shortcutRecorders[action]?.problem {
                note.stringValue = problem
            } else if action.key != nil, shortcuts.unavailable.contains(action) {
                note.stringValue = String(localized: "Another app already uses this shortcut. Choose a different one.")
            } else {
                note.stringValue = ""
            }
            note.textColor = .brandDangerText
            if row.isHidden != note.stringValue.isEmpty {
                row.isHidden = note.stringValue.isEmpty
                changed = true
            }
        }
        if changed { contentChanged() }
    }

    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A permission: "Allowed" when it is given, otherwise an "Allow" button.
private final class PermissionControl: NSStackView {
    var onAllow: (() -> Void)?
    private let status = NSTextField.label(color: .secondaryLabelColor)
    private lazy var allow = NSButton.push(String(localized: "Allow")) { [weak self] in self?.onAllow?() }

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 6
        status.stringValue = String(localized: "Allowed")
        addArrangedSubview(status)
        addArrangedSubview(allow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(granted: Bool, allowLabel: String) {
        status.isHidden = !granted
        allow.isHidden = granted
        allow.setAccessibilityLabel(allowLabel)
    }
}

/// Click, then press the new shortcut: a key with modifiers, or (for dictation) one of the right-hand modifier keys
/// on its own. Escape cancels. A shortcut that clashes with another of Porridge's, with macOS or with a menu command
/// is not taken: `problem` says why.
final class ShortcutRecorderControl: NSButton {
    private var recording = false
    private var monitor: Any?
    private var flagsMonitor: Any?
    private var onChange: (() -> Void)?
    private var shortcutAction: GlobalShortcutAction = .dictation
    /// Why the last key pressed was not taken; nil once one is.
    private(set) var problem: String?

    convenience init(action: GlobalShortcutAction = .dictation, onChange: @escaping () -> Void) {
        self.init(frame: .zero)
        shortcutAction = action
        self.onChange = onChange
        bezelStyle = .push
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        refresh()
    }

    private var currentDescription: String {
        if shortcutAction == .dictation { return DictationSettings.shortcutDescription }
        return shortcutAction.key.map { DictationSettings.description(modifiers: UInt32($0.modifiers), keyLabel: $0.label) } ?? String(localized: "None")
    }

    func refresh() {
        title = recording ? String(localized: "Press Shortcut…") : currentDescription
        setAccessibilityLabel(recording ? String(localized: "Press the new shortcut") : String(localized: "Shortcut: \(currentDescription)"))
        setAccessibilityHelp(String(localized: "Click, then press a key combination"))
    }

    @objc private func clicked() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        problem = nil
        refresh()
        // The current shortcuts are pressed here to choose them again, not to dictate or record.
        GlobalShortcuts.shared.suspend()
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard self?.shortcutAction.allowsModifierOnly == true else { return event }
            let keyCode = Int(event.keyCode)
            guard let label = DictationSettings.modifierKeyLabels[keyCode],
                  let mask = ModifierKeyMonitor.mask(for: keyCode),
                  CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)).contains(mask)
            else { return event }
            self?.save(keyCode: keyCode, modifiers: 0, label: label)
            return nil
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Int(event.keyCode) == kVK_Escape {
                self?.stop()
                return nil
            }
            let modifiers = DictationSettings.carbonModifiers(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
            // Plain typing keys would stop working everywhere: ask for a modifier (function keys may stand alone).
            // Shift alone is no modifier for this: ⇧A is the capital letter.
            guard modifiers & ~UInt32(shiftKey) != 0 || DictationSettings.isFunctionKey(Int(event.keyCode)) else {
                NSSound.beep()
                return nil
            }
            self?.save(keyCode: Int(event.keyCode), modifiers: Int(modifiers), label: DictationSettings.label(for: event))
            return nil
        }
    }

    private func save(keyCode: Int, modifiers: Int, label: String) {
        let key = ShortcutKey(keyCode: keyCode, modifiers: modifiers, label: label)
        if let conflict = GlobalShortcuts.shared.conflict(for: key, action: shortcutAction) {
            NSSound.beep()
            problem = conflict + " " + String(localized: "Choose a different one.")
            stop()
            return
        }
        problem = nil
        recording = false
        shortcutAction.set(key)
        stop(wasRecording: true)
    }

    func stop() {
        stop(wasRecording: recording)
    }

    private func stop(wasRecording was: Bool) {
        // Back on, with the old shortcut or the new one.
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        monitor = nil
        flagsMonitor = nil
        if was {
            GlobalShortcuts.shared.reload()
            refresh()
            onChange?()
        }
    }
}
