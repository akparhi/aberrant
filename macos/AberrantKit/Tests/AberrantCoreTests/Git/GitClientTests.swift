import Darwin
import Foundation
import AberrantCore
import Testing

struct GitClientTests {
    private let client: any GitService = GitClient()

    @Test func discoversLinkedWorktreeAndReadsBothSidesOfChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = "nested/a [draft].txt"
        let path = RepoPath(rawValue: file)
        try fixture.write("index\n", to: file)
        try fixture.git(["add", "--", file], in: fixture.linked)
        try fixture.write("worktree\n", to: file)
        try fixture.write("new\n", to: "nested/untracked.txt")
        try fixture.git(["config", "diff.noprefix", "true"])
        try fixture.git(["remote", "add", "origin", "https://example.invalid/project.git"])
        try fixture.git(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"])

        let nested = fixture.linked.appendingPathComponent("nested", isDirectory: true)
        let worktree = try #require(await client.worktree(containing: nested))
        #expect(worktree.root.resolvingSymlinksInPath() == fixture.linked.resolvingSymlinksInPath())
        #expect(worktree.branch == "linked-branch")
        #expect(worktree.baseBranch == "main")
        #expect(worktree.remoteURL == "https://example.invalid/project.git")
        let common = fixture.main.appendingPathComponent(".git", isDirectory: true).resolvingSymlinksInPath()
        #expect(worktree.commonDirectory?.resolvingSymlinksInPath() == common)
        #expect(worktree.gitDirectory?.deletingLastPathComponent().resolvingSymlinksInPath()
            == common.appendingPathComponent("worktrees", isDirectory: true))
        #expect(try await client.worktree(containing: fixture.directory) == nil)

        let status = try await client.status(in: worktree)
        let modified = GitChange(path: path, kind: .modified, lineCounts: GitLineCounts(additions: 1, deletions: 1))
        let untracked = RepoPath(rawValue: "nested/untracked.txt")
        #expect(status.staged == [modified])
        #expect(status.unstaged == [
            modified, GitChange(path: untracked, kind: .untracked, lineCounts: GitLineCounts(additions: 1, deletions: 0)),
        ])
        #expect(try await additions(for: path, in: worktree, staged: true) == ["index"])
        #expect(try await additions(for: path, in: worktree, staged: false) == ["worktree"])
        #expect(try await additions(for: untracked, in: worktree, staged: false) == ["new"])
        #expect(try await client.diff(for: untracked, in: worktree, staged: true) == nil)
    }

    @Test func stagedRenameKeepsBothPaths() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = RepoPath(rawValue: "nested/a [draft].txt")
        let destination = RepoPath(rawValue: "nested/renamed\tfile.txt")
        try fixture.git(["mv", "--", source.rawValue, destination.rawValue], in: fixture.linked)

        let worktree = try #require(await client.worktree(containing: fixture.linked))
        let status = try await client.status(in: worktree)
        #expect(status.staged == [GitChange(
            path: destination, kind: .renamed(from: source), lineCounts: GitLineCounts(additions: 0, deletions: 0)
        )])
        let diff = try #require(await client.diff(for: destination, in: worktree, staged: true))
        #expect(diff.oldPath == source)
        #expect(diff.newPath == destination)
        #expect(diff.content == .text([]))
    }

    @Test func cancellationStopsRunningGit() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let worktree = try #require(await client.worktree(containing: fixture.linked))
        let hook = fixture.directory.appendingPathComponent("fsmonitor")
        let fifo = hook.appendingPathExtension("fifo")
        let marker = hook.appendingPathExtension("pid")
        try """
        #!/bin/sh
        test ! -e "$0.pid" || exit 1
        exec 3< "$0.fifo"
        printf '%s\\n' "$PPID" > "$0.pid"
        exec /bin/cat <&3
        """.write(to: hook, atomically: true, encoding: .utf8)
        try #require(chmod(hook.path, 0o700) == 0)
        try #require(mkfifo(fifo.path, 0o600) == 0)
        let hold = open(fifo.path, O_RDWR | O_CLOEXEC)
        try #require(hold >= 0)
        let writer = FileHandle(fileDescriptor: hold, closeOnDealloc: true)
        defer { try? writer.close() }
        try fixture.git(["config", "core.fsmonitor", hook.path])

        let call = Task { try await client.status(in: worktree) }
        defer { call.cancel() }
        let pid = try await runningPID(at: marker)
        #expect(kill(pid, 0) == 0)
        let release = Task {
            try await Task.sleep(for: .seconds(5))
            try writer.close()
        }
        call.cancel()
        await #expect(throws: CancellationError.self) { try await call.value }
        release.cancel()
        await #expect(throws: CancellationError.self) { try await release.value }
        let probe = kill(pid, 0)
        let probeError = errno
        #expect(probe == -1 && probeError == ESRCH)
    }

    private func runningPID(at url: URL) async throws -> pid_t {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if let line = try? String(contentsOf: url, encoding: .utf8), line.hasSuffix("\n"),
               let pid = pid_t(line.dropLast()), pid > 1 {
                return pid
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Fixture.Failure.missingHookPID
    }

    private func additions(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> [String] {
        let diff = try #require(await client.diff(for: path, in: worktree, staged: staged))
        guard case let .text(hunks) = diff.content else { throw Fixture.Failure.expectedTextDiff }
        return hunks.flatMap(\.lines).filter { $0.kind == .addition }.map(\.text)
    }

    private struct Fixture {
        enum Failure: Error {
            case command(String, String)
            case expectedTextDiff
            case missingHookPID
        }

        let directory: URL
        let main: URL
        let linked: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            main = directory.appendingPathComponent("main", isDirectory: true)
            linked = directory.appendingPathComponent("linked worktree", isDirectory: true)
            do {
                let nested = main.appendingPathComponent("nested", isDirectory: true)
                try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
                try git(["init", "--initial-branch=main"])
                try git(["config", "user.name", "Fixture User"])
                try git(["config", "user.email", "fixture@example.invalid"])
                try "base\n".write(to: nested.appendingPathComponent("a [draft].txt"), atomically: true, encoding: .utf8)
                try git(["add", "."])
                try git(["-c", "core.hooksPath=/dev/null", "commit", "--no-gpg-sign", "-m", "Fixture"])
                try git(["worktree", "add", "-b", "linked-branch", linked.path])
            } catch {
                remove()
                throw error
            }
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }

        func write(_ text: String, to path: String) throws {
            try text.write(to: linked.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }

        func git(_ args: [String], in root: URL? = nil) throws {
            let process = Process()
            let diagnostic = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.currentDirectoryURL = root ?? main
            process.arguments = ["--literal-pathspecs"] + args
            process.standardOutput = FileHandle.nullDevice
            process.standardError = diagnostic
            try process.run()
            let output = diagnostic.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(bytes: output, encoding: .utf8) ?? "Non-UTF-8 Git error"
                throw Failure.command(args.joined(separator: " "), message)
            }
        }
    }
}
