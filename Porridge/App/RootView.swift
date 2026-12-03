import SwiftUI
import UIKit

struct RootView: View {
    @AppStorage(AppSettings.onboardingDoneKey) private var onboardingDone = false

    @State private var showStoreError = AppContainer.storeError != nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The selection bar is up (the Inbox's or a bowl's Select): the undo toast keeps above it.
    @State private var selectionBarShown = false
    /// Where the selection bar stands, for the toast on an iPad.
    @State private var selectionBarFrame: CGRect?

    var body: some View {
        // Read here, not only in the alert's binding (evaluated outside the body): the view is updated when it is set.
        let cleanupAsking = RecordingCleanupOffer.shared.asking
        // The three places as tabs (iPhone) or a split view (iPad); Settings is a page of the Bowls place.
        NotesView()
            // The undo toast after deleting, moving or clearing something; above the tab bar and its raised "+".
            .onPreferenceChange(SelectionBarShownKey.self) { selectionBarShown = $0 }
            .onPreferenceChange(SelectionBarFrameKey.self) { selectionBarFrame = $0 }
            .overlayPreferenceValue(EditorBarBoundsKey.self, alignment: .bottom) { editorBars in
                GeometryReader { proxy in
                    // iPad: while choosing several, over the selection bar in the list column (as wide as the bar
                    // at most), not across the list and the entry.
                    let column = sizeClass != .compact && selectionBarShown ? selectionBarFrame : nil
                    let root = proxy.frame(in: .global)
                    // A phone keeps 70 pt for the tab bar, and the selection bar in its place is lower than that.
                    let base: CGFloat = sizeClass == .compact || selectionBarShown ? 70 : 16
                    // An editor's bar (with or without a software keyboard): the toast stands above its top.
                    let barTop = editorBars.map { proxy[$0].minY }.min()
                    let bottom = barTop.map { max(base, proxy.size.height - $0 + Space.s) } ?? base
                    UndoToastView()
                        .frame(maxWidth: column.map(\.width) ?? .infinity)
                        .offset(x: column.map { $0.midX - root.midX } ?? 0)
                        .padding(.bottom, bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .animation(.snappy, value: selectionBarShown)
                        .animation(.snappy, value: bottom)
                }
            }
            // The progress of an export and what to do with the archive.
            .modifier(ExportSheetHost())
            // Sharing a bowl: the system's sheet for its people, and the questions before stopping or leaving.
            .modifier(BowlShareHost())
            .fullScreenCoverOrSheet(isPresented: .init(get: { !onboardingDone }, set: { onboardingDone = !$0 })) {
                OnboardingView {
                    // The onboarding showed the places already: no "What's New" card after it.
                    WhatsNew.dismiss()
                    onboardingDone = true
                }
            }
            .alert("Your Notes Could Not Be Opened", isPresented: $showStoreError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Porridge started without them. They are still on this device, but nothing you write now is kept. Please update the app or get in touch.\n\n\(AppContainer.storeError ?? "")")
            }
            // What the sharing of bowls has to say (a share that could not be opened, saved or left).
            .alert(
                "Sharing",
                isPresented: Binding(get: { BowlSharing.shared.notice != nil }, set: { if !$0 { BowlSharing.shared.notice = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(BowlSharing.shared.notice ?? "")
            }
            // The recordings from before, once per device (`RecordingCleanup`).
            .alert(
                RecordingCleanup.title,
                isPresented: Binding(get: { cleanupAsking != nil }, set: { _ in })
            ) {
                Button(RecordingCleanup.deleteAction, role: .destructive) { RecordingCleanup.answer(.delete) }
                Button(RecordingCleanup.keepAction) { RecordingCleanup.answer(.keepAudio) }
                Button(RecordingCleanup.laterAction, role: .cancel) { RecordingCleanup.answer(.notNow) }
            } message: {
                Text(RecordingCleanup.message(count: cleanupAsking ?? 0))
            }
            .onAppear {
                // Not over the onboarding, a sheet or a recording.
                RecordingCleanup.canAskNow = {
                    guard UserDefaults.standard.bool(forKey: AppSettings.onboardingDoneKey), RecordingCenter.stop == nil else { return false }
                    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                    guard let root = windows.first(where: \.isKeyWindow)?.rootViewController else { return false }
                    return root.presentedViewController == nil
                }
            }
    }
}
