import SwiftData
import SwiftUI

/// Pick the meetings to add to `base`; they are combined into it in time order.
struct MergeNotesSheet: View {
    let base: Note
    var onMerged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(ProcessingService.self) private var processing

    @State private var selection = Set<UUID>()
    @State private var isMerging = false
    @State private var errorMessage: String?

    /// The finished recordings of the app's stock (`NoteStock`), the newest first.
    private var candidates: [Note] {
        (NoteStock.shared?.notes ?? [])
            .filter { $0.id != base.id && !$0.isGoneForGood && !$0.isDeleted && $0.isRecording && $0.status == .ready && processing.stages[$0.id] == nil }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var chosen: [Note] {
        candidates.filter { selection.contains($0.id) }
    }

    /// What becomes of the audio (`AudioRetention.mergeWarning`): deleted without Keep Audio; with it, dropped when
    /// not every recording is here or in iCloud (those are downloaded first, `NoteMerger`).
    private var audioWarning: String? {
        chosen.isEmpty ? nil : AudioRetention.mergeWarning([base] + chosen)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if candidates.isEmpty {
                    EmptyStateView(title: String(localized: "Nothing to Merge"), message: String(localized: "There are no other finished recordings."), systemImage: "person.2.wave.2")
                } else {
                    ScrollView {
                        LazyVStack(spacing: Space.l) {
                            ForEach(candidates) { meeting in
                                row(meeting)
                            }
                        }
                        .padding(Space.pageMargin)
                    }
                }
                footer
            }
            .background(Color.appGroupedBackground)
            .brandNavigationTitle(String(localized: "Merge Recordings"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isMerging)
                }
            }
            .alert("Merge Failed", isPresented: .shown(errorMessage != nil, dismiss: { errorMessage = nil })) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        // A sheet: its empty view centers in the sheet, whatever page opened it.
        .emptyStateSheet()
        .interactiveDismissDisabled(isMerging)
    }

    private func row(_ meeting: Note) -> some View {
        let selected = selection.contains(meeting.id)
        return Button {
            if selected { selection.remove(meeting.id) } else { selection.insert(meeting.id) }
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selected ? Color.brandSkyText : Color.brandNavy.opacity(0.35))
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(meeting.displayTitle)
                        .font(.headline)
                        .foregroundStyle(Color.brandNavy)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: Space.s) {
                        Text(meeting.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                        Text("·")
                        Text(meeting.duration.durationText)
                    }
                    .font(.caption)
                    .foregroundStyle(Color.brandNavy.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            .chunkyCard(fill: selected ? Color.brandSky.opacity(0.18) : nil)
        }
        .buttonStyle(.plain)
        .disabled(isMerging)
    }

    private var footer: some View {
        VStack(spacing: Space.s) {
            if let audioWarning {
                Label(audioWarning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.brandNavy.opacity(0.7))
            }
            if !chosen.isEmpty {
                Text("Combined in time order into “\(base.displayTitle)”. The other meetings are removed.")
                    .font(.footnote)
                    .foregroundStyle(Color.brandNavy.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            Button {
                Task { await merge() }
            } label: {
                if isMerging {
                    ProgressView().tint(Color.brandNavy)
                } else {
                    Text(chosen.isEmpty ? "Merge" : "Merge \(chosen.count + 1) Recordings")
                }
            }
            .buttonStyle(ChunkyButtonStyle())
            .disabled(chosen.isEmpty || isMerging)
        }
        .padding(.horizontal, Space.pageMargin)
        .padding(.top, Space.s)
        .padding(.bottom, Space.l)
    }

    private func merge() async {
        isMerging = true
        defer { isMerging = false }
        do {
            try await NoteMerger.merge(chosen, into: base, context: context)
            onMerged()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
