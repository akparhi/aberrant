import Foundation

public enum GitFixtures {
    public static let worktree = GitWorktree(
        root: URL(fileURLWithPath: "/workspace/aberrant", isDirectory: true),
        branch: "feature/files-panel",
        baseBranch: "main",
        remoteURL: "git@example.com:workspace/aberrant.git"
    )

    public static let sourcePath = RepoPath(rawValue: "Sources/Panel.swift")
    private static let oldDocsPath = RepoPath(rawValue: "docs/sidebar.md")
    private static let docsPath = RepoPath(rawValue: "docs/files.md")
    private static let notesPath = RepoPath(rawValue: "docs/editor-notes.md")
    public static let document = DocumentSnapshot(
        url: worktree.root.appendingPathComponent(sourcePath.rawValue),
        text: "struct Panel {\n    let title = \"Changes\"\n    let showsCounts = true\n}\n",
        version: DocumentVersion("fixture-panel-v1")
    )

    public static let status = GitStatus(
        staged: [
            GitChange(path: sourcePath, kind: .modified, lineCounts: GitLineCounts(additions: 1, deletions: 1)),
            GitChange(path: docsPath, kind: .renamed(from: oldDocsPath),
                      lineCounts: GitLineCounts(additions: 0, deletions: 0)),
        ],
        unstaged: [
            GitChange(path: sourcePath, kind: .modified, lineCounts: GitLineCounts(additions: 1, deletions: 0)),
            GitChange(path: notesPath, kind: .untracked, lineCounts: GitLineCounts(additions: 1, deletions: 0)),
        ]
    )

    public static let stagedDiff = GitDiff(oldPath: sourcePath, newPath: sourcePath, content: .text([
        GitDiffHunk(oldLines: 1..<4, newLines: 1..<4, lines: [
            GitDiffLine(.context, "struct Panel {"),
            GitDiffLine(.deletion, "    let title = \"Files\""),
            GitDiffLine(.addition, "    let title = \"Changes\""),
            GitDiffLine(.context, "}"),
        ]),
    ]))

    public static let unstagedDiff = GitDiff(oldPath: sourcePath, newPath: sourcePath, content: .text([
        GitDiffHunk(oldLines: 1..<4, newLines: 1..<5, lines: [
            GitDiffLine(.context, "struct Panel {"),
            GitDiffLine(.context, "    let title = \"Changes\""),
            GitDiffLine(.addition, "    let showsCounts = true"),
            GitDiffLine(.context, "}"),
        ]),
    ]))

    public static let git = InMemoryGitService(repositories: [
        .init(worktree: worktree, status: status, stagedDiffs: [
            sourcePath: stagedDiff,
            docsPath: GitDiff(oldPath: oldDocsPath, newPath: docsPath, content: .text([])),
        ], unstagedDiffs: [
            sourcePath: unstagedDiff,
            notesPath: GitDiff(oldPath: nil, newPath: notesPath, content: .text([
                GitDiffHunk(oldLines: 0..<0, newLines: 1..<2, lines: [GitDiffLine(.addition, "# Editor notes")]),
            ])),
        ]),
    ])

    public static func documents() -> InMemoryDocumentService {
        InMemoryDocumentService(documents: [document])
    }
}
