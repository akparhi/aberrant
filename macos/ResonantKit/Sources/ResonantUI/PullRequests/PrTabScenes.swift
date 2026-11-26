import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prTabScenes: [GalleryScene] = [
        GalleryScene("pr-tab", size: CGSize(width: 1000, height: 480)) { _ in
            let fixture = PullRequestFixtures.open
            PRTabView(
                request: fixture.pullRequest,
                onOpenOnGitHub: {},
                files: {
                    PRCodeView(
                        files: fixture.files, hasMore: false, onSelect: { _ in }, onSetViewed: { _, _ in }, onLoadMore: {}
                    )
                    .padding(12)
                },
                diff: {
                    if let file = fixture.files.first {
                        PRFileDiffView(file: file, patch: .text("""
                            @@ -16 +16 @@
                            -return selection
                            +return selection.clamped(to: length)
                            """))
                            .padding(12)
                    }
                }
            )
        },
    ]
}
