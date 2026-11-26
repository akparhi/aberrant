import Foundation
import ResonantCore
import Testing

@MainActor
struct ProjectFilesTests {
    @Test func treeListsBeforeGitStatusAndBadgesArriveBeforeLineCounts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("project-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try "a\n".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }

        let git = HeldGit(root: root)
        let files = ProjectFiles(root: root, git: git, publishCount: { _ in }, onDiskChange: {})
        defer { files.stop() }

        let rows = try await files.tree.children(of: nil).map(\.name)
        #expect(rows.contains("Sources") && rows.contains("a.txt"), "the tree lists while git status is still running")
        #expect(files.treeStatus.unstaged.isEmpty)
        #expect(isLoading(files.changes))

        git.status.continuation.yield()
        try await until("badges after git status") { files.treeStatus.unstaged.map(\.path) == [HeldGit.change.path] }
        #expect(isLoading(files.changes), "the changes list waits for line counts")

        git.lineCounts.continuation.yield()
        try await until("line counts after numstat") {
            guard case .loaded(_, let status) = files.changes else { return false }
            return status.unstaged.first?.lineCounts == HeldGit.counts
        }
    }

    private func isLoading(_ changes: ProjectFiles.Changes) -> Bool {
        if case .loading = changes { return true }
        return false
    }

    private func until(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out waiting for \(what)")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Git whose status and numstat each wait for the test to release them.
private struct HeldGit: GitService {
    static let change = GitChange(path: RepoPath(rawValue: "a.txt"), kind: .modified)
    static let counts = GitLineCounts(additions: 1, deletions: 0)

    let root: URL
    let status = AsyncStream<Void>.makeStream()
    let lineCounts = AsyncStream<Void>.makeStream()

    func worktree(containing directory: URL) async throws -> GitWorktree? {
        GitWorktree(root: root, branch: "main")
    }

    func status(in worktree: GitWorktree) async throws -> GitStatus {
        try await countingLines(changes(in: worktree), in: worktree)
    }

    func changes(in worktree: GitWorktree) async throws -> GitStatus {
        for await _ in status.stream { break }
        return GitStatus(staged: [], unstaged: [Self.change])
    }

    func countingLines(_ changes: GitStatus, in worktree: GitWorktree) async throws -> GitStatus {
        for await _ in lineCounts.stream { break }
        return GitStatus(staged: [], unstaged: changes.unstaged.map {
            GitChange(path: $0.path, kind: $0.kind, lineCounts: Self.counts)
        })
    }

    func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff? { nil }
    func setStaged(_ changes: [GitChange], staged: Bool, in worktree: GitWorktree) async throws {}
}
