import Foundation
import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prViewerScenes: [GalleryScene] = [
        GalleryScene("pr-viewer", size: CGSize(width: 320, height: 817)) { _ in
            PrViewerScene(section: .summary)
        },
        GalleryScene("pr-viewer-upper", size: CGSize(width: 320, height: 855)) { theme in
            VStack(spacing: 0) {
                AreaModeBar(options: [(UpperMode.files, "Files", nil), (.changes, "Changes", "6"), (.pullRequests, "PRs", "2")], selection: .pullRequests)
                    .frame(height: 38)
                PrViewerScene(section: .summary)
            }
            .background(theme.chrome.surface.swiftUIColor)
        },
        GalleryScene("pr-viewer-code", size: CGSize(width: 320, height: 817)) { _ in
            PrViewerScene(section: .code)
        },
    ]
}

enum PrViewerMock {
    static let request = PullRequest(
        summary: PullRequestSummary(
            ref: PullRequestRef(host: "github.com", repo: "akparhi/resonant", number: 1287),
            title: "Right panel: PR viewer with Summary and Code tabs", state: .open,
            headBranch: "akp/resonant-panel-pr-viewer-summary-code", baseBranch: "main", author: "akparhi"
        ),
        body: """
            Adds a third right-panel mode for pull requests linked to the active session. \
            One PR opens as a surface with Summary and Code tabs.

            - Merge asks twice before it lands
            - New pushes pin the view until you reload
            """,
        headSHA: "5d0c1f4e2b7a9c3d8e6f1a2b3c4d5e6f7a8b9c0d",
        changes: PullRequestChanges(additions: 120, deletions: 34, fileCount: 8),
        checks: [
            PullRequestCheck(id: "1", name: "build · macos", state: .passed),
            PullRequestCheck(id: "2", name: "swift-test", state: .failed),
            PullRequestCheck(id: "3", name: "lint", state: .pending),
        ],
        mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true)
    )

    static func comments(now: Date = .now) -> [PullRequestComment] {
        [
            PullRequestComment(
                id: "1", author: "akparhi",
                body: "Switched the list to the linked-PR source, so agent links show first.",
                createdAt: now.addingTimeInterval(-2 * 3_600)
            ),
            PullRequestComment(
                id: "2", author: "akparhi", body: "Fixing swift-test, then merging.",
                createdAt: now.addingTimeInterval(-40 * 60)
            ),
        ]
    }
}

private struct PrViewerScene: View {
    let section: PRViewerView.Section
    private let request = PrViewerMock.request

    var body: some View {
        PRViewerView(request: request, onOpenOnGitHub: {}, onPopOut: {}, initialSection: section, content: .init { section in
            switch section {
            case .summary:
                VStack(alignment: .leading, spacing: 14) {
                    PRSummaryView(markdown: request.body)
                    PRChecksView(checks: request.checks)
                    PRConversationView(comments: PrViewerMock.comments(), onSubmit: { _ in })
                }
            case .code:
                let fixture = PullRequestFixtures.open
                PRCodeView(files: fixture.files, hasMore: false, onSelect: { _ in }, onSetViewed: { _, _ in }, onLoadMore: {})
            }
        } banner: {
            PRHeadBanner(hasNewCommits: true, onReload: {})
        } footer: {
            PRActionsView(request: request, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
        })
    }
}
