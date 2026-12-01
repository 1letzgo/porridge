import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The app's type roles (`DESIGN.md › Typography`): each role is one of Apple's text styles, so it follows Dynamic Type
/// on iPhone and iPad and the system's sizes on the Mac. A view names a role (`.font(.rowTitle)`) or, where no role
/// fits, a text style; a fixed point size only with its reason beside it (the bar's title, symbols drawn as badges).
///
/// Apple's Human Interface Guidelines: "Use built-in text styles … to express hierarchy" and support Dynamic Type
/// (`typography.md`); 11 pt is the smallest readable size on iPhone and iPad, 10 pt on the Mac.
extension Font {
    /// The heading of a section of a list or of settings (`ListHeader`, `SettingsCard`): bold, in the section's color.
    static let sectionHeading = Font.subheadline.weight(.bold)
    /// The title of a card on the page (Today's cards, What's New, the answer card, suggested appointments).
    static let cardTitle = Font.subheadline.weight(.bold)
    /// A row's title (entries, bowls, settings rows).
    static let rowTitle = Font.body
    /// A row's second line (a preview, what a bowl holds, an appointment's time).
    static let rowDetail = Font.subheadline
    /// A row's footer (date, bowl, due day, counts of subtasks).
    static let rowMeta = Font.caption
    /// A count in a column at the end of a row: its digits line up from row to row.
    static let rowCount = Font.subheadline.monospacedDigit()
    /// The words of a pill, a chip or a small button.
    static let control = Font.subheadline.weight(.semibold)
    /// A main button (`ChunkyButtonStyle`).
    static let mainButton = Font.headline
    /// A note under a control or a section (settings' footnotes, hints).
    static let note = Font.footnote
}

#if os(macOS)
/// The Mac's type roles: the system's text styles (macOS sizes: large title 26, title 1 22, title 2 17, title 3 15,
/// body and headline 13, callout 12, subheadline 11, footnote and caption 10), with the weight a role needs.
enum MacType {
    /// A text style's size on the Mac, in a weight of the system font.
    static func font(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    /// The same with digits of one width (times, counts that stand under each other).
    static func digits(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }
}
#endif
