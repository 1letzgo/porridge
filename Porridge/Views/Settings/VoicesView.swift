import SwiftData
import SwiftUI

/// The row in the settings that leads to the known voices.
struct VoicesRow: View {
    @Query private var voices: [VoiceProfile]

    @Environment(\.openListPage) private var openListPage

    var body: some View {
        SettingsLinkRow(title: String(localized: "Known Voices"), value: "\(voices.count)") { openListPage(.voices) }
            .accessibilityIdentifier("SettingsKnownVoices")
    }
}

/// The voices Porridge has learned: which one is yours, what they are called, merging two that are one person, and
/// forgetting one.
struct VoicesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Query(sort: \VoiceProfile.name) private var voices: [VoiceProfile]
    @AppStorage(AppSettings.myVoiceKey) private var myVoice = ""
    @State private var renaming: VoiceProfile?
    @State private var newName = ""
    @State private var forgetting: VoiceProfile?
    /// The voice whose "Merge with" is open, then the merge waiting for its confirmation.
    @State private var mergingFrom: VoiceProfile?
    @State private var merge: (source: VoiceProfile, target: VoiceProfile)?
    @State private var mergingGroup: [VoiceProfile]?

    /// The user's own voice on top.
    private var sorted: [VoiceProfile] {
        voices.sorted { ($0.id.uuidString == myVoice ? 0 : 1) < ($1.id.uuidString == myVoice ? 0 : 1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if voices.isEmpty {
                // Without voices the page would otherwise be empty, with nothing to say how one gets there: the line
                // in its middle.
                EmptyStateView(title: String(localized: "No Voices"), message: String(localized: "Naming a speaker in a meeting teaches Porridge the voice."), systemImage: "person.wave.2")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        ForEach(VoiceProfiles.sameNameGroups(voices), id: \.first?.persistentModelID) { group in
                            sameNameHint(group)
                        }
                        // By the object: copies of one voice (the sync brought it twice) share their `id`.
                        ForEach(sorted, id: \.persistentModelID) { voice in
                            row(voice)
                            CardDivider()
                        }
                    }
                    .padding(.horizontal, Space.pageMargin)
                    .padding(.top, Space.xs)
                    .padding(.bottom, Space.xxxl)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Color.appBackground)
        .brandNavigationTitle(String(localized: "Known Voices"))
        // Phone: the page's own bar (ChromeBar); the iPad's Settings sheet keeps the system's.
        .toolbar(usesSystemBars ? .automatic : .hidden, for: .navigationBar)
        .alert("Rename Voice", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                let name = SpeakerName.stored(for: newName.trimmingCharacters(in: .whitespaces), current: renaming?.name)
                if let renaming, !name.isEmpty {
                    VoiceProfiles.rename(renaming, to: name, context: context)
                }
                renaming = nil
            }
        }
        // A centered alert as every question of the app, one button per other voice (owner, 2026-12-03: "Ja, beide
        // umstellen"; DESIGN.md › Controls). The voice goes into the buttons with it (`presenting`), as below.
        .alert(
            mergingFrom.map { "Merge “\(SpeakerName.display($0.name))” with…" } ?? "",
            isPresented: Binding(get: { mergingFrom != nil }, set: { if !$0 { mergingFrom = nil } }),
            presenting: mergingFrom
        ) { source in
            ForEach(sorted.filter { $0.persistentModelID != source.persistentModelID }, id: \.persistentModelID) { target in
                Button(label(target)) { merge = (source, target) }
            }
            Button("Cancel", role: .cancel) { mergingFrom = nil }
        }
        // The voices to merge go into the buttons with the alert (`presenting`): the state is cleared when the alert
        // closes, which may come before the button's action runs.
        .alert("Merge Voices?", isPresented: Binding(get: { merge != nil }, set: { if !$0 { merge = nil } }), presenting: merge) { pair in
            Button("Cancel", role: .cancel) { merge = nil }
            Button("Merge") {
                VoiceProfiles.merge(pair.source, into: pair.target, context: context)
                merge = nil
            }
        } message: { pair in
            Text(VoiceProfiles.mergeMessage(pair.source, into: pair.target, context: context))
        }
        .alert("Merge Voices?", isPresented: Binding(get: { mergingGroup != nil }, set: { if !$0 { mergingGroup = nil } }), presenting: mergingGroup) { group in
            Button("Cancel", role: .cancel) { mergingGroup = nil }
            Button("Merge") {
                VoiceProfiles.mergeAll(group, context: context)
                mergingGroup = nil
            }
        } message: { group in
            Text("The \(group.count) voices named \(SpeakerName.display(group.first?.name ?? "")) become one. Merge them only if they are the same person.")
        }
        // The same person taught on two devices becomes one where that is sure; the rest is offered above.
        .task { VoiceProfiles.mergeDuplicates(context: context) }
        .alert("Forget Voice?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Cancel", role: .cancel) { forgetting = nil }
            Button("Forget Voice", role: .destructive) {
                if let forgetting { VoiceProfiles.delete(forgetting, context: context) }
                forgetting = nil
            }
        } message: {
            Text("Names already given in meetings stay.")
        }
    }

    private func row(_ voice: VoiceProfile) -> some View {
        let isMe = voice.id.uuidString == myVoice
        let name = SpeakerName.display(voice.name)
        return HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                // The name alone: the line below tells voices of one name apart by their speech.
                Text(isMe ? String(localized: "\(name) (me)") : name).font(.body)
                Text("\(voice.seconds.clockString) of speech")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.s)
            Button {
                withAnimation(.snappy) { AppSettings.setMyVoice(isMe ? nil : voice) }
            } label: {
                Image(systemName: isMe ? "person.crop.circle.fill" : "person.crop.circle")
                    .foregroundStyle(isMe ? Color.brandTaskText : Color.accentColor)
            }
            .accessibilityLabel(isMe ? "Not Me" : "This Is Me")
            Button {
                newName = name
                renaming = voice
            } label: {
                Image(systemName: "pencil")
            }
            .accessibilityLabel("Rename")
            if voices.count > 1 {
                Button {
                    mergingFrom = voice
                } label: {
                    Image(systemName: "arrow.triangle.merge")
                }
                .accessibilityLabel("Merge With")
            }
            Button {
                forgetting = voice
            } label: {
                Image(systemName: "trash").foregroundStyle(Color.brandDangerText)
            }
            .accessibilityLabel("Forget Voice")
        }
        .buttonStyle(.borderless)
    }

    /// A voice's name, with its speech where another voice has the same name: the choices of "Merge with".
    private func label(_ voice: VoiceProfile) -> String {
        let key = VoiceProfiles.nameKey(voice.name)
        let twins = voices.filter { VoiceProfiles.nameKey($0.name) == key }.count
        let name = SpeakerName.display(voice.name)
        return twins > 1 ? "\(name) · \(voice.seconds.clockString)" : name
    }

    /// "2 voices are named Anna · Merge": a quiet line above the list while two or more voices share a name.
    private func sameNameHint(_ group: [VoiceProfile]) -> some View {
        SettingsRowLayout {
            SettingsFootnote(String(localized: "\(group.count) voices are named \(SpeakerName.display(group.first?.name ?? ""))"))
        } trailing: {
            Button("Merge") { mergingGroup = group }
                .buttonStyle(PillButtonStyle())
        }
    }
}
