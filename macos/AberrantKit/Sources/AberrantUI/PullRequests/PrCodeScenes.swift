import AberrantCore
import SwiftUI

extension GalleryScene {
    static let prCodeScenes: [GalleryScene] = [
        GalleryScene("pr-code", size: CGSize(width: 230, height: 420)) { _ in
            let files = PullRequestFixtures.large.files
            let firstPage = Array(files.prefix(30))
            PRCodeView(
                files: firstPage,
                hasMore: firstPage.count < files.count,
                selected: firstPage.first?.path,
                fileCount: files.count,
                onSelect: { _ in },
                onSetViewed: { _, _ in },
                onLoadMore: {}
            )
        },
    ]
}
