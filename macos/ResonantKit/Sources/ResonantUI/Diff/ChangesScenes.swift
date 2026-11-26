import ResonantCore
import SwiftUI

extension GalleryScene {
    static let changesScenes: [GalleryScene] = [
        GalleryScene("changes", size: CGSize(width: 320, height: 256)) { _ in
            ChangesGallery()
        },
    ]
}

private struct ChangesGallery: View {
    @State private var selection: ResonantCore.TabContent? = .diff(GitFixtures.sourcePath, staged: false)

    var body: some View {
        ChangesListView(worktree: GitFixtures.worktree, status: Self.status, selection: selection) { path, staged in
            selection = .diff(path, staged: staged)
        }
    }

    private static let status = GitStatus(
        staged: GitFixtures.status.staged,
        unstaged: GitFixtures.status.unstaged + [
            GitChange(path: RepoPath(rawValue: "Sources/Sidebar/RailView.swift"), kind: .deleted,
                      lineCounts: GitLineCounts(additions: 0, deletions: 41)),
            GitChange(path: RepoPath(rawValue: "Design/resonant.pen"), kind: .modified),
        ]
    )
}
