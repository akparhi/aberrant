import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prFileDiffScenes = [
        GalleryScene("pr-file-diff", size: CGSize(width: 640, height: 520)) { _ in
            let files = PRCodeMockFixture.files
            VStack(alignment: .leading, spacing: 0) {
                PRFileDiffHeader(file: files[0], fileNumber: 1, fileCount: files.count, viewedCount: 3)
                PRFileDiffView(file: files[0], patch: .text(PRCodeMockFixture.projectRowPatch))
                    .frame(height: 340)
                PRFileDiffView(file: files[5], patch: .unavailable(.binary)).frame(height: 32)
                PRFileDiffView(file: files[6], patch: .unavailable(.truncated)).frame(height: 32)
                PRFileDiffView(file: files[7], patch: .unavailable(.oversize)).frame(height: 32)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        },
    ]
}
