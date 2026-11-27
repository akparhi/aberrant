import Foundation
import AberrantCore
import os
import Testing

struct BranchLinkSyncTests {
    private let tab = TabID(rawValue: UUID())

    @Test func enteringWorktreeAndSwitchingHeadReplacesBranchLinks() async throws {
        let fixture = try WorktreeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let clock = OSAllocatedUnfairLock(initialState: ContinuousClock().now)
        let service = FakePullRequestService(fixtures: [PullRequestFixtures.open, PullRequestFixtures.draft])
        let sync = BranchLinkSync(git: GitClient(), pullRequests: service, now: { clock.withLock { $0 } })

        try await expectLinks([], from: sync, in: fixture.root)
        try await expectLinks([42], from: sync, in: fixture.nested)
        try fixture.git(["switch", "-c", "sidebar/compact-status"], in: fixture.linked)
        try await expectLinks([], from: sync, in: fixture.nested)
        clock.withLock { $0 += .seconds(30) }
        try await expectLinks([43], from: sync, in: fixture.nested)
        try fixture.git(["switch", "--detach"], in: fixture.linked)
        try await expectLinks([], from: sync, in: fixture.nested)
    }

    @Test func enterpriseOriginRequiresAnAllowedHost() async throws {
        let host = "github.example"
        let root = URL(fileURLWithPath: "/fixture")
        let worktree = GitWorktree(root: root, branch: "fix", remoteURL: "https://github.com@\(host)/example/terminal-lab.git")
        let git = InMemoryGitService(repositories: [.init(worktree: worktree, status: GitStatus(staged: [], unstaged: []))])
        let request = PullRequest(
            summary: PullRequestSummary(
                ref: PullRequestRef(host: host, repo: "example/terminal-lab", number: 1),
                title: "Fix terminal resize", state: .open, headBranch: "fix", baseBranch: "main", author: nil
            ),
            body: "", headSHA: "abc", changes: PullRequestChanges(additions: 1, deletions: 0, fileCount: 1),
            checks: [], mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: false)
        )
        let service = FakePullRequestService(fixtures: [.init(pullRequest: request)])
        try await expectLinks([], from: BranchLinkSync(git: git, pullRequests: service), in: root)
        let sync = BranchLinkSync(git: git, pullRequests: service, allowedHosts: [host])
        try await expectLinks([1], from: sync, in: root, host: host)
    }

    private func expectLinks(
        _ numbers: [Int], from sync: BranchLinkSync, in directory: URL, host: String = "github.com"
    ) async throws {
        let command = try await sync.refresh(tab: tab, directory: directory)
        guard case .syncBranchLinks(let target, let links) = command else {
            Issue.record("Expected a branch link replacement")
            return
        }
        #expect(target == tab)
        #expect(links == numbers.map { number in
            PullRequestLink(
                ref: PullRequestRef(host: host, repo: "example/terminal-lab", number: number),
                url: URL(string: "https://\(host)/example/terminal-lab/pull/\(number)")!, source: .branch
            )
        })
    }

    private struct WorktreeFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var main: URL { root.appendingPathComponent("main", isDirectory: true) }
        var linked: URL { root.appendingPathComponent("linked worktree", isDirectory: true) }
        var nested: URL { linked.appendingPathComponent("nested", isDirectory: true) }

        init() throws {
            do {
                try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
                try git(["init", "--initial-branch=main"], in: main)
                try git([
                    "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "commit", "--allow-empty", "--no-gpg-sign", "-m", "Fixture",
                ], in: main)
                try git(["remote", "add", "origin", "git@github.com:example/terminal-lab.git"], in: main)
                try git(["worktree", "add", "-b", "notes/preserve-cursor", linked.path], in: main)
                try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            } catch {
                try? FileManager.default.removeItem(at: root)
                throw error
            }
        }

        func git(_ arguments: [String], in directory: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.currentDirectoryURL = directory
            process.arguments = ["-c", "core.hooksPath=/dev/null"] + arguments
            process.standardOutput = FileHandle.nullDevice
            let diagnostic = Pipe()
            process.standardError = diagnostic
            try process.run()
            let output = diagnostic.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let message = String(bytes: output, encoding: .utf8) ?? "Non-UTF-8 Git error"
            try #require(process.terminationStatus == 0, "\(message)")
        }
    }
}
