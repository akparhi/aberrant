import AberrantCore
import SwiftUI

extension GalleryScene {
    static let changesScenes: [GalleryScene] = [
        GalleryScene("changes", size: CGSize(width: 320, height: 300)) { _ in
            ChangesGallery()
        },
    ]
}

/// The Changes list from the U4qcW mock.
private struct ChangesGallery: View {
    @State private var selection: AberrantCore.TabContent? = .diff(Self.projectRow, staged: false)

    var body: some View {
        ChangesListView(
            worktree: Self.worktree, status: Self.status, selection: selection,
            onOpenDiff: { path, staged in selection = .diff(path, staged: staged) },
            onSetStaged: { _, _ in },
            pullRequest: { ChangesPRHeaderView(request: Self.pullRequest, onSelect: {}, onOpenOnGitHub: {}) }
        )
    }

    private static let projectRow = RepoPath(rawValue: "Sources/Sidebar/ProjectRow.swift")
    private static let worktree = GitWorktree(
        root: URL(fileURLWithPath: "/tmp/aberrant"), branch: "akp/aberrant-panel", baseBranch: "main"
    )

    private static let status = GitStatus(
        staged: [
            change("Sources/Sidebar/PRChip.swift", .added, 48, 0),
            change("Sources/Sidebar/RightPanel.swift", .added, 112, 0),
        ],
        unstaged: [
            change(projectRow.rawValue, .modified, 10, 4),
            change("Sources/Sidebar/RailView.swift", .deleted, 0, 41),
            GitChange(path: RepoPath(rawValue: "design/aberrant.pen"), kind: .modified),
            change("notes.md", .untracked, 12, 0),
        ]
    )

    private static let pullRequest = PullRequest(
        summary: PullRequestSummary(
            ref: PullRequestRef(host: "github.com", repo: "akp/aberrant", number: 418),
            title: "Right panel: file tree and diff", state: .open,
            headBranch: "akp/aberrant-panel", baseBranch: "main", author: "akp"
        ),
        body: "", headSHA: "a1f3c09", changes: PullRequestChanges(additions: 170, deletions: 45, fileCount: 6),
        checks: (1...4).map { PullRequestCheck(id: "pass\($0)", name: "check \($0)", state: .passed) }
            + [PullRequestCheck(id: "run", name: "build", state: .pending)],
        mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true)
    )

    private static func change(_ path: String, _ kind: GitChange.Kind, _ additions: Int, _ deletions: Int) -> GitChange {
        GitChange(path: RepoPath(rawValue: path), kind: kind,
                  lineCounts: GitLineCounts(additions: additions, deletions: deletions))
    }
}
