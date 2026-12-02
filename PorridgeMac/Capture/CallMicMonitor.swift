import CoreAudio
import Foundation

/// Which call apps and browsers use a microphone right now, from Core Audio's list of processes
/// (`kAudioHardwarePropertyProcessObjectList`, macOS 14.4): each known process (`CallApps`) is listened to for
/// `kAudioProcessPropertyIsRunningInput`, the list for processes that come and go. Nothing is recorded, tapped or
/// opened for this, and no microphone is touched; only properties are read. A process whose listener could not be
/// added is read every few seconds instead, with the same objects.
final class CallMicMonitor: @unchecked Sendable {
    /// The bundle identifiers of the known processes that use a microphone, whenever they change; on the main queue.
    var onChange: (@MainActor (Set<String>) -> Void)?

    private let queue = DispatchQueue(label: "de.letzgo.porridge.callmic")
    private var running = false
    private var listListener: AudioObjectPropertyListenerBlock?
    private var processes: [AudioObjectID: Process] = [:]
    private var pollTimer: DispatchSourceTimer?
    private var reported: Set<String>?

    private struct Process {
        let bundleID: String
        var listener: AudioObjectPropertyListenerBlock?
        var isRunningInput = false
    }

    /// Not more often than this for processes without a listener.
    private static let pollInterval: TimeInterval = 3

    private static var listAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var bundleAddress = AudioObjectPropertyAddress(
        mSelector: kAudioProcessPropertyBundleID,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var inputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioProcessPropertyIsRunningInput,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readList() }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.listAddress, queue, listener) == noErr {
                listListener = listener
            }
            readList()
        }
    }

    /// Takes every listener away again: nothing is observed after this.
    func stop() {
        queue.async { [self] in
            guard running else { return }
            running = false
            if let listListener {
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.listAddress, queue, listListener)
            }
            listListener = nil
            for (id, process) in processes {
                if let listener = process.listener {
                    AudioObjectRemovePropertyListenerBlock(id, &Self.inputAddress, queue, listener)
                }
            }
            processes = [:]
            reported = nil
            pollTimer?.cancel()
            pollTimer = nil
        }
    }

    // MARK: On the queue

    private func readList() {
        guard running else { return }
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &Self.listAddress, 0, nil, &size) == noErr else { return }
        var ids = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: Int(size) / MemoryLayout<AudioObjectID>.size)
        if !ids.isEmpty {
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.listAddress, 0, nil, &size, &ids) == noErr else { return }
            ids = Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
        }
        let current = Set(ids)
        for (id, process) in processes where !current.contains(id) {
            // The object is gone with its process; taking the listener away may fail, which does not matter.
            if let listener = process.listener {
                AudioObjectRemovePropertyListenerBlock(id, &Self.inputAddress, queue, listener)
            }
            processes[id] = nil
        }
        for id in ids where processes[id] == nil {
            guard let bundleID = Self.bundleID(of: id), CallApps.isKnown(bundleID) else { continue }
            var process = Process(bundleID: bundleID)
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readInput(of: id) }
            if AudioObjectAddPropertyListenerBlock(id, &Self.inputAddress, queue, listener) == noErr {
                process.listener = listener
            }
            process.isRunningInput = Self.isRunningInput(id) ?? false
            processes[id] = process
        }
        updatePolling()
        report()
    }

    private func readInput(of id: AudioObjectID) {
        guard running, processes[id] != nil, let value = Self.isRunningInput(id) else { return }
        processes[id]?.isRunningInput = value
        report()
    }

    /// Only for processes whose listener could not be added.
    private func updatePolling() {
        let needed = processes.values.contains { $0.listener == nil }
        if needed, pollTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            pollTimer = timer
        } else if !needed, let pollTimer {
            pollTimer.cancel()
            self.pollTimer = nil
        }
    }

    private func poll() {
        guard running else { return }
        for (id, process) in processes where process.listener == nil {
            if let value = Self.isRunningInput(id) { processes[id]?.isRunningInput = value }
        }
        report()
    }

    private func report() {
        let holders = Set(processes.values.filter(\.isRunningInput).map(\.bundleID))
        guard holders != reported else { return }
        reported = holders
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onChange?(holders) }
        }
    }

    // MARK: Reading

    private static func bundleID(of id: AudioObjectID) -> String? {
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &size, &value) == noErr, let value else { return nil }
        let string = value.takeRetainedValue() as String
        return string.isEmpty ? nil : string
    }

    private static func isRunningInput(_ id: AudioObjectID) -> Bool? {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &inputAddress, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }
}
