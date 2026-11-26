import ResonantCore
import SwiftUI

extension GalleryScene {
    static let changesPrRowScenes: [GalleryScene] = [
        GalleryScene("changes-pr-row", size: CGSize(width: 320, height: 240)) { _ in
            ChangesPrRowGallery()
        },
    ]
}

private struct ChangesPrRowGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(spacing: 12) {
            ForEach([
                PullRequestFixtures.open.pullRequest,
                PullRequestFixtures.draft.pullRequest,
                PullRequestFixtures.merged.pullRequest,
                PullRequestFixtures.closed.pullRequest,
            ], id: \.summary.ref) { request in
                ChangesPRHeaderView(request: request, onSelect: {}, onOpenOnGitHub: {})
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }
}
