import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prFileDiffScenes = [
        GalleryScene("pr-file-diff", size: CGSize(width: 460, height: 300)) { _ in
            VStack(alignment: .leading, spacing: 8) {
                PRFileDiffView(
                    file: PullRequestFixtures.open.files[0],
                    patch: .text("""
                        @@ -16 +16 @@
                        -return selection
                        +return selection.clamped(to: length)
                        """)
                )
                .frame(height: 90)

                PRFileDiffView(file: PullRequestFixtures.large.files[0], patch: .unavailable(.binary))
                PRFileDiffView(file: PullRequestFixtures.large.files[1], patch: .unavailable(.truncated))
                PRFileDiffView(file: PullRequestFixtures.large.files[2], patch: .unavailable(.oversize))
            }
            .padding(12)
        },
    ]
}
