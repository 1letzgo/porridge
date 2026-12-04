import PhotosUI
import SwiftData
import SwiftUI

extension View {
    /// Keeps the room of the phone's tab bar free at the bottom of a page: lists and scroll views scroll under the
    /// bar, their last rows (and the chat's field) end above it.
    func keepsTabBarRoom() -> some View {
        modifier(TabBarRoomPadding())
    }
}

struct TabBarRoomPadding: ViewModifier {
    @Environment(\.tabBarRoom) private var room

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, room)
    }
}

/// Opens the entry of a `porridge://entry/<UUID>` link (`EntryLinkRouter`), now or once the list is on screen.
struct EntryLinkOpening: ViewModifier {
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .porridgeOpenEntry)) { _ in open() }
            .onAppear { open() }
    }
}

/// The hint of the day kept up with the entries, the setting and the day.
struct DailyHintRefresh: ViewModifier {
    let notes: [Note]
    let signature: Int
    let hintsEnabled: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: signature) { DailyHints.shared.refresh(notes: notes) }
            .onChange(of: hintsEnabled) { DailyHints.shared.refresh(notes: notes) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { DailyHints.shared.refresh(notes: notes) }
            }
    }
}

/// Files come into the list through a picker ("Import File") or by dropping them on it (Mac, iPad).
struct FileIntake: ViewModifier {
    @Binding var isPicking: Bool
    let add: ([URL]) -> Void

    func body(content: Content) -> some View {
        content
            // A second importer on the same view would replace the one for audio: this one sits on a view of its own.
            .background {
                Color.clear.fileImporter(isPresented: $isPicking, allowedContentTypes: [.image, .pdf, .data], allowsMultipleSelection: true) { result in
                    if let urls = try? result.get() { add(urls) }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                add(files)
                return true
            }
    }
}

/// Pictures come into the list from the photo library ("Import Photo"): the system's picker runs outside the app and
/// needs no access to the library. Several at once, in the order picked, each kept as the library has it (HEIC stays
/// HEIC); they are written to files (`PhotoImport`) and taken in like picked files, then the files are removed.
struct PhotoIntake: ViewModifier {
    @Binding var isPicking: Bool
    let add: ([URL]) -> Void
    /// None of the picked pictures could be loaded (an iCloud photo not downloadable now, say).
    let failed: () -> Void

    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            // On a view of its own, like the file importer, so the presentations of the list stay as they are.
            .background {
                Color.clear.photosPicker(
                    isPresented: $isPicking, selection: $picked, maxSelectionCount: nil, selectionBehavior: .ordered,
                    matching: .images, preferredItemEncoding: .current
                )
            }
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { @MainActor in
                    var pictures: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { pictures.append(data) }
                    }
                    let urls = PhotoImport.temporaryFiles(pictures)
                    guard !urls.isEmpty else { return failed() }
                    add(urls)
                    PhotoImport.discard(urls)
                }
            }
    }
}
