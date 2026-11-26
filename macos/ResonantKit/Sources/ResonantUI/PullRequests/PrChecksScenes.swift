import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prChecksScenes: [GalleryScene] = [
        GalleryScene("pr-checks", size: CGSize(width: 320, height: 135)) { theme in
            PRChecksView(checks: PullRequestFixtures.open.pullRequest.checks, onFix: { _ in })
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.chrome.surface.swiftUIColor)
        },
    ]
}
