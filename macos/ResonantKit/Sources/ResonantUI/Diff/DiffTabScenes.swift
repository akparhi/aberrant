import ResonantCore
import SwiftUI

extension GalleryScene {
    static let diffTabScenes: [GalleryScene] = [
        GalleryScene("diff-tab", size: CGSize(width: 720, height: 200)) { _ in
            DiffTabView(diff: GitFixtures.stagedDiff)
        },
        GalleryScene("diff-tab-split", size: CGSize(width: 720, height: 200)) { _ in
            DiffTabView(diff: GitFixtures.stagedDiff, layout: .split)
        },
    ]
}
