import Foundation
import ResonantCore
import Testing

@Suite("GitClient.Staging") struct GitClient_StagingTests {
    private let client = GitClient()

    @Test func stagesAndUnstagesEveryKindOfChange() async throws {
        let repo = try StagingRepo(committed: ["edit.txt": "one\n", "gone.txt": "bye\n"])
        defer { repo.remove() }
        try repo.write("two\n", to: "edit.txt")
        try repo.delete("gone.txt")
        try repo.write("fresh\n", to: "dir/new.txt")
        let worktree = try #require(await client.worktree(containing: repo.root))

        let unstaged = try await client.status(in: worktree).unstaged
        try await client.setStaged(unstaged, staged: true, in: worktree)
        try await client.setStaged(unstaged, staged: true, in: worktree)
        let afterStage = try await client.status(in: worktree)
        #expect(afterStage.unstaged.isEmpty)
        #expect(kinds(afterStage.staged) == ["dir/new.txt": .added, "edit.txt": .modified, "gone.txt": .deleted])

        try await client.setStaged(afterStage.staged, staged: false, in: worktree)
        let afterUnstage = try await client.status(in: worktree)
        #expect(afterUnstage.staged.isEmpty)
        #expect(kinds(afterUnstage.unstaged) == ["dir/new.txt": .untracked, "edit.txt": .modified, "gone.txt": .deleted])
    }

    @Test func stagingOneFileLeavesTheOthers() async throws {
        let repo = try StagingRepo(committed: ["a.txt": "a\n", "b.txt": "b\n"])
        defer { repo.remove() }
        try repo.write("a2\n", to: "a.txt")
        try repo.write("b2\n", to: "b.txt")
        let worktree = try #require(await client.worktree(containing: repo.root))

        let a = try #require(await client.status(in: worktree).unstaged.first { $0.path.rawValue == "a.txt" })
        try await client.setStaged([a], staged: true, in: worktree)
        let status = try await client.status(in: worktree)
        #expect(status.staged.map(\.path.rawValue) == ["a.txt"])
        #expect(status.unstaged.map(\.path.rawValue) == ["b.txt"])
    }

    @Test func unstagingARenameRestoresBothPaths() async throws {
        let repo = try StagingRepo(committed: ["old name.txt": "same\n"])
        defer { repo.remove() }
        try repo.git(["mv", "--", "old name.txt", "new name.txt"])
        let worktree = try #require(await client.worktree(containing: repo.root))

        let rename = try #require(await client.status(in: worktree).staged.first)
        #expect(rename.kind == .renamed(from: RepoPath(rawValue: "old name.txt")))
        try await client.setStaged([rename], staged: false, in: worktree)
        let status = try await client.status(in: worktree)
        #expect(status.staged.isEmpty)
        #expect(kinds(status.unstaged) == ["new name.txt": .untracked, "old name.txt": .deleted])
    }

    @Test func worksBeforeTheFirstCommitAndReportsHead() async throws {
        let repo = try StagingRepo(committed: [:])
        defer { repo.remove() }
        try repo.write("draft\n", to: "first.txt")
        var worktree = try #require(await client.worktree(containing: repo.root))
        #expect(worktree.headCommit == nil)

        let untracked = try await client.status(in: worktree).unstaged
        try await client.setStaged(untracked, staged: true, in: worktree)
        #expect(try await kinds(client.status(in: worktree).staged) == ["first.txt": .added])
        try await client.setStaged(untracked, staged: false, in: worktree)
        #expect(try await kinds(client.status(in: worktree).unstaged) == ["first.txt": .untracked])

        try repo.git(["add", "."])
        try repo.git(["-c", "core.hooksPath=/dev/null", "commit", "--no-gpg-sign", "--quiet", "-m", "First"])
        worktree = try #require(await client.worktree(containing: repo.root))
        #expect(worktree.headCommit == (try repo.output(["rev-parse", "--short", "HEAD"])))
    }

    @Test func rejectsPathsOutsideTheWorktree() async throws {
        let repo = try StagingRepo(committed: [:])
        defer { repo.remove() }
        let worktree = try #require(await client.worktree(containing: repo.root))
        let escape = RepoPath(rawValue: "../outside.txt")
        await #expect(throws: GitClient.Failure.invalidPath(escape)) {
            try await client.setStaged([GitChange(path: escape, kind: .untracked)], staged: true, in: worktree)
        }
    }

    @Test func inMemoryServiceMovesChangesBetweenSides() async throws {
        let worktree = GitFixtures.worktree
        let service = InMemoryGitService(repositories: [.init(worktree: worktree, status: GitStatus(
            staged: [GitChange(path: RepoPath(rawValue: "kept.swift"), kind: .modified)],
            unstaged: [GitChange(path: RepoPath(rawValue: "notes.md"), kind: .untracked)]
        ))])
        let notes = try await service.status(in: worktree).unstaged
        try await service.setStaged(notes, staged: true, in: worktree)
        #expect(try await kinds(service.status(in: worktree).staged) == ["kept.swift": .modified, "notes.md": .added])
        #expect(try await service.status(in: worktree).unstaged.isEmpty)
    }

    private func kinds(_ changes: [GitChange]) -> [String: GitChange.Kind] {
        Dictionary(uniqueKeysWithValues: changes.map { ($0.path.rawValue, $0.kind) })
    }
}

private struct StagingRepo {
    enum Failure: Error {
        case command(String, String)
    }

    let root: URL

    init(committed files: [String: String]) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            try git(["init", "--quiet", "--initial-branch=main"])
            try git(["config", "user.name", "Fixture User"])
            try git(["config", "user.email", "fixture@example.invalid"])
            guard !files.isEmpty else { return }
            for (path, text) in files { try write(text, to: path) }
            try git(["add", "."])
            try git(["-c", "core.hooksPath=/dev/null", "commit", "--no-gpg-sign", "--quiet", "-m", "Fixture"])
        } catch {
            remove()
            throw error
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func delete(_ path: String) throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
    }

    func git(_ args: [String]) throws {
        _ = try output(args)
    }

    func output(_ args: [String]) throws -> String {
        let process = Process()
        let out = Pipe()
        let err = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = root
        process.arguments = ["--literal-pathspecs"] + args
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let diagnostic = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure.command(args.joined(separator: " "), String(bytes: diagnostic, encoding: .utf8) ?? "")
        }
        return (String(bytes: data, encoding: .utf8) ?? "").trimmingCharacters(in: .newlines)
    }
}
