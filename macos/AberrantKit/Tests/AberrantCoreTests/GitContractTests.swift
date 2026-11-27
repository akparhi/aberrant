import Foundation
import AberrantCore
import Testing

@Suite("Contracts.Git") struct Contracts_Git {
    @Test func worktreeResolutionChoosesNearestRoot() async throws {
        let outer = GitFixtures.worktree
        let nestedRoot = outer.root.appendingPathComponent("vendor/editor", isDirectory: true)
        let nested = GitWorktree(root: nestedRoot, branch: nil)
        let clean = GitStatus(staged: [], unstaged: [])
        let service: any GitService = InMemoryGitService(repositories: [
            .init(worktree: outer, status: clean),
            .init(worktree: nested, status: clean),
        ])

        #expect(try await service.worktree(containing: nestedRoot.appendingPathComponent("Sources")) == nested)
        #expect(try await service.worktree(containing: outer.root.appendingPathComponent("Sources")) == outer)
        #expect(try await service.worktree(containing: URL(fileURLWithPath: "/workspace/aberrant-other")) == nil)
    }

    @Test func stagedAndUnstagedChangesStaySeparate() async throws {
        let service: any GitService = GitFixtures.git
        let worktree = GitFixtures.worktree
        let path = GitFixtures.sourcePath
        let status = try await service.status(in: worktree)
        #expect(status.staged.first { $0.path == path }?.lineCounts == GitLineCounts(additions: 1, deletions: 1))
        #expect(status.unstaged.first { $0.path == path }?.lineCounts == GitLineCounts(additions: 1, deletions: 0))

        let staged = try #require(await service.diff(for: path, in: worktree, staged: true))
        let unstaged = try #require(await service.diff(for: path, in: worktree, staged: false))
        guard case .text(let stagedHunks) = staged.content, case .text(let unstagedHunks) = unstaged.content else {
            Issue.record("Expected text diffs for Panel.swift")
            return
        }
        #expect(stagedHunks.flatMap(\.lines).filter { $0.kind == .deletion }.map(\.text) == ["    let title = \"Files\""])
        #expect(unstagedHunks.flatMap(\.lines).filter { $0.kind == .addition }.map(\.text) == ["    let showsCounts = true"])
        #expect(try await service.diff(for: RepoPath(rawValue: "docs/files.md"), in: worktree, staged: false) == nil)
    }

    @Test func staleSavePreservesNewerText() async throws {
        let service: any DocumentService = GitFixtures.documents()
        let url = GitFixtures.document.url
        let original = try await service.load(url)
        let saved = try await service.save("// new disk text\n", to: url, expectedVersion: original.version)
        #expect(saved.version != original.version)
        #expect(try await service.load(url).text == "// new disk text\n")

        await #expect(throws: DocumentError.conflict(current: saved)) {
            try await service.save("// stale draft\n", to: url, expectedVersion: original.version)
        }
        #expect(try await service.load(url) == saved)
    }
}
