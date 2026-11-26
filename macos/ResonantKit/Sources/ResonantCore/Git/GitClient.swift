import Foundation
import os

public struct GitClient: GitService {
    public enum Failure: Error, Equatable, Sendable {
        case invalidPath(RepoPath)
        case invalidOutput(String)
        case commandFailed(exitCode: Int32, diagnostic: String)
    }

    public init() {}

    public func worktree(containing directory: URL) async throws -> GitWorktree? {
        let result = try await run(
            ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"], in: directory
        )
        if result.exitCode == 128 && result.exited && (
            result.diagnostic.hasPrefix("fatal: not a git repository") ||
            result.diagnostic.hasPrefix("fatal: this operation must be run in a work tree")
        ) {
            return nil
        }
        let paths = try result.line().split(separator: "\n").map { URL(fileURLWithPath: String($0), isDirectory: true) }
        guard paths.count == 3 else { throw Failure.invalidOutput("git rev-parse") }
        let root = paths[0]
        let head = try await run(["symbolic-ref", "--quiet", "--short", "HEAD"], in: root)
        let originHead = try await run(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"], in: root)
        let origin = try await run(["config", "--get", "remote.origin.url"], in: root)
        let commit = try await run(["rev-parse", "--quiet", "--verify", "--short", "HEAD"], in: root)
        let prefix = "refs/remotes/origin/"
        let baseRef = try originHead.optionalLine()
        return GitWorktree(
            root: root,
            branch: try head.optionalLine(),
            baseBranch: baseRef.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil },
            remoteURL: try origin.optionalLine(),
            gitDirectory: paths[1],
            commonDirectory: paths[2],
            headCommit: try commit.optionalLine()
        )
    }

    public func status(in worktree: GitWorktree) async throws -> GitStatus {
        try await countingLines(changes(in: worktree), in: worktree)
    }

    public func changes(in worktree: GitWorktree) async throws -> GitStatus {
        try await readStatus(in: worktree.root)
    }

    public func countingLines(_ changes: GitStatus, in worktree: GitWorktree) async throws -> GitStatus {
        async let staged = counted(changes.staged, staged: true, in: worktree.root)
        async let unstaged = counted(changes.unstaged, staged: false, in: worktree.root)
        return try await GitStatus(staged: staged, unstaged: unstaged)
    }

    public func diff(for path: RepoPath, in worktree: GitWorktree, staged: Bool) async throws -> GitDiff? {
        try Self.validate(path)
        let root = worktree.root
        let flags = Self.diffFlags + ["--patch", "--src-prefix=a/", "--dst-prefix=b/"]
        let args = flags + Self.sideFlags(staged: staged) + ["--"]
        let diffs = try await patch(args + [path.rawValue], in: root)
        let match = diffs.first { $0.newPath == path || $0.oldPath == path }
        if staged, let match, match.oldPath == nil {
            let changes = try await readStatus(in: root).staged
            if let change = changes.first(where: { $0.path == path }), case let .renamed(source) = change.kind {
                return try await patch(args + [source.rawValue, path.rawValue], in: root).first { $0.newPath == path }
            }
        }
        if !staged, match == nil {
            let changes = try await readStatus(in: root).unstaged
            if changes.contains(where: { $0.path == path && $0.kind == .untracked }) {
                return try await patch(flags + ["--no-index", "--", "/dev/null", path.rawValue], in: root).first
            }
        }
        return match
    }

    public func setStaged(_ changes: [GitChange], staged: Bool, in worktree: GitWorktree) async throws {
        let paths = changes.flatMap(\.indexPaths)
        guard !paths.isEmpty else { return }
        for path in paths { try Self.validate(path) }
        // yagni: paths ride on argv (1 MB on macOS); pass them on stdin if a list ever outgrows it.
        // update-index, unlike add, accepts a deletion that is already staged, so a repeat is a no-op.
        let command = staged ? ["update-index", "--add", "--remove"] : ["reset", "--quiet"]
        _ = try await run(command + ["--"] + paths.map(\.rawValue), in: worktree.root).output()
    }

    private static func validate(_ path: RepoPath) throws {
        let components = path.rawValue.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.rawValue.utf8.contains(0), !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw Failure.invalidPath(path)
        }
    }

    private static let diffFlags = [
        "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-relative", "--submodule=short", "--find-renames",
    ]

    private static func sideFlags(staged: Bool) -> [String] {
        // Compare conflicts against our index stage so Git emits an ordinary two-way patch.
        staged ? ["--cached", "--diff-filter=u"] : ["--ours", "--diff-filter=u"]
    }

    private func readStatus(in root: URL) async throws -> GitStatus {
        let result = try await run(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--renames"], in: root)
        return try GitStatusParser.parse(result.output())
    }

    private func patch(_ args: [String], in root: URL) async throws -> [GitDiff] {
        let result = try await run(args, in: root)
        let data = try result.output(expecting: args.contains("--no-index") ? [0, 1] : [0])
        guard let text = String(bytes: data, encoding: .utf8) else {
            throw Failure.invalidOutput("git diff did not emit UTF-8")
        }
        return try UnifiedDiffParser.parse(text)
    }

    private func counted(_ changes: [GitChange], staged: Bool, in root: URL) async throws -> [GitChange] {
        var counts: [RepoPath: GitLineCounts] = [:]
        if changes.contains(where: { $0.kind != .untracked }) {
            let args = Self.diffFlags + ["--numstat", "-z"] + Self.sideFlags(staged: staged)
            counts = try Self.lineCounts(try await run(args, in: root).output())
        }
        return try changes.map { change in
            var lineCounts = counts[change.path]
            if change.kind == .untracked {
                try Task.checkCancellation()
                lineCounts = Self.untrackedLineCounts(at: root.appendingPathComponent(change.path.rawValue))
            }
            return GitChange(path: change.path, kind: change.kind, lineCounts: lineCounts)
        }
    }

    // yagni: a fixed cap. Make it a parameter if the changes list ever needs bigger files counted.
    private static let untrackedLineCountByteLimit = 1_048_576

    /// Lines an untracked regular file would add, or nil for a binary, oversize or unreadable file.
    private static func untrackedLineCounts(at url: URL) -> GitLineCounts? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: untrackedLineCountByteLimit + 1) ?? Data(),
              data.count <= untrackedLineCountByteLimit,
              // Git's own binary test is a NUL byte in the first 8000 bytes.
              !data.prefix(8000).contains(0) else { return nil }
        let newlines = data.count { $0 == 10 }
        let unterminated = data.last.map { $0 == 10 ? 0 : 1 } ?? 0
        return GitLineCounts(additions: newlines + unterminated, deletions: 0)
    }

    private static func lineCounts(_ data: Data) throws -> [RepoPath: GitLineCounts] {
        var records = data.split(separator: 0, omittingEmptySubsequences: false)[...]
        let invalid = Failure.invalidOutput("git diff --numstat")
        guard records.popLast()?.isEmpty == true else { throw invalid }
        var counts: [RepoPath: GitLineCounts] = [:]
        while let record = records.popFirst() {
            let fields = record.split(separator: 9, maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw invalid }
            var path = fields[2]
            if path.isEmpty {
                // A rename puts both paths in separate NUL-delimited records.
                guard let source = records.popFirst(), !source.isEmpty,
                      let destination = records.popFirst(), !destination.isEmpty else { throw invalid }
                path = destination
            }
            guard let added = String(bytes: fields[0], encoding: .utf8),
                  let deleted = String(bytes: fields[1], encoding: .utf8) else { throw invalid }
            if added == "-" && deleted == "-" { continue }
            guard let additions = Int(added), let deletions = Int(deleted),
                  let name = String(bytes: path, encoding: .utf8) else { throw invalid }
            counts[RepoPath(rawValue: name)] = GitLineCounts(additions: additions, deletions: deletions)
        }
        return counts
    }

    private func run(_ args: [String], in directory: URL) async throws -> CommandResult {
        try Task.checkCancellation()
        let command = GitCommand()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try command.run(args, in: directory) })
                }
            }
        } onCancel: {
            command.cancel()
        }
        try Task.checkCancellation()
        return result
    }
}

private struct CommandResult: Sendable {
    let exitCode: Int32
    let exited: Bool
    let stdout: Data
    let diagnostic: String

    func output(expecting codes: [Int32] = [0]) throws -> Data {
        guard exited, codes.contains(exitCode) else {
            throw GitClient.Failure.commandFailed(exitCode: exitCode, diagnostic: diagnostic)
        }
        return stdout
    }

    func line() throws -> String {
        let data = try output()
        guard data.last == 10, let value = String(bytes: data.dropLast(), encoding: .utf8), !value.isEmpty else {
            throw GitClient.Failure.invalidOutput("expected a Git output line")
        }
        return value
    }

    func optionalLine() throws -> String? {
        if exited, exitCode == 1 { return nil }
        return try line()
    }
}

private final class GitCommand: Sendable {
    private enum Phase {
        case ready, running(Process), cancelled, finished
    }

    private let phase = OSAllocatedUnfairLock(initialState: Phase.ready)

    func run(_ args: [String], in directory: URL) throws -> CommandResult {
        let manager = FileManager.default
        let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: temp) }

        // File-backed output lets a cancelled call finish even if a Git helper inherited the descriptors.
        let stdout = temp.appendingPathComponent("stdout")
        let stderr = temp.appendingPathComponent("stderr")
        let out = try Self.writableFile(at: stdout)
        defer { try? out.close() }
        let err = try Self.writableFile(at: stderr)
        defer { try? err.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = directory
        process.arguments = ["--no-pager", "--literal-pathspecs", "-c", "diff.suppressBlankEmpty=false"] + args
        process.environment = Self.environment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err

        try phase.withLock {
            guard case .ready = $0 else { throw CancellationError() }
            try process.run()
            $0 = .running(process)
        }
        process.waitUntilExit()
        try phase.withLock {
            guard case .running = $0 else { throw CancellationError() }
            $0 = .finished
        }
        let diagnostic = try String(bytes: Data(contentsOf: stderr), encoding: .utf8)
        return CommandResult(
            exitCode: process.terminationStatus,
            exited: process.terminationReason == .exit,
            stdout: try Data(contentsOf: stdout),
            diagnostic: diagnostic ?? "Non-UTF-8 Git error"
        )
    }

    func cancel() {
        phase.withLock {
            switch $0 {
            case .ready:
                $0 = .cancelled
            case let .running(process):
                process.terminate()
                $0 = .cancelled
            case .cancelled, .finished:
                break
            }
        }
    }

    private static func writableFile(at url: URL) throws -> FileHandle {
        try Data().write(to: url)
        return try FileHandle(forWritingTo: url)
    }

    private static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_NAMESPACE"] {
            environment.removeValue(forKey: key)
        }
        environment["LC_ALL"] = "C"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        return environment
    }
}
