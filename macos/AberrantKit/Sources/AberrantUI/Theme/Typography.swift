import AppKit
import CoreText
import SwiftUI

/// One text style from the pen.dev mocks: family, size, weight, letter spacing and line height, as `aberrant/parity/specs` record them.
/// The fonts ship in `Resources/Fonts` and register on first use, so no launch hook is needed.
public struct TextStyle: Hashable, Sendable {
    public enum Family: String, Sendable {
        case inter = "Inter"
        case jetBrainsMono = "JetBrainsMono"
    }

    /// Only the weights the mocks use are bundled: Inter in all four, JetBrains Mono in regular and semibold.
    public enum Weight: String, Sendable {
        case regular = "Regular"
        case medium = "Medium"
        case semibold = "SemiBold"
        case bold = "Bold"
    }

    public let family: Family
    public let size: CGFloat
    public let weight: Weight
    /// Extra points between glyphs (pen.dev `letterSpacing`).
    public let tracking: CGFloat
    /// Line height as a multiple of `size` (pen.dev `lineHeight`); nil uses the font's natural line height.
    public let lineHeight: CGFloat?

    init(_ family: Family, _ size: CGFloat, _ weight: Weight, tracking: CGFloat = 0, lineHeight: CGFloat? = nil) {
        self.family = family
        self.size = size
        self.weight = weight
        self.tracking = tracking
        self.lineHeight = lineHeight
    }

    var postScriptName: String { "\(family.rawValue)-\(weight.rawValue)" }

    public var font: Font {
        _ = BundledFonts.registered
        return .custom(postScriptName, fixedSize: size)
    }

    public var nsFont: NSFont {
        _ = BundledFonts.registered
        return NSFont(name: postScriptName, size: size) ?? .systemFont(ofSize: size)
    }

    /// The height of one line as pen.dev lays it out: `lineHeight × size`, or the font's natural line height,
    /// rounded to whole points. Every text node in `aberrant/parity/specs` is a whole number of these tall.
    /// AppKit's line is often a point off, because it rounds ascender and descender separately
    /// (`NSLayoutManager.defaultLineHeight(for:)`): JetBrains Mono 11 is 15 pt in the mock and 14 pt in AppKit.
    var lineBox: CGFloat {
        let font = nsFont
        return (lineHeight.map { size * $0 } ?? font.ascender - font.descender + font.leading).rounded()
    }

    /// Spacing that grows AppKit's line to `lineBox` before macOS 26; it cannot tighten one.
    var lineSpacing: CGFloat {
        let font = nsFont
        return max(0, lineBox - (font.ascender.rounded() - font.descender.rounded() + font.leading.rounded()))
    }
}

public extension View {
    /// Sets the font and gives each line pen.dev's `lineBox`.
    func textStyle(_ style: TextStyle) -> some View {
        modifier(TextStyleModifier(style: style))
    }
}

private struct TextStyleModifier: ViewModifier {
    let style: TextStyle

    func body(content: Content) -> some View {
        let styled = content.font(style.font).tracking(style.tracking)
        if #available(macOS 26, *) {
            styled.lineHeight(.exact(points: style.lineBox))
        } else {
            styled.lineSpacing(style.lineSpacing).padding(.vertical, style.lineSpacing / 2)
        }
    }
}

private enum BundledFonts {
    /// Registers once, thread-safely (static let), and synchronously: the batch `CTFontManagerRegisterFontURLs`
    /// returns before registration finishes, so a lookup right after it could miss the font.
    static let registered: Void = {
        for url in Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
}

/// The chrome type scale. Every app-drawn text style in the 17 mock frames maps to one token; the comment names
/// the mock value (family size/weight) and where it appears. Left out on purpose: canvas annotations
/// (Inter 28/600 titles, 15/400 rationale), Ghostty's terminal text (JetBrains Mono 16/400 and 16/700, drawn
/// by the terminal's own font config) and the tooltip key hints (Inter 13.5/400 +0.4; design-decisions.md drops shortcut hints).
public extension TextStyle {
    /// Inter 12/700, line height 1. Project icon letter in sidebar rows.
    static let projectInitial = TextStyle(.inter, 12, .bold, lineHeight: 1)
    /// Inter 17/700, line height 1. Project icon letter in the collapsed rail.
    static let railInitial = TextStyle(.inter, 17, .bold, lineHeight: 1)
    /// Inter 20/700, line height 1. Project icon letter in a sidebar row.
    static let rowInitial = TextStyle(.inter, 20, .bold, lineHeight: 1)
    /// Inter 12/600, +0.1. PR number inside a PR chip.
    static let prNumber = TextStyle(.inter, 12, .semibold, tracking: 0.1)
    /// Inter 12/600. Segmented-control counts, PR state badge.
    static let countBadge = TextStyle(.inter, 12, .semibold)
    /// Inter 12/500. PR row link source ("Linked by agent", "From branch").
    static let linkSource = TextStyle(.inter, 12, .medium)
    /// Inter 13/400. Timestamps, notes file header, todo "blocked by", review meta, new-tab popover project.
    static let caption = TextStyle(.inter, 13, .regular)
    /// Inter 13/500. Hover actions on tree rows, check "Fix" button.
    static let captionAction = TextStyle(.inter, 13, .medium)
    /// Inter 13.5/400. PR checks line, branch base, subagent line, check counts.
    static let detail = TextStyle(.inter, 13.5, .regular)
    /// Inter 13.5/500. Session caption, "Open on GitHub", composer buttons.
    static let detailMedium = TextStyle(.inter, 13.5, .medium)
    /// Inter 13.5/600. List headers, split-diff side labels, banner, PR viewer section headings.
    static let detailStrong = TextStyle(.inter, 13.5, .semibold)
    /// Inter 14/400. Project status line ("Working · 3 tabs"), status captions. The most common chrome style.
    static let secondary = TextStyle(.inter, 14, .regular)
    /// Inter 14/500. Sidebar "Projects" header, review state.
    static let sectionHeader = TextStyle(.inter, 14, .medium)
    /// Inter 14/600. Change-list groups (Staged, Unstaged), diff view mode, comment author.
    static let groupLabel = TextStyle(.inter, 14, .semibold)
    /// Inter 14.5/400. Notes body text and checklist lines.
    static let body = TextStyle(.inter, 14.5, .regular)
    /// Inter 14.5/400, line height 1.4. PR conversation comment body.
    static let comment = TextStyle(.inter, 14.5, .regular, lineHeight: 1.4)
    /// Inter 14.5/400, line height 1.45. PR description.
    static let prose = TextStyle(.inter, 14.5, .regular, lineHeight: 1.45)
    /// Inter 14.5/500. Tab-strip actions (Claude, Codex, Theme), panel segmented labels.
    static let control = TextStyle(.inter, 14.5, .medium)
    /// Inter 14.5/600. Todo line, PR code-tab file name, merge buttons and menu.
    static let bodyStrong = TextStyle(.inter, 14.5, .semibold)
    /// Inter 15/400. Inactive tab title.
    static let tab = TextStyle(.inter, 15, .regular)
    /// Inter 15/500. Active tab title, PR row title.
    static let tabActive = TextStyle(.inter, 15, .medium)
    /// Inter 15/500. The sidebar's "Add project" row.
    static let addProjectRow = TextStyle(.inter, 15, .medium)
    /// Inter 15/600. Tooltip title, new-tab popover title.
    static let tooltipTitle = TextStyle(.inter, 15, .semibold)
    /// Inter 16/400. Palette query and placeholder, empty-state path.
    static let input = TextStyle(.inter, 16, .regular)
    /// Inter 16/500. Sidebar project name.
    static let projectName = TextStyle(.inter, 16, .medium)
    /// Inter 16/600. Selected project name, notes `##` heading.
    static let projectNameSelected = TextStyle(.inter, 16, .semibold)
    /// Inter 16.5/500. New-session option labels (Claude, Codex, Shell).
    static let option = TextStyle(.inter, 16.5, .medium)
    /// Inter 16.5/600, line height 1.3. PR viewer title.
    static let prTitle = TextStyle(.inter, 16.5, .semibold, lineHeight: 1.3)
    /// Inter 18/600. Theme HUD name.
    static let hudTitle = TextStyle(.inter, 18, .semibold)
    /// Inter 18/700. Notes `#` heading.
    static let noteTitle = TextStyle(.inter, 18, .bold)
    /// Inter 24/600, -0.2. Empty-state project name.
    static let emptyTitle = TextStyle(.inter, 24, .semibold, tracking: -0.2)

    /// JetBrains Mono 13/400. Todo number, PR code-tab file path.
    static let monoCaption = TextStyle(.jetBrainsMono, 13, .regular)
    /// JetBrains Mono 13.5/400. Branch names, notes code, change-row line counts, diff line numbers.
    static let monoDetail = TextStyle(.jetBrainsMono, 13.5, .regular)
    /// JetBrains Mono 13.5/600. Git status letter (M, A, D, ?).
    static let monoStatus = TextStyle(.jetBrainsMono, 13.5, .semibold)
    /// JetBrains Mono 14/400. Diff header +/- counts, PR branch.
    static let monoSecondary = TextStyle(.jetBrainsMono, 14, .regular)
    /// JetBrains Mono 14.5/400. Editor gutter line numbers.
    static let gutter = TextStyle(.jetBrainsMono, 14.5, .regular)
    /// JetBrains Mono 16/400. Editor code.
    static let code = TextStyle(.jetBrainsMono, 16, .regular)
}
