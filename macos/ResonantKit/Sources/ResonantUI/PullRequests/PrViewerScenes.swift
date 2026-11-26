import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prViewerScenes: [GalleryScene] = [
        GalleryScene("pr-viewer", size: CGSize(width: 320, height: 700)) { _ in
            PrViewerScene(section: .summary)
        },
        GalleryScene("pr-viewer-code", size: CGSize(width: 320, height: 700)) { _ in
            PrViewerScene(section: .code)
        },
    ]
}

private struct PrViewerScene: View {
    let section: PRViewerView.Section
    private let fixture = PullRequestFixtures.open

    var body: some View {
        let request = fixture.pullRequest
        PRViewerView(request: request, onOpenOnGitHub: {}, onPopOut: {}, initialSection: section, content: .init { section in
            switch section {
            case .summary:
                VStack(alignment: .leading, spacing: 12) {
                    PRSummaryView(markdown: request.body)
                    PRChecksView(checks: request.checks)
                    PRConversationView(comments: fixture.comments, onSubmit: { _ in })
                }
            case .code:
                PRCodeView(files: fixture.files, hasMore: false, onSelect: { _ in }, onSetViewed: { _, _ in }, onLoadMore: {})
            }
        } banner: {
            PRHeadBanner(hasNewCommits: true, onReload: {})
        } footer: {
            PRActionsView(request: request, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
        })
    }
}
