import AppKit

/// The appointments an Inbox entry's summary suggests, in a popover from the navy line under its row (owner,
/// 2026-12-04: "Die Vorschläge daraus, müssen in der inbox als Vorschläge angezeigt werden, ohne die Datei manuell zu
/// öffnen"): the summary tab's card (`SuggestedEventsView`), so each is added through Calendar's own dialog or dismissed
/// as there. Calendar's question ("Did you add …?") comes after Calendar opened, when the popover has closed: the card
/// is kept until the next popover and asks in the list's window.
@MainActor
final class InboxEventsPopover: NSObject {
    static let shared = InboxEventsPopover()

    private var popover: NSPopover?
    private var card: SuggestedEventsView?
    private var observing: Observing?

    static let width: CGFloat = 340

    func show(_ note: Note, from anchor: NSView) {
        popover?.close()
        observing?.cancel()
        let card = SuggestedEventsView()
        card.alertWindow = anchor.window
        let container = NSView()
        container.addSubview(card)
        card.pinEdges(to: container, insets: NSEdgeInsets(top: Space.macCardPadding, left: Space.macCardPadding, bottom: Space.macCardPadding, right: Space.macCardPadding))
        card.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = controller
        self.popover = popover
        self.card = card
        // The card follows the entry; once nothing waits any more the popover closes.
        observing = Observing { [weak self, weak note, weak card] in
            guard let self, let card else { return }
            let events = note.map { $0.isGoneForGood ? [] : $0.pendingEventSuggestions } ?? []
            if let note, !events.isEmpty {
                card.show(events, of: note)
            } else {
                self.popover?.close()
            }
        }
        container.layoutSubtreeIfNeeded()
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }
}
