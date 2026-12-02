import XCTest
@testable import Porridge

/// The Mac's call detection (`CallDetector`): when to offer a recording and when to offer to stop it.
final class CallDetectionTests: XCTestCase {
    private let zoom = "us.zoom.xos"
    private let teams = "com.microsoft.teams2"
    private let slackHelper = "com.tinyspeck.slackmacgap.helper"
    private let chromeHelper = "com.google.Chrome.helper"
    private let safariGPU = "com.apple.WebKit.GPU"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private var detector = CallDetector(ownBundleID: "de.letzgo.porridge.mac")

    override func setUp() {
        detector = CallDetector(ownBundleID: "de.letzgo.porridge.mac")
    }

    /// One step: who uses the microphone `seconds` after the start.
    private func step(
        _ seconds: TimeInterval, _ holders: Set<String>, event: Bool = false, recording: Bool = false,
        enabled: Bool = true, suppressed: Bool = false
    ) -> CallDetector.Output {
        detector.update(CallDetector.Input(
            micHolders: holders, hasNearbyVideoEvent: event, isRecording: recording, isEnabled: enabled,
            isSuppressed: suppressed, now: start.addingTimeInterval(seconds)
        ))
    }

    private func name(_ output: CallDetector.Output) -> String? {
        if case .offerRecord(let app) = output { return app.name }
        return nil
    }

    // MARK: The apps

    func testKnownAppsAndTheirHelpers() {
        XCTAssertEqual(CallApps.app(for: zoom)?.name, "Zoom")
        XCTAssertEqual(CallApps.app(for: "com.microsoft.teams")?.name, "Teams")
        XCTAssertEqual(CallApps.app(for: teams)?.name, "Teams")
        XCTAssertEqual(CallApps.app(for: slackHelper)?.name, "Slack")
        XCTAssertEqual(CallApps.app(for: "COM.HNC.DISCORD")?.name, "Discord")
        XCTAssertEqual(CallApps.app(for: "com.apple.FaceTime")?.name, "FaceTime")
        XCTAssertEqual(CallApps.app(for: "com.google.Chrome.canary")?.isBrowser, true)
        XCTAssertEqual(CallApps.app(for: safariGPU)?.isBrowser, true)
        XCTAssertEqual(CallApps.app(for: "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan")?.name, "Google Meet", "the longest match")
        XCTAssertEqual(CallApps.app(for: "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan")?.isBrowser, false)
        XCTAssertNil(CallApps.app(for: "com.apple.Music"))
        XCTAssertNil(CallApps.app(for: "us.zoom.xosx"), "only the app itself or a process below it")
        XCTAssertNil(CallApps.app(for: "de.letzgo.porridge.mac"))
        XCTAssertEqual(Set(CallApps.apps.map(\.id)).count, CallApps.apps.count)
    }

    // MARK: Offer to record

    func testACallIsOfferedOnceAfterAShortWhile() {
        XCTAssertEqual(step(0, [zoom]), .none, "a sound check is not a call yet")
        XCTAssertEqual(detector.nextCheck, start.addingTimeInterval(CallDetector.startDelay))
        XCTAssertEqual(name(step(3, [zoom])), "Zoom")
        // Dismissed or ignored: not again while Zoom keeps the microphone.
        XCTAssertEqual(step(4, [zoom]), .none)
        XCTAssertEqual(step(600, [zoom]), .none)
        XCTAssertNil(detector.nextCheck)
    }

    func testAMicrophoneLetGoBeforeTheDelayIsNoCall() {
        XCTAssertEqual(step(0, [zoom]), .none)
        XCTAssertEqual(step(1, []), .none)
        XCTAssertEqual(step(3, []), .none)
        XCTAssertEqual(step(6, []), .none)
        XCTAssertNil(detector.nextCheck)
    }

    func testOfferedAgainAfterTheAppLetGoOfTheMicrophone() {
        _ = step(0, [zoom])
        XCTAssertEqual(name(step(3, [zoom])), "Zoom")
        XCTAssertEqual(step(100, []), .none)
        XCTAssertEqual(detector.nextCheck, start.addingTimeInterval(100 + CallDetector.releaseGrace))
        XCTAssertEqual(step(105, []), .none)
        XCTAssertFalse(detector.isInCall(CallApps.app(for: zoom)!))
        // The next call.
        XCTAssertEqual(step(200, [zoom]), .none)
        XCTAssertEqual(name(step(203, [zoom])), "Zoom")
    }

    func testAShortGapIsTheSameCall() {
        _ = step(0, [zoom])
        XCTAssertEqual(name(step(3, [zoom])), "Zoom")
        // Another microphone was picked: gone for two seconds.
        XCTAssertEqual(step(50, []), .none)
        XCTAssertEqual(step(52, [zoom]), .none)
        XCTAssertEqual(step(60, [zoom]), .none, "no second offer for the same call")
    }

    func testOneOfferForCallsSideBySideAndTheTwoTeamsAreOne() {
        _ = step(0, [zoom, teams, "com.microsoft.teams"])
        XCTAssertNotNil(name(step(3, [zoom, teams, "com.microsoft.teams"])))
        XCTAssertEqual(step(4, [zoom, teams]), .none)
        XCTAssertEqual(step(10, [teams]), .none)
    }

    func testNoOfferWhileRecordingNorForThatCallAfterwards() {
        XCTAssertEqual(step(0, [zoom], recording: true), .none)
        XCTAssertEqual(step(3, [zoom], recording: true), .none)
        XCTAssertEqual(step(60, [zoom], recording: true), .none)
        // The recording was stopped by hand while the call goes on.
        XCTAssertEqual(step(70, [zoom]), .none)
        XCTAssertEqual(step(80, [zoom]), .none)
    }

    func testABrowserNeedsAnAppointmentWithAVideoLink() {
        XCTAssertEqual(step(0, [chromeHelper]), .none)
        XCTAssertEqual(step(30, [chromeHelper]), .none)
        XCTAssertTrue(detector.hasWaitingBrowser)
        XCTAssertNil(detector.nextCheck)
        // The appointment comes near while the browser has the microphone.
        XCTAssertEqual(step(60, [chromeHelper], event: true), .none)
        XCTAssertFalse(detector.hasWaitingBrowser)
        XCTAssertEqual(name(step(63, [chromeHelper], event: true)), "Chrome")
        // It stays a call when the appointment is long over.
        XCTAssertEqual(step(4000, [chromeHelper]), .none)
        XCTAssertTrue(detector.isInCall(CallApps.app(for: chromeHelper)!))
    }

    func testSafariCountsNextToAnAppointment() {
        _ = step(0, [safariGPU], event: true)
        XCTAssertEqual(name(step(3, [safariGPU], event: true)), "Safari")
    }

    func testACallAppNeedsNoAppointment() {
        _ = step(0, [slackHelper])
        XCTAssertEqual(name(step(3, [slackHelper])), "Slack")
    }

    func testPorridgeItselfAndUnknownAppsAreIgnored() {
        let own: Set<String> = ["de.letzgo.porridge.mac", "de.letzgo.porridge.mac.helper", "com.apple.Music", "com.apple.CoreSpeech"]
        XCTAssertEqual(step(0, own, event: true), .none)
        XCTAssertEqual(step(10, own, event: true), .none)
        XCTAssertNil(detector.nextCheck)
        XCTAssertFalse(detector.hasWaitingBrowser)
        // Recording or dictating here is no call that could end either.
        XCTAssertEqual(step(20, own, recording: true), .none)
        XCTAssertEqual(step(40, [], recording: true), .none)
    }

    func testTheCalendarAlertCoversItsCall() {
        XCTAssertEqual(step(0, [zoom], suppressed: true), .none)
        XCTAssertEqual(step(3, [zoom], suppressed: true), .none)
        // The alert is gone, the call goes on: it was offered there.
        XCTAssertEqual(step(400, [zoom]), .none)
    }

    // MARK: Offer to stop

    func testStopIsOfferedOnceAfterTheGracePeriod() {
        _ = step(0, [zoom])
        XCTAssertEqual(name(step(3, [zoom])), "Zoom")
        XCTAssertEqual(step(5, [zoom], recording: true), .none)
        XCTAssertEqual(step(900, [], recording: true), .none, "not at once")
        XCTAssertEqual(detector.nextCheck, start.addingTimeInterval(900 + CallDetector.releaseGrace))
        XCTAssertEqual(step(904, [], recording: true), .none)
        XCTAssertEqual(step(905, [], recording: true), .offerStop)
        XCTAssertEqual(step(906, [], recording: true), .none)
        XCTAssertEqual(step(2000, [], recording: true), .none)
        XCTAssertNil(detector.nextCheck)
    }

    func testAShortGapWhileRecordingOffersNothing() {
        _ = step(0, [zoom], recording: true)
        XCTAssertEqual(step(100, [], recording: true), .none)
        XCTAssertEqual(step(103, [zoom], recording: true), .none)
        XCTAssertEqual(step(110, [zoom], recording: true), .none)
        XCTAssertEqual(step(200, [zoom], recording: true), .none)
    }

    func testStopOnlyWhenNoCallIsLeftAndAgainForTheNextCall() {
        _ = step(0, [zoom, slackHelper], recording: true)
        XCTAssertEqual(step(100, [slackHelper], recording: true), .none)
        XCTAssertEqual(step(110, [slackHelper], recording: true), .none, "Slack is still in its call")
        XCTAssertEqual(step(200, [], recording: true), .none)
        XCTAssertEqual(step(205, [], recording: true), .offerStop)
        // Keep Recording, and another call in the same recording.
        XCTAssertEqual(step(300, [zoom], recording: true), .none)
        XCTAssertEqual(step(400, [], recording: true), .none)
        XCTAssertEqual(step(406, [], recording: true), .offerStop)
    }

    func testNoStopOfferWithoutARecordingOrWithoutACall() {
        // A call that was not recorded ends.
        _ = step(0, [zoom])
        _ = step(3, [zoom])
        XCTAssertEqual(step(100, []), .none)
        XCTAssertEqual(step(106, []), .none)
        // A recording without any call.
        XCTAssertEqual(step(200, [], recording: true), .none)
        XCTAssertEqual(step(300, [], recording: true), .none)
        // The recording ended before the call did.
        _ = step(400, [zoom], recording: true)
        XCTAssertEqual(step(500, [zoom]), .none)
        XCTAssertEqual(step(600, []), .none)
        XCTAssertEqual(step(606, []), .none)
        // A recording started after the call had ended.
        XCTAssertEqual(step(607, [], recording: true), .none)
    }

    func testABrowserCallThatIsRecordedOffersStop() {
        _ = step(0, [chromeHelper], event: true, recording: true)
        XCTAssertEqual(step(100, [], recording: true), .none)
        XCTAssertEqual(step(105, [], recording: true), .offerStop)
        // A browser without an appointment is no call, so nothing ends with it.
        detector = CallDetector()
        _ = step(0, [chromeHelper], recording: true)
        XCTAssertEqual(step(100, [], recording: true), .none)
        XCTAssertEqual(step(106, [], recording: true), .none)
    }

    // MARK: The setting

    func testNothingWithTheSettingOff() {
        XCTAssertEqual(step(0, [zoom], enabled: false), .none)
        XCTAssertEqual(step(10, [zoom], enabled: false), .none)
        XCTAssertNil(detector.nextCheck)
        XCTAssertEqual(step(20, [zoom], recording: true, enabled: false), .none)
        XCTAssertEqual(step(30, [], recording: true, enabled: false), .none)
        XCTAssertEqual(step(40, [], recording: true, enabled: false), .none)
        // Turned on in the middle of a call: offered then.
        XCTAssertEqual(step(50, [zoom]), .none)
        XCTAssertEqual(name(step(53, [zoom])), "Zoom")
        // Turned off: everything is forgotten.
        XCTAssertEqual(step(60, [zoom], enabled: false), .none)
        XCTAssertFalse(detector.isInCall(CallApps.app(for: zoom)!))
    }

    func testTheSettingIsOnUnlessTurnedOff() {
        let suite = "CallDetectionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(CallDetector.isEnabled(defaults))
        defaults.set(false, forKey: CallDetector.enabledKey)
        XCTAssertFalse(CallDetector.isEnabled(defaults))
        defaults.set(true, forKey: CallDetector.enabledKey)
        XCTAssertTrue(CallDetector.isEnabled(defaults))
    }

    // MARK: The appointment of a call

    private func appointment(
        _ id: String, at offset: TimeInterval, minutes: Double = 30, attendees: [String] = [], video: String? = nil,
        allDay: Bool = false, declined: Bool = false, calendar: String = "work"
    ) -> CalendarAppointment {
        let begins = start.addingTimeInterval(offset)
        return CalendarAppointment(
            id: id, title: id, start: begins, end: begins.addingTimeInterval(minutes * 60), isAllDay: allDay,
            calendarName: "Work", calendarID: calendar, attendees: attendees, videoURL: video.flatMap(URL.init(string:)), isDeclined: declined
        )
    }

    func testNearbyAppointmentsRunOrAreWithinTenMinutes() {
        let all = [
            appointment("running", at: -20 * 60, minutes: 60),
            appointment("soon", at: 9 * 60),
            appointment("later", at: 11 * 60),
            appointment("just over", at: -39 * 60),
            appointment("long over", at: -41 * 60),
            appointment("all day", at: -3600, minutes: 24 * 60, allDay: true),
            appointment("declined", at: 0, declined: true),
            appointment("home", at: 0, calendar: "home"),
        ]
        let nearby = CallDetector.nearby(all, excluded: ["home"], now: start)
        XCTAssertEqual(nearby.map(\.id), ["soon", "running", "just over"], "closest start first")
        XCTAssertFalse(CallDetector.hasVideoEvent(nearby))
        XCTAssertTrue(CallDetector.hasVideoEvent(nearby + [appointment("meet", at: 0, video: "https://meet.google.com/abc")]))
    }

    func testTheAppointmentOfACall() {
        let zoomCall = appointment("Zoom weekly", at: 60, attendees: ["Anna"], video: "https://company.zoom.us/j/1")
        let meet = appointment("Meet", at: 0, video: "https://meet.google.com/abc-defg-hij")
        let people = appointment("Planning", at: 120, attendees: ["Tom"])
        let alone = appointment("Focus", at: 0)
        let nearby = CallDetector.nearby([zoomCall, meet, people, alone], now: start)
        let app = { (id: String) in CallApps.app(for: id)! }

        XCTAssertEqual(CallDetector.appointment(for: app(zoom), in: nearby)?.id, "Zoom weekly")
        XCTAssertEqual(CallDetector.appointment(for: app(chromeHelper), in: nearby)?.id, "Meet", "the closest with a video link")
        XCTAssertEqual(CallDetector.appointment(for: app(teams), in: nearby)?.id, "Planning", "no Teams link: the meeting with people")
        XCTAssertEqual(CallDetector.appointment(for: app(slackHelper), in: nearby)?.id, "Planning")
        // Never another service's appointment, and never a block of time without people.
        XCTAssertNil(CallDetector.appointment(for: app(slackHelper), in: CallDetector.nearby([zoomCall, meet, alone], now: start)))
        XCTAssertNil(CallDetector.appointment(for: app(zoom), in: CallDetector.nearby([meet, alone], now: start)))
        XCTAssertNil(CallDetector.appointment(for: app(chromeHelper), in: CallDetector.nearby([people, alone], now: start)))
    }
}
