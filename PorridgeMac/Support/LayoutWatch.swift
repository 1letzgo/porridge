#if DEBUG
import AppKit

/// Debug builds only: how often the list's cells are laid out and measure their wrapping labels again, so a row that
/// keeps laying itself out (a part of it widening the cell, the cell then measuring narrower, and so on) shows before
/// AppKit ends the app over it ("more Update Constraints in Window passes than there are views", 0366def).
/// A cell laid out more than `turnLimit` times before the run loop rests, or more than `secondLimit` times within one
/// second, is an alarm: written to the console and kept for the debug driver (`layout-watch`).
@MainActor
enum LayoutWatch {
    struct Tally {
        var layouts = 0
        /// `fitWrappingLabels` gave a label a new width (and the row was measured again).
        var refits = 0
        /// The most one cell of the class was laid out in one turn of the run loop, and within one second.
        var peakTurn = 0
        var peakSecond = 0
    }

    /// More passes than this in one turn of the run loop: the layout does not settle.
    static let turnLimit = 12
    /// More than this within a second: it settles only slowly (a live resize lays a row out once a frame, 60 a second).
    static let secondLimit = 90

    private(set) static var tallies: [String: Tally] = [:]
    private(set) static var alarms: [String] = []
    private static var turn: [ObjectIdentifier: Int] = [:]
    private static var second: [ObjectIdentifier: (start: Date, count: Int)] = [:]
    private static var observer: CFRunLoopObserver?

    /// A cell's `layout()` ran.
    static func layout(_ view: NSView) {
        startIfNeeded()
        let name = String(describing: type(of: view))
        let id = ObjectIdentifier(view)
        var tally = tallies[name, default: Tally()]
        tally.layouts += 1
        let inTurn = turn[id, default: 0] + 1
        turn[id] = inTurn
        let now = Date()
        var window = second[id] ?? (now, 0)
        if now.timeIntervalSince(window.start) > 1 { window = (now, 0) }
        window.count += 1
        second[id] = window
        tally.peakTurn = max(tally.peakTurn, inTurn)
        tally.peakSecond = max(tally.peakSecond, window.count)
        tallies[name] = tally
        let which = view.accessibilityLabel().map { " (“\($0.prefix(40))”)" } ?? ""
        if inTurn == turnLimit + 1 { alarm("\(name)\(which) laid out \(inTurn) times in one turn of the run loop") }
        if window.count == secondLimit + 1 { alarm("\(name)\(which) laid out \(window.count) times within a second") }
    }

    /// `fitWrappingLabels` set a label's width anew (the last few kept: a width going back and forth does not settle).
    static func refit(_ view: NSView, from old: CGFloat, to new: CGFloat) {
        let name = String(describing: type(of: view))
        tallies[name, default: Tally()].refits += 1
        recent.append("\(name) \(Int(old))→\(Int(new)) (cell \(Int(view.frame.width)))")
        if recent.count > 16 { recent.removeFirst() }
    }

    private(set) static var recent: [String] = []

    static func reset() {
        tallies = [:]
        alarms = []
        recent = []
        turn = [:]
        second = [:]
    }

    /// One line per class: layouts, refits, the peaks; then the alarms.
    static var summary: String {
        let lines = tallies.sorted { $0.key < $1.key }.map { name, tally in
            "\(name) layouts=\(tally.layouts) refits=\(tally.refits) peakTurn=\(tally.peakTurn) peakSecond=\(tally.peakSecond)"
        }
        return (lines + (recent.isEmpty ? [] : ["last refits: " + recent.joined(separator: ", ")]) + (alarms.isEmpty ? ["alarms: none"] : alarms.map { "ALARM " + $0 })).joined(separator: "\n")
    }

    private static func alarm(_ text: String) {
        alarms.append(text)
        NSLog("LayoutWatch: %@", text)
    }

    private static func startIfNeeded() {
        guard observer == nil else { return }
        // Before the run loop sleeps the turn is over: count afresh.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { turn.removeAll(keepingCapacity: true) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }
}

/// Debug builds only: whether every row of a table keeps within its column at the width it has: the cell no wider
/// than the column and no higher than its row, each part of it inside the cell, the parts of a line side by side not over one another, and the
/// row as high as its cell asks (`row-check`).
@MainActor
enum RowCheck {
    /// The problems of the table's rows that are laid out; empty when every row fits.
    /// Each row scrolled into view in turn and laid out, so every row (not only those on screen) is checked; the
    /// list scrolled back to the top after.
    static func problems(in table: NSTableView, title: (NSTableCellView) -> String) -> (rows: Int, problems: [String]) {
        var found: [String] = []
        var rows = 0
        for row in 0..<table.numberOfRows {
            table.scrollRowToVisible(row)
            table.enclosingScrollView?.layoutSubtreeIfNeeded()
            let result = problems(in: table, row: row, title: title)
            rows += result.checked ? 1 : 0
            found += result.problems
        }
        table.scrollRowToVisible(0)
        return (rows, found)
    }

    private static func problems(in table: NSTableView, row: Int, title: (NSTableCellView) -> String) -> (checked: Bool, problems: [String]) {
        let column = table.tableColumns.first?.width ?? table.bounds.width
        let visible = table.enclosingScrollView?.contentView.bounds.width ?? table.bounds.width
        var found: [String] = []
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
              let rowView = table.rowView(atRow: row, makeIfNecessary: false) else { return (false, []) }
        let name = "\(row) \(title(cell))"
        let frame = cell.convert(cell.bounds, to: table)
        if cell.frame.width > column + 0.5 || frame.maxX > min(rowView.frame.maxX, visible) + 0.5 {
            found.append("\(name): cell w=\(Int(cell.frame.width)) maxX=\(Int(frame.maxX)) column=\(Int(column)) visible=\(Int(visible))")
        }
        let height = table.rect(ofRow: row).height
        let rect = table.rect(ofRow: row)
        // A section's head floating at the top stands where the scroll puts it.
        if !rowView.isFloating, abs(rowView.frame.minY - rect.minY) > 0.5 || abs(rowView.frame.height - rect.height) > 0.5 {
            found.append("\(name): row view y=\(Int(rowView.frame.minY)) h=\(Int(rowView.frame.height)), its row y=\(Int(rect.minY)) h=\(Int(rect.height))")
        }
        if cell.frame.height > rowView.bounds.height + 0.5 || cell.frame.minY < -0.5 {
            found.append("\(name): cell y=\(Int(cell.frame.minY)) h=\(Int(cell.frame.height)) in a row of \(Int(rowView.bounds.height))")
        }
        if cell.fittingSize.height > height + 1 {
            found.append("\(name): cut h=\(Int(height)) fit=\(Int(cell.fittingSize.height))")
        }
        check(cell, in: cell, name: name, found: &found)
        return (true, found)
    }

    private static func check(_ view: NSView, in cell: NSView, name: String, found: inout [String]) {
        for sub in view.subviews where !sub.isHidden && sub.alphaValue > 0 {
            // Alignment rects: a label's frame reaches 2 pt past its words on each side, so two labels side by side
            // overlap there by design.
            let frame = view.convert(sub.alignmentRect(forFrame: sub.frame), to: cell)
            if frame.width > 0, frame.minX < -0.5 || frame.maxX > cell.bounds.width + 0.5 {
                found.append("\(name): \(describe(sub)) x=\(Int(frame.minX))…\(Int(frame.maxX)) outside 0…\(Int(cell.bounds.width))")
            }
            // 1 pt over the edge is the timeline's bar, joining the next row's.
            if frame.height > 0, frame.minY < -1.5 || frame.maxY > cell.bounds.height + 1.5 {
                found.append("\(name): \(describe(sub)) y=\(Int(frame.minY))…\(Int(frame.maxY)) outside 0…\(Int(cell.bounds.height))")
            }
            if let stack = sub as? NSStackView, stack.orientation == .horizontal {
                let parts = stack.arrangedSubviews.filter { !$0.isHidden && $0.frame.width > 0 }
                    .map { ($0, $0.alignmentRect(forFrame: $0.frame)) }.sorted { $0.1.minX < $1.1.minX }
                for (a, b) in zip(parts, parts.dropFirst()) where b.1.minX < a.1.maxX - 0.5 {
                    found.append("\(name): \(describe(a.0)) over \(describe(b.0)) (\(Int(a.1.minX))…\(Int(a.1.maxX)) / \(Int(b.1.minX))…\(Int(b.1.maxX)))")
                }
            }
            // A label shown narrower than its words, that does not cut them with "…", loses them unseen.
            if let label = sub as? NSTextField, !(label is WrappingLabel), label.maximumNumberOfLines == 1,
               label.lineBreakMode != .byTruncatingTail, label.lineBreakMode != .byTruncatingMiddle,
               label.attributedStringValue.length > 0, label.intrinsicContentSize.width > label.frame.width + 1,
               !truncatesByAttributes(label) {
                found.append("\(name): \(describe(label)) clipped (\(Int(label.frame.width)) of \(Int(label.intrinsicContentSize.width)))")
            }
            check(sub, in: cell, name: name, found: &found)
        }
    }

    private static func truncatesByAttributes(_ label: NSTextField) -> Bool {
        let text = label.attributedStringValue
        guard text.length > 0, let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return false }
        return style.lineBreakMode == .byTruncatingTail
    }

    private static func describe(_ view: NSView) -> String {
        if let field = view as? NSTextField { return "“\(field.stringValue.prefix(24))”" }
        if let button = view as? NSButton, !button.title.isEmpty { return "[\(button.title.prefix(20))]" }
        return String(describing: type(of: view))
    }
}
#endif
