import Foundation

public protocol GitService: Sendable {
    func worktree(containing directory: URL) async throws -> GitWorktree?
    func status(in worktree: GitWorktree) async throws -> GitStatus

    /// The path is relative to the worktree root. Returns nil if that side has no diff for the path.
    func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff?
}

public struct InMemoryGitService: GitService {
    public struct Repository: Sendable {
        public let worktree: GitWorktree
        public let status: GitStatus
        public let stagedDiffs: [RepoPath: GitDiff]
        public let unstagedDiffs: [RepoPath: GitDiff]

        public init(
            worktree: GitWorktree,
            status: GitStatus,
            stagedDiffs: [RepoPath: GitDiff] = [:],
            unstagedDiffs: [RepoPath: GitDiff] = [:]
        ) {
            self.worktree = worktree
            self.status = status
            self.stagedDiffs = stagedDiffs
            self.unstagedDiffs = unstagedDiffs
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case unknownWorktree(URL)
    }

    private let repositories: [String: Repository]

    public init(repositories: [Repository] = []) {
        self.repositories = Dictionary(uniqueKeysWithValues: repositories.map {
            ($0.worktree.root.standardizedFileURL.path, $0)
        })
    }

    public func worktree(containing directory: URL) async throws -> GitWorktree? {
        var candidate = directory.standardizedFileURL
        while true {
            if let repository = repositories[candidate.path] {
                return repository.worktree
            }
            if candidate.path == "/" { return nil }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { return nil }
            candidate = parent
        }
    }

    public func status(in worktree: GitWorktree) async throws -> GitStatus {
        try repository(for: worktree).status
    }

    public func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff? {
        let repository = try repository(for: worktree)
        return staged ? repository.stagedDiffs[path] : repository.unstagedDiffs[path]
    }

    private func repository(for worktree: GitWorktree) throws -> Repository {
        guard let repository = repositories[worktree.root.standardizedFileURL.path] else {
            throw Failure.unknownWorktree(worktree.root)
        }
        return repository
    }
}
