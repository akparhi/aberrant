import AberrantCore
import SwiftUI

extension GalleryScene {
    static let paletteScenes: [GalleryScene] = [
        GalleryScene("palette", size: CGSize(width: 420, height: 520)) { theme in
            AberrantPaletteView(config: WorkspaceFixtures.config, onCommand: { _ in })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 24)
                .background(theme.chrome.background.swiftUIColor)
        }
    ]
}
