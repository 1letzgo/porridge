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

/// Files come into the list through a picker ("Photo or File") or by dropping them on it (Mac, iPad).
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
