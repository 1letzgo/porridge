import AppKit

/// Call detection on the Mac (`CallDetector`): when a call app takes the microphone and nothing is being recorded,
/// a small floating panel offers to record ("Zoom call started"); when the app lets go of the microphone while a
/// recording runs, a panel offers to stop ("The call seems to have ended."). Nothing starts or stops by itself: only
/// the buttons do. Which processes use a microphone comes from Core Audio (`CallMicMonitor`); with the setting off
/// nothing is observed. The calendar is only read, to name the recording after the call's appointment.
@MainActor
final class CallOfferController {
    static let shared = CallOfferController()

    private let monitor = CallMicMonitor()
    private var detector = CallDetector(ownBundleID: Bundle.main.bundleIdentifier ?? "de.letzgo.porridge")
    private var holders = Set<String>()
    private var observing = false
    private var timer: Timer?

    private var recordPanel: CallOfferPanel?
    private var recordPanelApp: CallApp?
    private var recordPanelShown = Date.distantPast
    private var stopPanel: CallOfferPanel?

    /// The nearby appointments, read at most once a minute and only while a call app uses the microphone.
    private var nearby: [CalendarAppointment] = []
    private var nearbyRead = Date.distantPast

    /// An offer to record that nobody answers goes away after this long.
    private static let recordOfferStays: TimeInterval = 60

    #if DEBUG
    /// `DebugDriver`'s `call-mic`: these count as the processes using a microphone, instead of Core Audio's.
    private var debugHolders: Set<String>?
    #endif

    private init() {}

    func start() {
        monitor.onChange = { [weak self] holders in
            guard let self else { return }
            #if DEBUG
            if self.debugHolders != nil { return }
            #endif
            self.holders = holders
            self.evaluate()
        }
        NotificationCenter.default.addObserver(forName: MeetingRecorder.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CallOfferController.shared.evaluate() }
        }
        applySetting()
    }

    /// The switch in Settings changed (or the app started): observes, or stops observing and takes the offers away.
    func applySetting() {
        // A test run never watches the microphones (`TestDefaults`); `call-mic` of the debug driver still plays calls.
        let enabled = CallDetector.isEnabled() && !TestDefaults.isActive
        if enabled, !observing {
            observing = true
            monitor.start()
        } else if !enabled, observing {
            observing = false
            monitor.stop()
            holders = []
        }
        evaluate()
    }

    /// Asks the detector what to do now; called whenever something changed and when one of its times runs out.
    func evaluate() {
        let now = Date()
        let enabled = CallDetector.isEnabled()
        let recording = MeetingRecorder.isRecording
        #if DEBUG
        let holders = debugHolders ?? self.holders
        #endif
        let appointments = enabled && holders.contains(where: CallApps.isKnown) ? nearbyAppointments(now: now) : []
        let calendarAlert = MeetingAlertController.shared.coversCall(now: now)
        let output = detector.update(CallDetector.Input(
            micHolders: holders,
            hasNearbyVideoEvent: CallDetector.hasVideoEvent(appointments),
            isRecording: recording,
            isEnabled: enabled,
            isSuppressed: calendarAlert,
            now: now
        ))

        // Offers that no longer fit go away: the call ended, a recording runs, the meeting's own alert is up.
        if let app = recordPanelApp, recordPanel != nil,
           !enabled || recording || calendarAlert || !detector.isInCall(app) || now.timeIntervalSince(recordPanelShown) >= Self.recordOfferStays {
            closeRecordPanel()
        }
        if stopPanel != nil, !enabled || !recording || holders.contains(where: { CallApps.app(for: $0).map(detector.isInCall) ?? false }) {
            closeStopPanel()
        }

        switch output {
        case .offerRecord(let app):
            offerRecord(app, appointment: CallDetector.appointment(for: app, in: appointments))
        case .offerStop:
            offerStop()
        case .none:
            break
        }
        scheduleNext(now: now)
    }

    /// One timer for the detector's next moment, for an offer that goes away by itself, and, while a browser uses
    /// the microphone without an appointment, a look at the calendar once a minute. None otherwise.
    private func scheduleNext(now: Date) {
        timer?.invalidate()
        timer = nil
        var moments: [Date] = []
        if let next = detector.nextCheck { moments.append(next) }
        if recordPanel != nil { moments.append(recordPanelShown.addingTimeInterval(Self.recordOfferStays)) }
        if detector.hasWaitingBrowser { moments.append(now.addingTimeInterval(60)) }
        guard let moment = moments.min() else { return }
        let timer = Timer(timeInterval: max(0.2, moment.timeIntervalSince(now) + 0.05), repeats: false) { _ in
            MainActor.assumeIsolated { CallOfferController.shared.evaluate() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func nearbyAppointments(now: Date) -> [CalendarAppointment] {
        if now.timeIntervalSince(nearbyRead) >= 60 || now < nearbyRead {
            nearbyRead = now
            // Never asks for access: read only when it was given (or calendars of CalDAV accounts are cached).
            let read = CalendarAccess.canRead
                ? CalendarAccess.appointments(from: now.addingTimeInterval(-CallDetector.eventWindow), to: now.addingTimeInterval(CallDetector.eventWindow))
                : []
            nearby = read
        }
        return CallDetector.nearby(nearby, excluded: MeetingAlerts.excludedCalendars, now: now)
    }

    // MARK: The offers

    private func offerRecord(_ app: CallApp, appointment: CalendarAppointment?) {
        closeRecordPanel()
        let detail = appointment.map { appointment in
            MeetingAlerts.peopleLine(appointment.attendees).map { String(localized: "\(appointment.title) · with \($0)") } ?? appointment.title
        }
        let panel = CallOfferPanel(
            caption: String(localized: "Call detected"),
            title: String(localized: "\(app.name) call started"),
            detail: detail,
            buttons: [(String(localized: "Record"), "mic.fill", { [weak self] in
                self?.closeRecordPanel()
                // As Record of the alert before a meeting: named after the appointment and linked to it, if there is one.
                MeetingAlertController.record(appointment)
            })]
        )
        panel.onClose = { [weak self] in self?.closeRecordPanel() }
        panel.present()
        recordPanel = panel
        recordPanelApp = app
        recordPanelShown = Date()
    }

    private func offerStop() {
        closeStopPanel()
        let panel = CallOfferPanel(
            caption: String(localized: "Recording"),
            title: String(localized: "The call seems to have ended."),
            detail: nil,
            buttons: [
                (String(localized: "Stop Recording"), "stop.fill", { [weak self] in
                    self?.closeStopPanel()
                    // As Stop in the recording: the meeting is kept and transcribed.
                    MeetingRecorder.stopAll()
                }),
                (String(localized: "Keep Recording"), "mic.fill", { [weak self] in self?.closeStopPanel() }),
            ]
        )
        panel.onClose = { [weak self] in self?.closeStopPanel() }
        panel.present()
        stopPanel = panel
    }

    private func closeRecordPanel() {
        recordPanel?.orderOut(nil)
        recordPanel = nil
        recordPanelApp = nil
    }

    private func closeStopPanel() {
        stopPanel?.orderOut(nil)
        stopPanel = nil
    }

    #if DEBUG
    /// `DebugDriver`'s `call-mic <bundle id> …|none|off`: pretends these processes use a microphone (`none`: nobody;
    /// `off`: Core Audio's own again). Answers with what shows.
    func debugSetHolders(_ argument: String) -> String {
        let words = argument.split(separator: " ").map(String.init)
        if words == ["off"] {
            debugHolders = nil
        } else {
            debugHolders = words == ["none"] ? [] : Set(words)
        }
        evaluate()
        return debugSummary
    }

    /// `DebugDriver`'s `call-dump`: who uses a microphone, and which offer shows.
    var debugSummary: String {
        let holders = (debugHolders ?? self.holders).sorted().joined(separator: " ")
        let panel = recordPanelApp.map { "record offer (\($0.name))" } ?? (stopPanel != nil ? "stop offer" : "no offer")
        return "call: enabled=\(CallDetector.isEnabled()) observing=\(observing) holders=[\(holders)] recording=\(MeetingRecorder.isRecording) \(panel)"
    }
    #endif
}
