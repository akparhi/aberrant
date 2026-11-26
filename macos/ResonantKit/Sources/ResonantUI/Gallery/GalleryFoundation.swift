import ResonantCore
import SwiftUI

extension GalleryScene {
    public static let foundationScenes = [GalleryScene("foundation", size: CGSize(width: 420, height: 206)) { theme in
        GalleryFoundation(theme: theme)
    }]
}

private struct GalleryFoundation: View {
    let theme: GalleryTheme
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                Image(systemName: SymbolAllowlist.palette)
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .accessibilityHidden(true)
                Text(theme.name)
                    .font(.headline)
            }
            HStack(spacing: 12) {
                IconLoader.image(named: "FoundationMark")?
                    .resizable()
                    .frame(width: 24, height: 24)
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("context-engineering").font(.callout.weight(.semibold))
                    Text("Working · 3 tabs").font(.caption)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(chrome.selection.swiftUIColor, in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 6) {
                Text("let").foregroundStyle(theme.syntax[.keyword].swiftUIColor)
                Text("project =")
                Text("\"resonant\"").foregroundStyle(theme.syntax[.string].swiftUIColor)
                Spacer(minLength: 0)
            }
            .font(.system(.callout, design: .monospaced))
            .padding(12)
            .background(theme.terminal.background.swiftUIColor, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.galleryFoundation)
    }
}
