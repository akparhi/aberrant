import Foundation
import AberrantCore
import Testing

@MainActor
struct StagingFeedbackTests {
    private let root = GitFixtures.worktree.root
    private let change = GitChange(path: RepoPath(rawValue: "notes.md"), kind: .untracked)

    @Test func failingGitCallSurfacesMessageAndNextSuccessClearsIt() async {
        let feedback = StagingFeedback()
        await feedback.setStaged([change], staged: true, using: FailingGit(), containing: root)
        #expect(feedback.message == "Couldn’t stage changes")
        await feedback.setStaged([change], staged: false, using: FailingGit(), containing: root)
        #expect(feedback.message == "Couldn’t unstage changes")

        let working = InMemoryGitService(repositories: [.init(
            worktree: GitFixtures.worktree, status: GitStatus(staged: [], unstaged: [change])
        )])
        await feedback.setStaged([change], staged: true, using: working, containing: root)
        #expect(feedback.message == nil)
    }
}

private struct FailingGit: GitService {
    struct Boom: Error {}
    func worktree(containing directory: URL) async throws -> GitWorktree? { GitFixtures.worktree }
    func status(in worktree: GitWorktree) async throws -> GitStatus { throw Boom() }
    func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff? { throw Boom() }
    func setStaged(_ changes: [GitChange], staged: Bool, in worktree: GitWorktree) async throws { throw Boom() }
}
