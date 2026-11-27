import Foundation
@testable import AberrantUI
import Testing

struct AgentProbeTests {
    private let dir = FileManager.default.temporaryDirectory.appending(path: "agent-probe-\(UUID().uuidString)")

    /// A plain `sh` with only the temp directory and the system on PATH, so the user's shell setup is never read.
    private var shell: AgentProbe.Shell {
        AgentProbe.Shell(path: "/bin/sh", flags: ["-c"], environment: ["PATH": "\(dir.path):/usr/bin:/bin"])
    }

    private func script(_ name: String, _ body: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: name)
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    @Test func resolvesACommandNameOnThePathAndReadsItsVersion() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try script("fake-agent", "echo 'fake-agent 1.2.3'")
        let result = await AgentProbe.check(binary: "fake-agent", command: "codex", shell: shell)
        #expect(result.found)
        #expect(result.version == "1.2.3")
        #expect(result.path.hasSuffix("/fake-agent"))
    }

    @Test func blankBinaryResolvesTheDefaultCommand() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try script("fake-codex", "echo 0.9.1")
        let result = await AgentProbe.check(binary: "", command: "fake-codex", shell: shell)
        #expect(result.version == "0.9.1")
    }

    @Test func reportsAMissingCommandAsNotOnPath() async {
        let result = await AgentProbe.check(binary: "no-such-agent", command: "codex", shell: shell)
        #expect(!result.found)
        #expect(result.error.contains("no-such-agent is not on your PATH"))
    }

    @Test func reportsTheExitCodeAndStderrInsteadOfATimeout() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try script("broken-agent", "echo 'env: node: No such file or directory' >&2\nexit 127")
        let result = await AgentProbe.check(binary: dir.appending(path: "broken-agent").path, command: "codex", shell: shell)
        #expect(!result.found)
        #expect(result.error.hasSuffix("--version exited with code 127: env: node: No such file or directory"))
    }
}
