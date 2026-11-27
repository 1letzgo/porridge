import Foundation
import SwiftData

/// One person, one known voice (`VoiceProfile`). People are created only by naming (`VoiceProfiles.teach`); a
/// name typed by someone else in a shared bowl, or the same person named on two devices before the first one's
/// voice synced to the second (the shared engine brings a named meeting within seconds, the private sync the voice
/// later), made the same person twice. Here: finding a person by name, folding such twins together when that is
/// safe, and merging two voices by hand.
@MainActor
extension VoiceProfiles {
    // MARK: - Names

    /// A name as it is compared: trimmed, inner spaces as one, case, accents, punctuation and invisible characters
    /// aside ("  Zoë " == "zoe", "Daniel G." == "daniel g", "Anna-Lena" == "anna lena").
    nonisolated static func nameKey(_ name: String) -> String {
        let scalars = name.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
            switch scalar.properties.generalCategory {
            // Zero-width spaces and joiners, direction marks: typed or pasted without being seen.
            case .format, .control: return nil
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
                 .initialPunctuation, .finalPunctuation, .otherPunctuation: return " "
            default: return scalar
            }
        }
        return String(String.UnicodeScalarView(scalars))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The person a speaker of that name is: the one linked already when it has the name, else the one of the name
    /// whose voice fits best (several of one name: twins not folded yet, or two people who share a name).
    static func person(named name: String, voice: [Float]?, linked: String?, among profiles: [VoiceProfile]) -> VoiceProfile? {
        let key = nameKey(name)
        guard !key.isEmpty else { return nil }
        let candidates = profiles.filter { nameKey($0.name) == key }
        if let linked, let person = candidates.first(where: { $0.id.uuidString == linked }) { return person }
        guard candidates.count > 1 else { return candidates.first }
        let ordered = candidates.sorted(by: survives)
        guard let voice, !voice.isEmpty else { return ordered.first }
        return ordered.max { VoiceMath.cosine(voice, $0.voice) < VoiceMath.cosine(voice, $1.voice) }
    }

    /// Which of two twins stays: the smaller id. Every device picks the same one, so two devices folding the same
    /// twins at once never delete both.
    nonisolated static func survives(_ a: VoiceProfile, _ b: VoiceProfile) -> Bool {
        a.id.uuidString < b.id.uuidString
    }

    /// Voices that share a name (`nameKey`), two or more each: what the Voices page offers to merge.
    static func sameNameGroups(_ profiles: [VoiceProfile]) -> [[VoiceProfile]] {
        Dictionary(grouping: profiles, by: { nameKey($0.name) })
            .values
            .filter { $0.count > 1 }
            .map { $0.sorted(by: survives) }
            .sorted { ($0.first?.name ?? "") < ($1.first?.name ?? "") }
    }

    // MARK: - Folding twins

    /// Whether two voices of one name are surely one person: both voice prints fit (`matchThreshold`, as a speaker
    /// is recognized), or, with no usable print on either side, both are linked from entries of the same shared bowl
    /// (`origins`: the shared bowls each person is linked from). One print and none, or prints that do not fit (two
    /// people who share a name), are left to the user.
    static func isSurelyOne(_ a: VoiceProfile, _ b: VoiceProfile, origins: [UUID: Set<String>]) -> Bool {
        guard nameKey(a.name) == nameKey(b.name), a.id != b.id else { return false }
        let va = a.voice, vb = b.voice
        if !va.isEmpty, !vb.isEmpty {
            return va.count == vb.count && VoiceMath.cosine(va, vb) >= matchThreshold
        }
        guard va.isEmpty, vb.isEmpty else { return false }
        return !(origins[a.id, default: []].intersection(origins[b.id, default: []])).isEmpty
    }

    /// Folds every person that is surely the same as another of its name into the one that stays (`survives`):
    /// voices blended, seconds added, links in all entries moved. Names in entries stay as they are. Safe to run
    /// again and on several devices at once. Returns how many people were folded.
    @discardableResult
    static func mergeDuplicates(context: ModelContext, sharedBowlKeys: Set<String>? = nil) -> Int {
        let profiles = (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        let groups = sameNameGroups(profiles)
        guard !groups.isEmpty else { return 0 }
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let origins = self.origins(of: notes, sharedBowlKeys: sharedBowlKeys ?? currentSharedBowlKeys())
        var merged = 0
        for group in groups {
            var stays: [VoiceProfile] = []
            for person in group {
                if let target = stays.first(where: { isSurelyOne($0, person, origins: origins) }) {
                    fold(person, into: target, notes: notes, renaming: false, sharedBowlKeys: [])
                    context.delete(person)
                    merged += 1
                } else {
                    stays.append(person)
                }
            }
        }
        if merged > 0 { try? context.save() }
        return merged
    }

    /// Merges `source` into `target` by hand: the voice and the seconds join, every entry that names `source`
    /// names `target`. Entries of shared bowls only get the link: their speaker names are what the others see.
    static func merge(_ source: VoiceProfile, into target: VoiceProfile, context: ModelContext, sharedBowlKeys: Set<String>? = nil) {
        guard source.id != target.id else { return }
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        fold(source, into: target, notes: notes, renaming: true, sharedBowlKeys: sharedBowlKeys ?? currentSharedBowlKeys())
        context.delete(source)
        try? context.save()
    }

    /// Merges all voices of one name into the one with most speech (the user's own voice first).
    static func mergeAll(_ group: [VoiceProfile], context: ModelContext) {
        guard let target = mainOf(group) else { return }
        for person in group where person.id != target.id { merge(person, into: target, context: context) }
    }

    /// The one of a group that takes the others in, merged by hand: the user's own voice, else the one with most speech.
    static func mainOf(_ group: [VoiceProfile]) -> VoiceProfile? {
        group.first(where: { $0.id.uuidString == UserDefaults.standard.string(forKey: AppSettings.myVoiceKey) })
            ?? group.max { ($0.seconds, $1.id.uuidString) < ($1.seconds, $0.id.uuidString) }
    }

    /// What a merge by hand does, said before it is done.
    static func mergeMessage(_ source: VoiceProfile, into target: VoiceProfile, context: ModelContext) -> String {
        var message = String(localized: "Merges \(source.name) into \(target.name). Recordings that name \(source.name) will show \(target.name).")
        if isNamedInSharedEntries(source, context: context) {
            message += " " + String(localized: "In shared bowls the names others gave stay.")
        }
        return message
    }

    /// Whether entries of shared bowls name `profile` (they keep the name others gave when it is merged).
    static func isNamedInSharedEntries(_ profile: VoiceProfile, context: ModelContext) -> Bool {
        let keys = currentSharedBowlKeys()
        let id = profile.id.uuidString
        return ((try? context.fetch(FetchDescriptor<Note>())) ?? []).contains { note in
            isShared(note, keys: keys) && note.speakersData != nil && note.speakers.contains { $0.profileID == id }
        }
    }

    private static func fold(_ source: VoiceProfile, into target: VoiceProfile, notes: [Note], renaming: Bool, sharedBowlKeys: Set<String>) {
        let from = source.voice, into = target.voice
        if into.isEmpty {
            target.voice = from
        } else if !from.isEmpty, from.count == into.count {
            target.voice = VoiceMath.blend(into, weight: min(target.seconds, 120), from, weight: min(source.seconds, 120))
        }
        target.seconds = min(target.seconds + source.seconds, 300)
        target.updatedAt = Date()
        if UserDefaults.standard.string(forKey: AppSettings.myVoiceKey) == source.id.uuidString { AppSettings.setMyVoice(target) }

        let old = source.id.uuidString, new = target.id.uuidString
        for note in notes where note.speakersData != nil {
            var speakers = note.speakers
            var changed = false
            // In a shared bowl a name is what the others see too: only the link (never shared) moves.
            let rename = renaming && !isShared(note, keys: sharedBowlKeys)
            for index in speakers.indices where speakers[index].profileID == old {
                speakers[index].profileID = new
                if rename { speakers[index].name = target.name }
                changed = true
            }
            if changed { note.speakers = speakers }
        }
    }

    /// The shared bowls each person is linked from.
    private static func origins(of notes: [Note], sharedBowlKeys: Set<String>) -> [UUID: Set<String>] {
        var origins: [UUID: Set<String>] = [:]
        for note in notes where note.speakersData != nil && isShared(note, keys: sharedBowlKeys) {
            for speaker in note.speakers {
                guard let id = speaker.profileID.flatMap(UUID.init(uuidString:)) else { continue }
                origins[id, default: []].formUnion(note.projectIDs)
            }
        }
        return origins
    }

    /// A copy of an entry shared with me, or an entry of a bowl of mine that is shared.
    private static func isShared(_ note: Note, keys: Set<String>) -> Bool {
        note.shareCopyToken != nil || note.projectIDs.contains { keys.contains($0) }
    }

    private static func currentSharedBowlKeys() -> Set<String> {
        Set(BowlSharing.shared.bowls.keys.map(SharedBowlNames.bowlKey))
    }
}
