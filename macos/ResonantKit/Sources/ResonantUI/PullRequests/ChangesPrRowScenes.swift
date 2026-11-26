import ResonantCore
import SwiftUI

extension GalleryScene {
    static let changesPrRowScenes: [GalleryScene] = [
        GalleryScene("changes-pr-row", size: CGSize(width: 320, height: 200)) { _ in
            ChangesPrRowGallery()
        },
    ]
}

private struct ChangesPrRowGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(spacing: 0) {
            ForEach([
                PullRequestFixtures.open.pullRequest,
                PullRequestFixtures.draft.pullRequest,
                PullRequestFixtures.merged.pullRequest,
                PullRequestFixtures.closed.pullRequest,
            ], id: \.summary.ref) { request in
                ChangesPRHeaderView(request: request, onSelect: {}, onOpenOnGitHub: {})
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }
}
