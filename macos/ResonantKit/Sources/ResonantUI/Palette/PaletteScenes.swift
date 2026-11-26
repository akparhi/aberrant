import ResonantCore
import SwiftUI

extension GalleryScene {
    static let paletteScenes: [GalleryScene] = [
        GalleryScene("palette", size: CGSize(width: 460, height: 910)) { theme in
            PaletteGallery(theme: theme)
        }
    ]
}

private struct PaletteGallery: View {
    let theme: GalleryTheme

    var body: some View {
        ResonantPaletteView(config: WorkspaceFixtures.config, onCommand: { _ in })
            .padding(12)
            .background(theme.chrome.background.swiftUIColor)
    }
}
