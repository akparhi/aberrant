import Foundation
import os

public protocol GitService: Sendable {
    func worktree(containing directory: URL) async throws -> GitWorktree?
    func status(in worktree: GitWorktree) async throws -> GitStatus

    /// `status` without line counts, which `countingLines` adds. Lets a caller show the changes before counting them.
    func changes(in worktree: GitWorktree) async throws -> GitStatus
    func countingLines(_ changes: GitStatus, in worktree: GitWorktree) async throws -> GitStatus

    /// The path is relative to the worktree root. Returns nil if that side has no diff for the path.
    func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff?

    /// Stages the changes' working-tree state, or resets their index entries to HEAD's when `staged` is false.
    /// Running it twice leaves the same index.
    func setStaged(_ changes: [GitChange], staged: Bool, in worktree: GitWorktree) async throws
}

extension GitService {
    public func changes(in worktree: GitWorktree) async throws -> GitStatus {
        try await status(in: worktree)
    }

    public func countingLines(_ changes: GitStatus, in worktree: GitWorktree) async throws -> GitStatus {
        changes
    }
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

    private let repositories: OSAllocatedUnfairLock<[String: Repository]>

    public init(repositories: [Repository] = []) {
        self.repositories = OSAllocatedUnfairLock(initialState: Dictionary(uniqueKeysWithValues: repositories.map {
            ($0.worktree.root.standardizedFileURL.path, $0)
        }))
    }

    public func worktree(containing directory: URL) async throws -> GitWorktree? {
        let repositories = repositories.withLock { $0 }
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

    /// Moves each change, and its diff, to the other side, as `git add` and `git reset` would.
    public func setStaged(_ changes: [GitChange], staged: Bool, in worktree: GitWorktree) async throws {
        let key = worktree.root.standardizedFileURL.path
        try repositories.withLock { repositories in
            guard let old = repositories[key] else { throw Failure.unknownWorktree(worktree.root) }
            let paths = Set(changes.map(\.path))
            let moved = (staged ? old.status.unstaged : old.status.staged).filter { paths.contains($0.path) }.map {
                switch ($0.kind, staged) {
                case (.untracked, true): GitChange(path: $0.path, kind: .added, lineCounts: $0.lineCounts)
                case (.added, false): GitChange(path: $0.path, kind: .untracked, lineCounts: $0.lineCounts)
                default: $0
                }
            }
            let movedPaths = Set(moved.map(\.path))
            var from = staged ? old.status.unstaged : old.status.staged
            var to = staged ? old.status.staged : old.status.unstaged
            from.removeAll { movedPaths.contains($0.path) }
            to = to.filter { !movedPaths.contains($0.path) } + moved
            var fromDiffs = staged ? old.unstagedDiffs : old.stagedDiffs
            var toDiffs = staged ? old.stagedDiffs : old.unstagedDiffs
            for path in movedPaths { toDiffs[path] = fromDiffs.removeValue(forKey: path) ?? toDiffs[path] }
            repositories[key] = Repository(
                worktree: old.worktree,
                status: staged ? GitStatus(staged: to, unstaged: from) : GitStatus(staged: from, unstaged: to),
                stagedDiffs: staged ? toDiffs : fromDiffs,
                unstagedDiffs: staged ? fromDiffs : toDiffs
            )
        }
    }

    private func repository(for worktree: GitWorktree) throws -> Repository {
        guard let repository = repositories.withLock({ $0[worktree.root.standardizedFileURL.path] }) else {
            throw Failure.unknownWorktree(worktree.root)
        }
        return repository
    }
}
