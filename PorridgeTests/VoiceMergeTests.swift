import SwiftData
import XCTest
@testable import Porridge

/// One person, one known voice: names given elsewhere (shared bowls, other devices) find the person known here, the
/// same person taught on two devices becomes one again, and voices can be merged by hand.
@MainActor
final class VoiceMergeTests: XCTestCase {
    private func voice(_ hot: Int, size: Int = 8) -> [Float] {
        var v = [Float](repeating: 0.05, count: size)
        v[hot] = 1
        return VoiceMath.normalized(v)
    }

    private func speaker(_ id: String, _ name: String, voice: [Float]? = nil, profile: String? = nil) -> Speaker {
        Speaker(id: id, name: name, colorIndex: 0, voice: voice.map(VoiceMath.data(from:)), voiceSeconds: voice == nil ? nil : 30, profileID: profile)
    }

    private func profiles(_ context: ModelContext) -> [VoiceProfile] {
        (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
    }

    // MARK: - The cause

    /// A name typed by someone else in a shared bowl ("Zoë") finds the person known here ("Zoe"): before, only the
    /// case was ignored and naming the speaker made a second person.
    func testNameWithAccentsAndSpacesFindsThePerson() throws {
        let context = try TestStore.context()
        let zoe = VoiceProfile(name: "Zoe", voice: voice(0), seconds: 60)
        context.insert(zoe)
        let named = VoiceProfiles.rename(speakerID: "1", to: "  zoë ", in: [speaker("1", "Speaker 1", voice: voice(0))], context: context)
        XCTAssertEqual(profiles(context).count, 1)
        XCTAssertEqual(named[0].profileID, zoe.id.uuidString)
    }

    /// The same person named on two devices before the first one's voice reached the second (the shared engine
    /// brings a named meeting within seconds, the private sync the voice minutes later): two people of one name.
    func testSamePersonTaughtOnTwoDevicesBecomesOne() throws {
        let phone = try TestStore.context()
        let mac = try TestStore.context()
        let onPhone = VoiceProfiles.rename(speakerID: "1", to: "Anna", in: [speaker("1", "Speaker 1", voice: voice(0))], context: phone)
        let onMac = VoiceProfiles.rename(speakerID: "2", to: "Anna", in: [speaker("2", "Speaker 2", voice: voice(0))], context: mac)
        let macAnna = try XCTUnwrap(profiles(mac).first)

        // The private sync brings the Mac's Anna and the Mac's meeting to the phone.
        let synced = VoiceProfile(name: macAnna.name, voice: macAnna.voice, seconds: macAnna.seconds)
        synced.id = macAnna.id
        phone.insert(synced)
        let meeting = Note()
        meeting.speakers = onMac
        phone.insert(meeting)
        let own = Note()
        own.speakers = onPhone
        phone.insert(own)
        try phone.save()
        XCTAssertEqual(profiles(phone).count, 2, "the cause: one person twice")

        XCTAssertEqual(VoiceProfiles.mergeDuplicates(context: phone, sharedBowlKeys: []), 1)
        let left = profiles(phone)
        XCTAssertEqual(left.count, 1)
        let survivor = try XCTUnwrap(left.first)
        // The same survivor on every device: the smaller id.
        XCTAssertEqual(survivor.id.uuidString, min(onPhone[0].profileID!, onMac[0].profileID!))
        XCTAssertEqual(meeting.speakers[0].profileID, survivor.id.uuidString)
        XCTAssertEqual(own.speakers[0].profileID, survivor.id.uuidString)
        XCTAssertEqual(survivor.seconds, 60, accuracy: 0.01)
        // Idempotent.
        XCTAssertEqual(VoiceProfiles.mergeDuplicates(context: phone, sharedBowlKeys: []), 0)
    }

    // MARK: - Folding only what is sure

    func testTwoPeopleOfOneNameStayApart() throws {
        let context = try TestStore.context()
        let a = VoiceProfile(name: "Anna", voice: voice(0), seconds: 60)
        let b = VoiceProfile(name: "anna", voice: voice(3), seconds: 60)       // another voice: another Anna
        let c = VoiceProfile(name: "Ben", voice: voice(1), seconds: 60)
        let d = VoiceProfile(name: "Ben", voice: [], seconds: 0)               // a print on one side only
        [a, b, c, d].forEach(context.insert)
        XCTAssertEqual(VoiceProfiles.mergeDuplicates(context: context, sharedBowlKeys: []), 0)
        XCTAssertEqual(profiles(context).count, 4)
        // The page offers both pairs to the user.
        XCTAssertEqual(VoiceProfiles.sameNameGroups(profiles(context)).map(\.count), [2, 2])
    }

    func testWithoutPrintsOnlyTheSameSharedBowlFolds() throws {
        let context = try TestStore.context()
        let a = VoiceProfile(name: "Cara", voice: [], seconds: 0)
        let b = VoiceProfile(name: "Cara", voice: [], seconds: 0)
        let x = VoiceProfile(name: "Dora", voice: [], seconds: 0)
        let y = VoiceProfile(name: "Dora", voice: [], seconds: 0)
        [a, b, x, y].forEach(context.insert)
        let bowl = UUID().uuidString, other = UUID().uuidString
        func meeting(_ bowl: String, _ profile: VoiceProfile, name: String) {
            let note = Note()
            note.projectIDs = [bowl]
            note.speakers = [speaker("1", name, profile: profile.id.uuidString)]
            context.insert(note)
        }
        meeting(bowl, a, name: "Cara")
        meeting(bowl, b, name: "Cara")
        meeting(bowl, x, name: "Dora")
        meeting(other, y, name: "Dora")
        XCTAssertEqual(VoiceProfiles.mergeDuplicates(context: context, sharedBowlKeys: [bowl, other]), 1)
        XCTAssertEqual(profiles(context).filter { $0.name == "Cara" }.count, 1)
        XCTAssertEqual(profiles(context).filter { $0.name == "Dora" }.count, 2)
    }

    /// A known name with twins not folded yet links to the one whose voice fits.
    func testNameWithTwinsLinksByVoice() {
        let a = VoiceProfile(name: "Anna", voice: voice(0), seconds: 60)
        let b = VoiceProfile(name: "Anna", voice: voice(3), seconds: 60)
        let linked = VoiceProfiles.link([speaker("1", "Anna", voice: voice(3))], previous: [], profiles: [a, b])
        XCTAssertEqual(linked[0].profileID, b.id.uuidString)
    }

    // MARK: - By hand

    func testMergeByHandRenamesOwnEntriesAndKeepsSharedNames() throws {
        let context = try TestStore.context()
        let x = VoiceProfile(name: "Annie", voice: voice(0), seconds: 40)
        let y = VoiceProfile(name: "Anna Berg", voice: voice(0), seconds: 100)
        [x, y].forEach(context.insert)
        let own = Note()
        own.speakers = [speaker("1", "Annie", profile: x.id.uuidString)]
        let copy = Note()
        copy.shareCopyToken = UUID().uuidString
        copy.speakers = [speaker("1", "Annie", profile: x.id.uuidString)]
        let sharedKey = UUID().uuidString
        let mine = Note()
        mine.projectIDs = [sharedKey]
        mine.speakers = [speaker("2", "Annie", profile: x.id.uuidString)]
        [own, copy, mine].forEach(context.insert)

        let defaults = UserDefaults.standard
        let savedVoice = defaults.string(forKey: AppSettings.myVoiceKey)
        let savedName = defaults.string(forKey: AppSettings.myVoiceNameKey)
        defer {
            defaults.set(savedVoice, forKey: AppSettings.myVoiceKey)
            defaults.set(savedName, forKey: AppSettings.myVoiceNameKey)
        }
        AppSettings.setMyVoice(x)

        VoiceProfiles.merge(x, into: y, context: context, sharedBowlKeys: [sharedKey])
        XCTAssertEqual(profiles(context).map(\.id), [y.id])
        XCTAssertEqual(y.seconds, 140, accuracy: 0.01)
        XCTAssertEqual(own.speakers[0].name, "Anna Berg")
        XCTAssertEqual(own.speakers[0].profileID, y.id.uuidString)
        XCTAssertEqual(copy.speakers[0].name, "Annie")
        XCTAssertEqual(copy.speakers[0].profileID, y.id.uuidString)
        XCTAssertEqual(mine.speakers[0].name, "Annie")
        XCTAssertEqual(mine.speakers[0].profileID, y.id.uuidString)
        XCTAssertEqual(defaults.string(forKey: AppSettings.myVoiceKey), y.id.uuidString)
        // Only the link moved: what goes to the others is unchanged.
        let before = Note()
        before.speakers = [speaker("1", "Annie", profile: x.id.uuidString)]
        XCTAssertEqual(SharedNotePayload(before).speakersData, SharedNotePayload(copy).speakersData)
    }

    func testNameKey() {
        XCTAssertEqual(VoiceProfiles.nameKey("  Zoë   Müller "), VoiceProfiles.nameKey("zoe muller"))
        XCTAssertNotEqual(VoiceProfiles.nameKey("Anna"), VoiceProfiles.nameKey("Anne"))
        XCTAssertEqual(VoiceProfiles.nameKey("Daniel G."), VoiceProfiles.nameKey("daniel g"))
        XCTAssertEqual(VoiceProfiles.nameKey("Daniel\u{200B} G.\u{200E}"), VoiceProfiles.nameKey("Daniel G"))
        XCTAssertEqual(VoiceProfiles.nameKey("Anna-Lena"), VoiceProfiles.nameKey("Anna Lena"))
        XCTAssertNotEqual(VoiceProfiles.nameKey("Daniel G."), VoiceProfiles.nameKey("Daniel K."))
    }
}
