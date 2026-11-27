import AberrantCore
import SwiftUI

extension GalleryScene {
    static let prFooterScenes: [GalleryScene] = [
        GalleryScene("pr-footer", size: CGSize(width: 320, height: 164)) { _ in
            PrFooterGallery()
        },
    ]
}

private struct PrFooterGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            footer("Open pull request", request: PullRequestFixtures.open.pullRequest)
            footer("Draft pull request", request: PullRequestFixtures.draft.pullRequest)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func footer(_ title: String, request: PullRequest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .textStyle(.caption)
                .padding(.horizontal, 12)
            PRActionsView(request: request, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
        }
    }
}
