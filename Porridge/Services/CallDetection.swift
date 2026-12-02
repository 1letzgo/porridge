import Foundation

/// An app that makes calls, as the Mac's call detection knows it (`CallDetector`).
struct CallApp: Hashable {
    /// The app's bundle identifier; its helper processes count as the app ("com.tinyspeck.slackmacgap.helper").
    let id: String
    /// The name in "Zoom call started".
    let name: String
    /// A browser: any page can use the microphone, so it only counts next to an appointment with a video link.
    var isBrowser = false
    /// Hosts of this app's video links (`MeetingAlerts.videoHosts`), to find its appointment.
    var hosts: [String] = []
}

/// The apps the call detection looks at, in one place.
enum CallApps {
    static let apps: [CallApp] = [
        CallApp(id: "us.zoom.xos", name: "Zoom", hosts: ["zoom.us", "zoom.com"]),
        // Teams classic and the new Teams.
        CallApp(id: "com.microsoft.teams", name: "Teams", hosts: ["teams.microsoft.com", "teams.live.com"]),
        CallApp(id: "com.microsoft.teams2", name: "Teams", hosts: ["teams.microsoft.com", "teams.live.com"]),
        // FaceTime's sound runs in a daemon of the system, which also carries the iPhone's calls on the Mac.
        CallApp(id: "com.apple.FaceTime", name: "FaceTime", hosts: ["facetime.apple.com"]),
        CallApp(id: "com.apple.avconferenced", name: "FaceTime", hosts: ["facetime.apple.com"]),
        // Webex Meetings and the Webex app.
        CallApp(id: "com.cisco.webexmeetingsapp", name: "Webex", hosts: ["webex.com"]),
        CallApp(id: "Cisco-Systems.Spark", name: "Webex", hosts: ["webex.com"]),
        CallApp(id: "com.tinyspeck.slackmacgap", name: "Slack"),
        CallApp(id: "com.hnc.Discord", name: "Discord"),
        CallApp(id: "net.whatsapp.WhatsApp", name: "WhatsApp"),
        CallApp(id: "org.whispersystems.signal-desktop", name: "Signal"),
        CallApp(id: "com.skype.skype", name: "Skype"),
        // Google Meet installed from Chrome as an app. Chrome's own processes carry its sound, so this is found
        // only if the app's own process ever does; otherwise Meet counts as Chrome, a browser.
        CallApp(id: "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan", name: "Google Meet", hosts: ["meet.google.com"]),

        CallApp(id: "com.apple.Safari", name: "Safari", isBrowser: true),
        CallApp(id: "com.apple.SafariTechnologyPreview", name: "Safari", isBrowser: true),
        // The process that records for Safari's pages (and for web views of other apps).
        CallApp(id: "com.apple.WebKit.GPU", name: "Safari", isBrowser: true),
        CallApp(id: "com.google.Chrome", name: "Chrome", isBrowser: true),
        CallApp(id: "com.microsoft.edgemac", name: "Edge", isBrowser: true),
        CallApp(id: "company.thebrowser.Browser", name: "Arc", isBrowser: true),
        CallApp(id: "company.thebrowser.dia", name: "Dia", isBrowser: true),
        CallApp(id: "org.mozilla.firefox", name: "Firefox", isBrowser: true),
        CallApp(id: "com.brave.Browser", name: "Brave", isBrowser: true),
        CallApp(id: "com.operasoftware.Opera", name: "Opera", isBrowser: true),
        CallApp(id: "com.vivaldi.Vivaldi", name: "Vivaldi", isBrowser: true),
        CallApp(id: "com.duckduckgo.macos.browser", name: "DuckDuckGo", isBrowser: true),
        CallApp(id: "com.kagi.kagimacOS", name: "Orion", isBrowser: true),
        CallApp(id: "app.zen-browser.zen", name: "Zen", isBrowser: true),
    ]

    /// The app a process belongs to: its own identifier or one below it (a helper, another channel of a browser);
    /// the longest match, so Meet installed from Chrome is not Chrome. Case does not count.
    static func app(for bundleID: String) -> CallApp? {
        let id = bundleID.lowercased()
        return apps
            .filter { id == $0.id.lowercased() || id.hasPrefix($0.id.lowercased() + ".") }
            .max { $0.id.count < $1.id.count }
    }

    /// Whether a process is worth watching at all.
    static func isKnown(_ bundleID: String) -> Bool { app(for: bundleID) != nil }
}

/// Call detection on the Mac: when a call app starts using the microphone and nothing is being recorded, Porridge
/// offers to record; when the call app lets go of the microphone while a recording runs, it offers to stop. Both
/// are only offers: a recording starts and ends by a click alone. The decisions are made here, from what the Mac
/// reports (`CallOfferController`, `CallMicMonitor`); nothing here reads the system.
struct CallDetector {
    // MARK: Setting (this device only)

    /// "Offer to record when a call starts". On unless turned off.
    static let enabledKey = "callRecordOffer"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    // MARK: Times

    /// A call app has to hold the microphone this long before the offer comes (a sound check is not a call).
    static let startDelay: TimeInterval = 3
    /// A call is over when its app has let go of the microphone for this long (changing the microphone or the
    /// headphones lets go of it for a moment).
    static let releaseGrace: TimeInterval = 5
    /// A browser counts next to an appointment with a video link that runs or is this close.
    static let eventWindow: TimeInterval = 10 * 60

    // MARK: What comes in and goes out

    struct Input {
        /// Bundle identifiers of the processes that use a microphone right now.
        var micHolders: Set<String>
        /// An appointment with a video link runs or is within `eventWindow`.
        var hasNearbyVideoEvent = false
        /// Porridge records a meeting.
        var isRecording = false
        /// The setting.
        var isEnabled = true
        /// The calendar's alert for the meeting is up or was just answered: the call is not offered again.
        var isSuppressed = false
        var now: Date
    }

    enum Output: Equatable {
        case none
        /// A call began: offer to record it.
        case offerRecord(CallApp)
        /// The recorded call seems to be over: offer to stop.
        case offerStop
    }

    // MARK: State

    private struct Call {
        var app: CallApp
        var since: Date
        /// Since when its app is seen without the microphone; nil while it has it.
        var releasedAt: Date?
        /// Offered, recorded or left to the calendar's alert: no offer until its app has let go of the microphone.
        var handled = false
        /// A recording ran while the call did.
        var recorded = false
    }

    /// The calls going on, by the name of their app (the two Teams are one).
    private var calls: [String: Call] = [:]
    /// Porridge's own processes never count.
    private let ownPrefix: String

    /// The moment to ask again without anything having changed: a delay or a grace period runs out.
    private(set) var nextCheck: Date?

    init(ownBundleID: String = "de.letzgo.porridge") {
        ownPrefix = ownBundleID.lowercased()
    }

    /// A call of that app goes on (it has the microphone, or let go of it within the grace period).
    func isInCall(_ app: CallApp) -> Bool { calls[app.name] != nil }

    /// A browser uses the microphone without counting as a call: it may become one when an appointment comes near.
    private(set) var hasWaitingBrowser = false

    private func isOwn(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id == ownPrefix || id.hasPrefix(ownPrefix + ".")
    }

    /// What to do now. Call it whenever something changed, and at `nextCheck`.
    mutating func update(_ input: Input) -> Output {
        guard input.isEnabled else {
            calls = [:]
            nextCheck = nil
            hasWaitingBrowser = false
            return .none
        }
        let now = input.now

        // Who is in a call now. A browser begins one only next to an appointment; once begun it stays one.
        hasWaitingBrowser = false
        var present = Set<String>()
        for holder in input.micHolders.sorted() where !isOwn(holder) {
            guard let app = CallApps.app(for: holder) else { continue }
            if calls[app.name] == nil {
                if app.isBrowser && !input.hasNearbyVideoEvent {
                    hasWaitingBrowser = true
                    continue
                }
                calls[app.name] = Call(app: app, since: now)
            }
            calls[app.name]?.releasedAt = nil
            present.insert(app.name)
        }

        // Calls whose app let go of the microphone long enough are over.
        var recordedCallEnded = false
        for (key, call) in calls where !present.contains(key) {
            guard let releasedAt = call.releasedAt, now >= releasedAt else {
                calls[key]?.releasedAt = now
                continue
            }
            if now.timeIntervalSince(releasedAt) >= Self.releaseGrace {
                recordedCallEnded = recordedCallEnded || call.recorded
                calls[key] = nil
            }
        }

        var output = Output.none
        if input.isRecording {
            // No offer to record while recording, and none for these calls after it either.
            for key in present {
                calls[key]?.handled = true
                calls[key]?.recorded = true
            }
            if recordedCallEnded && calls.isEmpty { output = .offerStop }
        } else {
            for key in calls.keys { calls[key]?.recorded = false }
            if input.isSuppressed {
                for key in calls.keys { calls[key]?.handled = true }
            } else if let due = calls.values
                .filter({ !$0.handled && present.contains($0.app.name) && now.timeIntervalSince($0.since) >= Self.startDelay })
                .min(by: { ($0.since, $0.app.name) < ($1.since, $1.app.name) }) {
                // One offer is enough for calls that run side by side.
                for key in calls.keys { calls[key]?.handled = true }
                output = .offerRecord(due.app)
            }
        }

        let delays = calls.values.filter { !$0.handled && present.contains($0.app.name) }.map { $0.since.addingTimeInterval(Self.startDelay) }
        let graces = calls.values.compactMap { $0.releasedAt?.addingTimeInterval(Self.releaseGrace) }
        nextCheck = (delays + graces).min()
        return output
    }

    // MARK: The appointment of a call

    /// Appointments that run now or are within `eventWindow`, at a time of day, not declined and not in a calendar
    /// that is left out of the alerts.
    static func nearby(_ appointments: [CalendarAppointment], excluded: Set<String> = [], now: Date) -> [CalendarAppointment] {
        appointments
            .filter { !$0.isAllDay && !$0.isDeclined && !excluded.contains($0.calendarID) }
            .filter { now >= $0.start.addingTimeInterval(-eventWindow) && now <= $0.end.addingTimeInterval(eventWindow) }
            .sorted { abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now)) }
    }

    /// Whether a browser counts: one of the nearby appointments has a video link.
    static func hasVideoEvent(_ nearby: [CalendarAppointment]) -> Bool {
        nearby.contains { $0.videoURL != nil }
    }

    /// The appointment a call of `app` most likely belongs to, among the nearby ones (closest first): for a browser
    /// one with a video link; for an app with links of its own (Zoom, Teams, …) one with such a link; otherwise, and
    /// for the other apps, a meeting with people and no video link. Never an appointment whose link is another
    /// service's.
    static func appointment(for app: CallApp, in nearby: [CalendarAppointment]) -> CalendarAppointment? {
        if app.isBrowser { return nearby.first { $0.videoURL != nil } }
        if let own = nearby.first(where: { appointment in
            guard let host = appointment.videoURL?.host?.lowercased() else { return false }
            return app.hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }) {
            return own
        }
        return nearby.first { $0.videoURL == nil && !$0.attendees.isEmpty }
    }
}
