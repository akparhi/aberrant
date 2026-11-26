import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prBannerScenes: [GalleryScene] = [
        GalleryScene("pr-banner", size: CGSize(width: 320, height: 184)) { _ in PRBannerGallery() },
    ]
}

private struct PRBannerGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach([true, false], id: \.self) { hasNewCommits in
                VStack(alignment: .leading, spacing: 6) {
                    Text(hasNewCommits ? "Head moved" : "Head unchanged")
                        .font(.headline)
                    PRHeadBanner(hasNewCommits: hasNewCommits, onReload: {})
                    Text("Pull request summary")
                        .font(.callout)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }
}
