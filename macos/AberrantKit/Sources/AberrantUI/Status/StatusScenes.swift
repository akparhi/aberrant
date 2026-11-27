import AberrantCore
import SwiftUI

extension GalleryScene {
    /// The component sheet's "Status glyph" strip (fbqYM, node NlpNw): working, needs input, idle.
    static let statusScenes = [
        GalleryScene("status", size: CGSize(width: 108, height: 36)) { theme in
            HStack(spacing: 24) {
                ForEach([AgentStatus.working, .needsInput, .idle], id: \.self) { status in
                    StatusIndicatorView(status: status)
                }
            }
            .padding(12)
            .background(theme.chrome.surface.swiftUIColor, in: RoundedRectangle(cornerRadius: 8))
            .environment(\.chromeTheme, theme.chrome)
            .transaction { $0.disablesAnimations = true }
        },
    ]
}
