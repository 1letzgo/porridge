import AppKit

/// The alert a minute before a meeting (`MeetingAlerts`): a small floating panel in the top right corner that does
/// not take the focus from the app in use, with Record (a Record Meeting for the appointment) and Join (its video
/// link). It also drives the countdown in the menu bar. The calendar is only read.
@MainActor
final class MeetingAlertController: NSObject {
    static let shared = MeetingAlertController()

    /// Called on every tick: the menu bar countdown follows.
    var onTick: (() -> Void)?

    private var timer: Timer?
    private var panel: MeetingAlertPanel?
    private var shown = Set<String>()
    /// When an alert was last answered (Record, Join or dismissed).
    private var lastAnswered: Date?

    /// An alert is up, or one was answered within the last minutes: the call it is about is not offered a second
    /// time when its app takes the microphone (`CallOfferController`).
    func coversCall(now: Date = Date()) -> Bool {
        if panel != nil { return true }
        if let lastAnswered { return now.timeIntervalSince(lastAnswered) < CallDetector.eventWindow }
        return false
    }

    private let scheduler = MeetingAlertScheduler.shared

    /// The next meeting that alerts, still to come or just begun.
    var next: CalendarAppointment? { scheduler.upcoming.first }

    func start() {
        scheduler.onChange = { [weak self] in self?.tick() }
        scheduler.start()
        tick()
        // Back from sleep: the meetings are read again and a due alert comes at once.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MeetingAlertScheduler.shared.refresh() }
        }
    }

    func tick() {
        let now = Date()
        scheduler.refreshIfStale(now: now)
        if let panel, now > panel.appointment.start.addingTimeInterval(5 * 60) || !MeetingAlerts.isEnabled {
            close()
        }
        if MeetingAlerts.isEnabled, panel == nil, !MeetingRecorder.isRecording,
           let due = scheduler.upcoming.first(where: { MeetingAlerts.isAlertDue(start: $0.start, now: now) && !shown.contains(MeetingAlerts.alertKey($0)) }) {
            shown.insert(MeetingAlerts.alertKey(due))
            show(due)
        }
        onTick?()
        scheduleNextTick(now: now)
    }

    /// Ticks often only while it matters: a meeting (or its countdown) is near, or an alert is up. Otherwise one
    /// timer for when the next meeting comes near, at most a few minutes on (the calendar is read again then); none
    /// while alerts are off (turning them on reads the calendar, and that ticks).
    private func scheduleNextTick(now: Date) {
        timer?.invalidate()
        timer = nil
        guard MeetingAlerts.isEnabled else { return }
        let near = MeetingAlerts.countdownWindow + 60
        let interval: TimeInterval
        if panel != nil {
            interval = 15
        } else if let next {
            let until = next.start.timeIntervalSince(now)
            interval = until <= near ? 15 : min(5 * 60, max(15, until - near))
        } else {
            interval = 5 * 60
        }
        let timer = Timer(timeInterval: interval, repeats: false) { _ in
            MainActor.assumeIsolated { MeetingAlertController.shared.tick() }
        }
        timer.tolerance = min(10, interval / 5)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func show(_ appointment: CalendarAppointment) {
        let panel = MeetingAlertPanel(appointment: appointment)
        panel.onRecord = { [weak self] in
            self?.lastAnswered = Date()
            self?.close()
            Self.record(appointment)
        }
        panel.onJoin = { [weak self] in
            self?.lastAnswered = Date()
            self?.close()
            Self.join(appointment)
        }
        panel.onClose = { [weak self] in
            self?.lastAnswered = Date()
            self?.close()
        }
        panel.present()
        self.panel = panel
        // An offer for a call that is up gives way to the meeting's own alert.
        CallOfferController.shared.evaluate()
    }

    private func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// A Record Meeting for the appointment (or for a call without one), in the front window.
    static func record(_ appointment: CalendarAppointment?) {
        NSApp.activateUnlessTesting()
        if MeetingRecorder.isRecording {
            MeetingRecorder.reveal()
            return
        }
        Capture.startRecording(for: appointment, state: MainWindowController.front.state)
    }

    /// Opens the video link in its app or the browser; Porridge stays in the back.
    static func join(_ appointment: CalendarAppointment) {
        if let url = appointment.videoURL { NSWorkspace.shared.open(url) }
    }
}
