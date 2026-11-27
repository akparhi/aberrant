import Foundation
import AberrantCore
import SwiftUI

extension GalleryScene {
    static let prViewerScenes: [GalleryScene] = [
        GalleryScene("pr-viewer", size: CGSize(width: 320, height: 817)) { _ in
            PrViewerScene(section: .summary)
        },
        GalleryScene("pr-viewer-upper", size: CGSize(width: 320, height: 855)) { theme in
            VStack(spacing: 0) {
                AreaModeBar(options: [(UpperMode.files, "Files", nil), (.changes, "Changes", "6"), (.pullRequests, "PRs", "2")], selection: .pullRequests)
                    .panelHeaderRow()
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
    private static let started = Date(timeIntervalSince1970: 1_798_480_000)

    static let request = PullRequest(
        summary: PullRequestSummary(
            ref: PullRequestRef(host: "github.com", repo: "akparhi/resonant", number: 1287),
            title: "Right panel: PR viewer with Summary and Code tabs", state: .open,
            headBranch: "akp/aberrant-panel-pr-viewer-summary-code", baseBranch: "main", author: "akparhi"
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
            PullRequestCheck(id: "1", name: "build · macos", state: .passed, startedAt: started, completedAt: started + 134),
            PullRequestCheck(
                id: "2", name: "swift-test", state: .failed,
                url: URL(string: "https://github.com/akparhi/resonant/actions/runs/1287/job/2"),
                startedAt: started, completedAt: started + 62
            ),
            PullRequestCheck(id: "3", name: "lint", state: .pending, startedAt: started),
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
                id: "review-1", author: "mara", body: "", createdAt: now.addingTimeInterval(-3_600), verdict: .approved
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
                VStack(alignment: .leading, spacing: 10) {
                    PRSummaryView(markdown: request.body)
                    PRChecksView(checks: request.checks, onFix: { _ in })
                    PRConversationView(comments: PrViewerMock.comments(), onSubmit: { _ in })
                }
            case .code:
                let files = PRCodeMockFixture.files
                let file = files[0]
                VStack(alignment: .leading, spacing: 12) {
                    PRCodeView(files: files, hasMore: false, selected: file.path, onSelect: { _ in },
                               onSetViewed: { _, _ in }, onLoadMore: {})
                    VStack(alignment: .leading, spacing: 0) {
                        PRFileDiffHeader(file: file, fileNumber: 1, fileCount: files.count, viewedCount: 3)
                        PRFileDiffView(file: file, patch: .text(PRCodeMockFixture.projectRowPatch))
                    }
                }
            }
        } banner: {
            PRHeadBanner(hasNewCommits: true, onReload: {})
        } footer: {
            PRActionsView(request: request, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
        })
    }
}
