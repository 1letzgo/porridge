import CoreGraphics

/// The app's spacing: one scale on the 4 pt grid and the roles drawn from it (`DESIGN.md › Spacing`). Views name a
/// role (`Space.pageMargin`, `Space.cardPadding`), never a bare number; a step of the scale (`Space.s`) only where no
/// role fits. iPhone, iPad, the Mac and the widgets share the scale; the roles say where a platform differs.
///
/// Apple's Human Interface Guidelines ask for consistent alignment and grouping (`layout.md › Visual hierarchy`:
/// "Align elements to make them easier to scan … Group related items"), controls of 44 × 44 pt on iPhone and iPad and
/// 28 × 28 pt on the Mac with about 12 pt between bezeled controls (`accessibility.md › Mobility`), and 16 pt margins
/// in widgets (`widgets.md › Choosing margins and padding`).
enum Space {
    // MARK: The scale

    /// 2 pt: a second line under its title, a symbol beside a small word.
    static let xxs: CGFloat = 2
    /// 4 pt: a symbol and its words, a heading and its hairline, small groups inside a row.
    static let xs: CGFloat = 4
    /// 8 pt: between pills, chips and small controls; the rows of a group.
    static let s: CGFloat = 8
    /// 12 pt: from a row's tile to its title; the inside of a small box (a chip of text, a bubble).
    static let m: CGFloat = 12
    /// 16 pt: the inside of a card; below the page's bar; the rows of a sheet.
    static let l: CGFloat = 16
    /// 20 pt: the page's margin (iPhone and iPad lists, bars, settings, sheets of the app's own).
    static let xl: CGFloat = 20
    /// 24 pt: around a page's message (empty views, onboarding); the Mac's detail margin.
    static let xxl: CGFloat = 24
    /// 32 pt: between the sections of a page that is no list (settings).
    static let xxxl: CGFloat = 32

    // MARK: Roles

    /// The leading and trailing margin of every page: the bar's title, the list's rows, the search field and its
    /// chips, the entry's text and the settings line up on it. The system's own lists and forms (`Form`,
    /// `.insetGrouped`, the iPad's navigation bars) keep the system's margins.
    static let pageMargin: CGFloat = xl
    /// Between the bar of a page and what is below it.
    static let headerGap: CGFloat = l
    /// Between two sections of a page that is no list (settings, the Mac's settings panes).
    static let sectionGap: CGFloat = xxxl
    /// A section heading's title and its hairline, and the hairline and the first row.
    static let headingGap: CGFloat = xs
    /// The inside of a card (Today's cards, the answer card, Triage's card, What's New) and of a flat panel.
    static let cardPadding: CGFloat = l
    /// The inside of a small box within a page or card (a chat action, a bubble, a field's frame).
    static let boxPadding: CGFloat = m
    /// Between the lines inside a card or box.
    static let cardSpacing: CGFloat = m
    /// Above and below a row's content in a list (the row stays at least 44 pt with its 30 pt tile; a deliberate
    /// value off the grid, `DESIGN.md › Spacing`).
    static let rowVertical: CGFloat = 10
    /// From a row's tile to its title.
    static let iconGap: CGFloat = m
    /// From a symbol to its words in a label.
    static let symbolGap: CGFloat = xs
    /// Between pills, chips and other small controls side by side or wrapping.
    static let controlGap: CGFloat = s
    /// A chip's words to its capsule (the search's scope and kinds, tags, the settings' areas, sources): 12 × 7, a
    /// chip 34 pt high; off the grid on purpose, its look is kept (owner, 2026-12-01). Its target is 44 pt all the
    /// same (`minimumTapTarget`).
    static let chipHorizontal: CGFloat = m
    static let chipVertical: CGFloat = 7
    /// How far a chip's target reaches above and below it to be 44 pt high ((44 − 34) / 2); a row of chips in a
    /// scroll view takes it inside, so the target is not cut at the scroll view's edge.
    static let chipTapInset: CGFloat = 5
    /// A chip as drawn at the default text size (subheadline, `chipVertical` above and below).
    static let chipHeight: CGFloat = 34
    /// A section heading (`ListHeader`): its title to its count and to its hairline (6 pt, as drawn since stage 7).
    static let headingSpacing: CGFloat = 6
    /// The page's bar (`ChromeBar`): back pill, square, title and the row of pills (10 pt, as measured by the bar).
    static let barSpacing: CGFloat = 10
    /// Above and below a main button's label (`ChunkyButtonStyle`): a button 50 pt high.
    static let buttonVertical: CGFloat = 14
    /// From a bar over the keyboard (the editor's bar, Done) to the keyboard.
    static let keyboardGap: CGFloat = 6
    /// The smallest target a finger presses (iPhone, iPad).
    static let minTarget: CGFloat = 44
    /// The smallest target a pointer clicks (Mac).
    static let minPointerTarget: CGFloat = 28
    /// Floating bars over the page (the editor's bar, the toast): from the screen's edge.
    static let floatingMargin: CGFloat = m

    // MARK: Mac

    /// The Mac's window content: a sheet's or a pane's margin.
    static let macWindowMargin: CGFloat = xl
    /// The Mac's detail (an entry, the chat): its leading and trailing margin.
    static let macDetailMargin: CGFloat = xxl
    /// The inside of a card on the Mac (suggested to-dos and appointments, Today's cards, popovers): 14 pt was
    /// 14/16/12 before.
    static let macCardPadding: CGFloat = l
    /// The inside of a small box on the Mac (the answer card, a chat action).
    static let macBoxPadding: CGFloat = m

    // MARK: Widgets

    /// Content of a widget that draws its own margin (the Lock Screen's Live Activity); every other widget keeps the
    /// system's content margins.
    static let widgetMargin: CGFloat = l
}
