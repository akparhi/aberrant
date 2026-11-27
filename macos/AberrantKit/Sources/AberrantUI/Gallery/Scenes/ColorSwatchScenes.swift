import AberrantCore
import SwiftUI

extension GalleryScene {
    /// One opaque swatch per chrome token, so a PNG reader can check each fill against the token's hex.
    static let colorSwatchScenes = [
        GalleryScene("color-swatches", size: CGSize(width: CGFloat(columns) * cell.width, height: height)) { theme in
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell.width), spacing: 0), count: columns), spacing: 0) {
                ForEach(chromeTokens(theme.chrome), id: \.name) { token in
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(ThemeColor(red: token.color.red, green: token.color.green, blue: token.color.blue)
                                .swiftUIColor)
                            .frame(width: cell.width, height: cell.height - captionHeight)
                        Text(token.name)
                            .textStyle(.caption)
                            .lineLimit(1)
                            .foregroundStyle(theme.chrome.foreground.swiftUIColor)
                            .frame(width: cell.width, height: captionHeight)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]

    private static let columns = 6
    private static let cell = CGSize(width: 96, height: 72)
    private static let captionHeight: CGFloat = 16
    private static var height: CGFloat {
        let rows = (chromeTokens(.oldestHouse).count + columns - 1) / columns
        return CGFloat(rows) * cell.height
    }

    /// Every `ThemeColor` stored property of `ChromeTheme`, read by reflection so new tokens join automatically.
    private static func chromeTokens(_ chrome: ChromeTheme) -> [(name: String, color: ThemeColor)] {
        Mirror(reflecting: chrome).children.compactMap { child in
            guard let name = child.label, let color = child.value as? ThemeColor else { return nil }
            return (name, color)
        }
    }
}
