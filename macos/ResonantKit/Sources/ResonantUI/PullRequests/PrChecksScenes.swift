import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prChecksScenes: [GalleryScene] = [
        GalleryScene("pr-checks", size: CGSize(width: 340, height: 130)) { theme in
            VStack(alignment: .leading, spacing: 12) {
                Text("Checks")
                    .font(.headline)
                    .foregroundStyle(theme.chrome.foreground.swiftUIColor)
                PRChecksView(checks: PullRequestFixtures.open.pullRequest.checks)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.surface.swiftUIColor)
        },
    ]
}
