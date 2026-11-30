import Foundation
import Observation
import SwiftData

/// The entries, bowls and chats of the iPhone and iPad app, fetched once and then again only when something changed:
/// the counterpart of the Mac's `Library` (owner, 2026-11-30, from the iPhone 17 Pro Max: "Das erste Scrollen der
/// wochenliste direkt nach appstart ist immer noch langsam": every message of the sync made the `@Query` over all
/// entries fetch the whole store again and drew the list and every page loaded, several times per message).
///
/// - A save of this app (any `ModelContext`: the user's changes, the processing's) fetches again in the next pass of
///   the run loop; several saves in a row make one fetch. What the user did (ticked, added, deleted, undone, filed) is in
///   the lists at once.
/// - A change the sync wrote into the store waits for the rest of its burst (`remoteDelay`): one fetch per burst. Gone
///   entries are taken out of the lists at once all the same (`isGoneForGood`), so nothing reads a deleted one.
/// - While Today's week strip is dragged or glides, a fetch waits until it rests (`DayStripMotion`).
///
/// `generation` counts the fetches; the values worked out from the entries (`idSignature`, `indexSignature`) are
/// worked out once per fetch, not at every drawing of the list.
@MainActor
@Observable
final class NoteStock {
    /// The app's stock, set when the app starts (`PorridgeApp`); nil in unit tests that make their own.
    static var shared: NoteStock?

    /// Newest change first, as the lists show them.
    private(set) var notes: [Note] = []
    private(set) var projects: [NoteFolder] = []
    private(set) var threads: [ChatThread] = []
    /// Counts the fetches.
    private(set) var generation = 0
    /// Changes when an entry comes or goes or the order changes.
    private(set) var idSignature = 0
    /// Wakes the search index (`NoteIndex.wakeSignature`).
    private(set) var indexSignature = 0

    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private let remoteDelay: Duration
    @ObservationIgnored private let localDelay: Duration
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var reloadDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// How long a change that came in through the sync waits for the rest of its burst (as the Mac's `Library`).
    static let remoteChangeDelay: Duration = .milliseconds(600)

    /// `observesStore`: follows the saves and the sync's changes (the app); tests call `setNeedsReload` themselves.
    init(context: ModelContext, remoteDelay: Duration = NoteStock.remoteChangeDelay, localDelay: Duration = .zero, observesStore: Bool = true) {
        self.context = context
        self.remoteDelay = remoteDelay
        self.localDelay = localDelay
        reload()
        guard observesStore else { return }
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsReload() }
        })
        observers.append(AppContainer.records.observeRemoteChanges { [weak self] in
            MainActor.assumeIsolated { self?.remoteChanged() }
        })
    }

    deinit {
        // A stock made by a test goes; the app's stays for the app's life.
        reloadTask?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// The sync changed the store: what is gone leaves the lists now, the rest is fetched with the burst.
    func remoteChanged() {
        dropGone()
        setNeedsReload(after: remoteDelay)
    }

    /// Something changed: the lists are fetched again shortly. A fetch already due sooner is kept; one due later (a
    /// change of the sync) is brought forward.
    func setNeedsReload(after delay: Duration? = nil) {
        let deadline = ContinuousClock.now.advanced(by: delay ?? localDelay)
        if let reloadDeadline, reloadDeadline <= deadline { return }
        reloadDeadline = deadline
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            if deadline > ContinuousClock.now {
                try? await Task.sleep(until: deadline, clock: .continuous)
            } else {
                // The next pass of the run loop: the saves of one action make one fetch.
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            // Not while the week strip moves: fetched once it rests.
            await DayStripMotion.shared.waitForRest()
            guard !Task.isCancelled, let self else { return }
            self.reloadDeadline = nil
            self.reload()
        }
    }

    /// A fetch is waiting (for its burst or for the strip).
    var isReloadPending: Bool { reloadDeadline != nil }

    /// Fetches everything now. A fetch that fails keeps what the lists held (an empty list would show every page empty
    /// until the next change).
    func reload() {
        StripDiagnostics.shared.measure(.stockReload) {
            if let fetched = try? context.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])) { notes = fetched }
            if let fetched = try? context.fetch(FetchDescriptor<NoteFolder>(sortBy: [SortDescriptor(\.name)])) { projects = fetched }
            if let fetched = try? context.fetch(FetchDescriptor<ChatThread>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])) { threads = fetched }
            derive()
            generation += 1
        }
    }

    /// Takes out what was deleted for good (by the sync, or here before the next fetch).
    private func dropGone() {
        guard notes.contains(where: \.isGoneForGood) || projects.contains(where: { $0.modelContext == nil })
            || threads.contains(where: { $0.modelContext == nil }) else { return }
        notes = notes.stillStored
        projects = projects.filter { $0.modelContext != nil }
        threads = threads.filter { $0.modelContext != nil }
        derive()
        generation += 1
    }

    private func derive() {
        var hasher = Hasher()
        for note in notes { hasher.combine(note.id) }
        idSignature = hasher.finalize()
        indexSignature = NoteIndex.wakeSignature(notes)
    }
}
