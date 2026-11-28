import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a paragraph draws behind its text: quotes a bar at the left edge, code a tint across the whole width; and
/// around its `<kbd>` keys a thin rounded frame.
/// Drawn per paragraph by its layout fragment, so the bar follows every wrapped line and the tint has no gaps
/// between letters, lines or empty lines (a `.backgroundColor` attribute only tints the glyphs).
final class NoteLayoutFragment: NSTextLayoutFragment {
    enum Decoration: Equatable {
        case quote
        case code
        /// A line of a callout: a quote's bar in the callout's color (`.noteCalloutKind`).
        case callout(String)
    }

    static let quoteBarWidth: CGFloat = 3
    static let quoteBarInset: CGFloat = 1

    let decoration: Decoration?
    /// The `<kbd>` keys of the paragraph (ranges in its own text): each gets a thin rounded frame over its tint.
    let keys: [NSRange]

    init(textElement: NSTextElement, range: NSTextRange?, decoration: Decoration?, keys: [NSRange] = []) {
        self.decoration = decoration
        self.keys = keys
        super.init(textElement: textElement, range: range)
    }

    /// The `<kbd>` keys of a paragraph (`.noteKeyboard`); only paragraphs with one get this fragment for them.
    static func keys(in paragraph: NSAttributedString) -> [NSRange] {
        guard paragraph.length > 0 else { return [] }
        var keys: [NSRange] = []
        paragraph.enumerateAttribute(.noteKeyboard, in: NSRange(location: 0, length: paragraph.length), options: []) { value, range, _ in
            guard value != nil else { return }
            if let last = keys.last, NSMaxRange(last) == range.location { keys[keys.count - 1].length += range.length } else { keys.append(range) }
        }
        return keys
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The decoration of a paragraph of the editor, from its kind (`NoteMarkdown`'s `.noteBlock`).
    static func decoration(for paragraph: NSAttributedString) -> Decoration? {
        guard paragraph.length > 0 else { return nil }
        switch paragraph.attribute(.noteBlock, at: 0, effectiveRange: nil) as? String {
        case "quote":
            if let kind = paragraph.attribute(.noteCalloutKind, at: 0, effectiveRange: nil) as? String { return .callout(kind) }
            return .quote
        case "code":
            // An HTML block is source shown dimmed, without the code tint.
            if paragraph.attribute(.noteCodeKind, at: 0, effectiveRange: nil) as? String == "html" { return nil }
            return .code
        default: return nil
        }
    }

    /// Where the decoration goes, in the fragment's own coordinates. The fragment starts where the text does (after
    /// the paragraph's indent), so both are placed from the container's edge (`-frame.minX`). Both are as tall as
    /// the fragment, spacing after it included: the bars of consecutive quote lines and the tint of consecutive
    /// code lines meet exactly, without gaps or darker overlaps (the colors are translucent).
    var decorationRect: CGRect {
        let frame = layoutFragmentFrame
        let height = frame.height
        guard let decoration else { return .zero }
        switch decoration {
        case .quote, .callout:
            return CGRect(x: Self.quoteBarInset - frame.minX, y: 0, width: Self.quoteBarWidth, height: height)
        case .code:
            var width = textLayoutManager?.textContainer?.size.width ?? frame.width
            if !(width.isFinite && width > 0 && width < 100_000) { width = frame.width }
            // A point up into the line before: fragments are drawn on their own surfaces, at whole pixels, which
            // otherwise leaves a hairline between code lines.
            return CGRect(x: -frame.minX, y: -1, width: width, height: height + 1)
        }
    }

    override var renderingSurfaceBounds: CGRect {
        decoration == nil ? super.renderingSurfaceBounds : super.renderingSurfaceBounds.union(decorationRect)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        if let decoration {
            let rect = decorationRect.offsetBy(dx: point.x, dy: point.y)
            context.saveGState()
            context.setFillColor(Self.resolved(color(of: decoration)).cgColor)
            // Without antialiasing the edge of one paragraph's fill and the next one's share no pixel: no seam
            // (lighter or darker) between lines at fractional positions.
            context.setShouldAntialias(false)
            context.fill(rect)
            context.restoreGState()
        }
        super.draw(at: point, in: context)
        if !keys.isEmpty { drawKeyFrames(at: point, in: context) }
    }

    /// The frames of the paragraph's `<kbd>` keys, one per line a key is on: a hairline, rounded, around the glyphs' tint.
    private func drawKeyFrames(at point: CGPoint, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(Self.resolved(NoteMarkdown.keyboardBorder).cgColor)
        context.setLineWidth(1)
        for line in textLineFragments {
            let lineRange = line.characterRange
            let bounds = line.typographicBounds
            for key in keys {
                let part = NSIntersectionRange(key, lineRange)
                guard part.length > 0 else { continue }
                let start = line.locationForCharacter(at: part.location).x
                let end = line.locationForCharacter(at: NSMaxRange(part)).x
                guard end > start else { continue }
                let rect = CGRect(x: point.x + bounds.minX + start, y: point.y + bounds.minY + 1, width: end - start, height: max(0, bounds.height - 2))
                    .insetBy(dx: 0.5, dy: 0.5)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
            }
        }
        context.strokePath()
        context.restoreGState()
    }

    private func color(of decoration: Decoration) -> PlatformColor {
        switch decoration {
        case .quote: NoteMarkdown.quoteBarColor
        case .code: NoteMarkdown.codeBackground
        case .callout(let kind): NoteMarkdown.calloutColor(kind)
        }
    }

    /// The color in the appearance the text is drawn in (light or dark): the Mac's current drawing appearance,
    /// iOS's current traits (both set by the text view while it draws).
    private static func resolved(_ color: PlatformColor) -> PlatformColor {
        #if os(macOS)
        return color
        #else
        return color.resolvedColor(with: UITraitCollection.current)
        #endif
    }
}

/// Hands TextKit 2 the decorated fragments for quote and code paragraphs. One for all editors: it keeps no state.
final class NoteLayoutDecorator: NSObject, NSTextLayoutManagerDelegate {
    static let shared = NoteLayoutDecorator()

    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        if let paragraph = textElement as? NSTextParagraph {
            let decoration = NoteLayoutFragment.decoration(for: paragraph.attributedString)
            // `<kbd>` keys get their frames; a paragraph without decoration or key keeps the plain fragment.
            let keys = NoteLayoutFragment.keys(in: paragraph.attributedString)
            if decoration != nil || !keys.isEmpty {
                return NoteLayoutFragment(textElement: textElement, range: textElement.elementRange, decoration: decoration, keys: keys)
            }
        }
        return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}
