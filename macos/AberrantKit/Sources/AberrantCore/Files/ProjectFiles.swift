import Combine
import Foundation

/// One project's file tree and git status, refreshed whenever its files or its git index, HEAD or refs change.
/// The tree lists from disk and never waits for git. Each refresh publishes the tree's badges as soon as git status
/// exits, and the line-counted `changes` after `git diff --numstat`.
@MainActor
public final class ProjectFiles: ObservableObject {
    public enum Changes {
        case loading
        case notRepository
        case loaded(GitWorktree, GitStatus)
        case failed
    }

    public let root: URL
    public let staging = StagingFeedback()
    public let tree: FileTreeModel
    @Published public private(set) var changes = Changes.loading
    /// The status in `changes` with paths relative to the project and no line counts, for the tree's badges.
    @Published public private(set) var treeStatus = GitStatus(staged: [], unstaged: [])
    private let git: any GitService
    private let publishCount: (Int?) -> Void
    private var watch: Task<Void, Never>?

    public init(
        root: URL, git: any GitService, publishCount: @escaping (Int?) -> Void, onDiskChange: @escaping () -> Void
    ) {
        self.root = root
        self.git = git
        self.publishCount = publishCount
        let tree = FileTreeModel(root: root)
        self.tree = tree
        watch = Task { [weak self] in
            // Watching starts before the first status read, so a change during that read still arrives.
            let gitPaths = await Self.gitPaths(containing: root, git: git)
            let events = (try? FileWatcher.changes(in: [root] + gitPaths.watched, excluding: gitPaths.excluded))
                ?? (try? FileWatcher.changes(in: [root]))
            await self?.refresh()
            guard let events else { return }
            for await change in events {
                onDiskChange()
                await tree.diskChanged(change)
                await self?.refresh()
            }
        }
    }

    public func stop() {
        watch?.cancel()
    }

    /// Updates the index, then reads the status again rather than waiting for the watcher to see the index change.
    public func setStaged(_ changes: [GitChange], staged: Bool) {
        Task { [weak self, git, root, staging] in
            await staging.setStaged(changes, staged: staged, using: git, containing: root)
            await self?.refresh()
        }
    }

    private func refresh() async {
        do {
            guard let worktree = try await git.worktree(containing: root) else {
                treeStatus = GitStatus(staged: [], unstaged: [])
                changes = .notRepository
                return publishCount(nil)
            }
            let uncounted = try await git.changes(in: worktree)
            guard !Task.isCancelled else { return }
            treeStatus = projectRelative(uncounted, worktree: worktree)
            publishCount(Set((uncounted.staged + uncounted.unstaged).map(\.path)).count)
            let status = try await git.countingLines(uncounted, in: worktree)
            guard !Task.isCancelled else { return }
            changes = .loaded(worktree, status)
        } catch {
            guard !Task.isCancelled else { return }
            treeStatus = GitStatus(staged: [], unstaged: [])
            changes = .failed
            publishCount(nil)
        }
    }
}

extension ProjectFiles {
    /// Where staging, commits and checkouts land. A linked worktree keeps its index and HEAD outside the project, and
    /// a project below the repository root has none of git's files inside it. Objects never change the status, and
    /// fetches and gc write many.
    fileprivate static func gitPaths(
        containing root: URL, git: any GitService
    ) async -> (watched: [URL], excluded: [URL]) {
        guard let worktree = try? await git.worktree(containing: root) else { return ([], []) }
        let common = worktree.commonDirectory
        return ([worktree.gitDirectory, common?.appendingPathComponent("refs", isDirectory: true),
                 common?.appendingPathComponent("packed-refs", isDirectory: false)].compactMap { $0 },
                [common?.appendingPathComponent("objects", isDirectory: true)].compactMap { $0 })
    }

    /// Git paths are relative to the worktree, and the tree's to the project, which can sit below the worktree root.
    fileprivate func projectRelative(_ status: GitStatus, worktree: GitWorktree) -> GitStatus {
        guard let base = realPath(worktree.root), let project = realPath(root), project.hasPrefix(base + "/") else {
            return status
        }
        let prefix = String(project.dropFirst(base.count + 1)) + "/"
        func rebase(_ changes: [GitChange]) -> [GitChange] {
            changes.compactMap { change in
                guard change.path.rawValue.hasPrefix(prefix) else { return nil }
                let path = RepoPath(rawValue: String(change.path.rawValue.dropFirst(prefix.count)))
                return GitChange(path: path, kind: change.kind, lineCounts: change.lineCounts)
            }
        }
        return GitStatus(staged: rebase(status.staged), unstaged: rebase(status.unstaged))
    }

    /// `realpath` rather than `resolvingSymlinksInPath`, which drops `/private` and would not match git's paths.
    private func realPath(_ url: URL) -> String? {
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
