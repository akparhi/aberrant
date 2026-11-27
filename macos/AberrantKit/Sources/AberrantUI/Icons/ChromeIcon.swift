import AberrantCore
import SwiftUI

/// A 14 pt chrome glyph whose ink box matches the mock's: the file kind is 10.5×13, the theme palette 12×11.5.
/// The diff kind is the mock's own file-with-± path, which fills the 14 pt box as drawn.
public struct ChromeIcon: View {
    public enum Kind {
        case theme, file, diff
    }

    private let kind: Kind
    @Environment(\.chromeTheme) private var chrome

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var body: some View {
        Group {
            switch kind {
            case .theme: symbol(SymbolAllowlist.palette, ink: CGSize(width: 12, height: 11.5))
            case .file: symbol(SymbolAllowlist.file, ink: CGSize(width: 10.5, height: 13))
            case .diff: ChromeGlyph(.fileDiff)
            }
        }
        .frame(width: 14, height: 14)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private func symbol(_ name: String, ink: CGSize) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .frame(width: ink.width, height: ink.height)
    }
}

/// A mock glyph no SF Symbol stands in for, drawn in the foreground style and stretched to the frame.
/// The SVGs live in `Aberrant.xcassets/Chrome`.
public struct ChromeGlyph: View {
    public enum Name: String {
        /// The mock's diff-file path (diff header and diff tab), on a 24 pt grid.
        case fileDiff = "file-diff"
        /// Phosphor's git-branch-fill, on a 256 pt grid.
        case gitBranch = "git-branch-fill"
        /// Phosphor's magnifying-glass-fill, on a 256 pt grid.
        case magnifyingGlass = "magnifying-glass-fill"
        /// Phosphor's sliders-horizontal-fill, on a 256 pt grid.
        case sliders = "sliders-horizontal-fill"
    }

    private let name: Name

    public init(_ name: Name) {
        self.name = name
    }

    public var body: some View {
        // Filling through a mask keeps the exact token colour; tinting the template NSImage shifts it.
        Rectangle()
            .mask { IconLoader.image(named: "Chrome/\(name.rawValue)")?.resizable() }
            .accessibilityHidden(true)
    }
}
