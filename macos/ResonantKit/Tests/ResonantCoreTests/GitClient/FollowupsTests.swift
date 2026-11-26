import Foundation
import ResonantCore
import Testing

@Suite("GitClient.Followups") struct GitClient_FollowupsTests {
    @Test func nonUTF8PathDropsOnlyItsOwnEntry() throws {
        let head = String(repeating: "a", count: 40)
        let index = String(repeating: "b", count: 40)
        let invalid: [UInt8] = [0x62, 0x61, 0x64, 0xff]
        var output = Data()
        func record(_ text: String, path: [UInt8] = []) {
            output.append(contentsOf: Array(text.utf8) + path + [0])
        }
        record("1 .M N... 100644 100644 100644 \(head) \(index) before.swift")
        record("? ", path: invalid)
        record("1 M. N... 100644 100644 100644 \(head) \(index) ", path: invalid)
        record("2 R. N... 100644 100644 100644 \(head) \(index) R100 renamed.swift")
        record("", path: invalid)
        record("u UU N... 100644 100644 100644 100644 \(head) \(index) \(head) ", path: invalid)
        record("? after.md")

        let status = try GitStatusParser.parse(output)
        #expect(status.staged.isEmpty)
        #expect(status.unstaged == [
            GitChange(path: RepoPath(rawValue: "before.swift"), kind: .modified),
            GitChange(path: RepoPath(rawValue: "after.md"), kind: .untracked),
        ])
    }

    @Test func untrackedTextFilesReportTheirLineCount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.git(["init", "--quiet"], in: root)
        func write(_ data: Data, to name: String) throws {
            try data.write(to: root.appendingPathComponent(name))
        }
        try write(Data("one\ntwo\nthree".utf8), to: "text.txt")
        try write(Data(), to: "empty.txt")
        try write(Data("header\0payload\n".utf8), to: "binary.bin")
        try write(Data(String(repeating: "line\n", count: 400_000).utf8), to: "oversize.txt")

        let client = GitClient()
        let worktree = try #require(await client.worktree(containing: root))
        let counts = Dictionary(uniqueKeysWithValues: try await client.status(in: worktree).unstaged.map {
            ($0.path.rawValue, $0.lineCounts)
        })
        #expect(counts["text.txt"] == GitLineCounts(additions: 3, deletions: 0))
        #expect(counts["empty.txt"] == GitLineCounts(additions: 0, deletions: 0))
        #expect(counts["binary.bin"] == .some(nil))
        #expect(counts["oversize.txt"] == .some(nil))
    }

    private static func git(_ args: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}
