import Darwin
import Foundation
import AberrantCore
import Testing

/// Runs real processes, so the table is read from the kernel, not from fixtures. `/usr/bin/yes` copied to a helper's
/// path stands in for `cua-driver`: it runs with whatever argv it gets until signaled.
/// The copy is re-signed ad hoc because macOS kills a platform binary that runs from another path.
@Suite("ComputerUse.HelperProcessTable", .serialized) final class ComputerUse_HelperProcessTable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-table-\(UUID().uuidString)")
    lazy var socket = root.appendingPathComponent("cua.sock")
    var running: [Process] = []
    var helper: URL!

    init() throws {
        helper = try install("Aberrant Computer Use.app")
    }

    deinit {
        for process in running where process.isRunning { kill(process.processIdentifier, SIGKILL) }
        try? FileManager.default.removeItem(at: root)
    }

    func install(_ app: String) throws -> URL {
        let executable = root.appendingPathComponent("\(app)/Contents/MacOS/cua-driver")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/yes"), to: executable)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--sign", "-", "--force", executable.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0, "codesign failed for \(executable.path)")
        return executable
    }

    func spawn(_ executable: URL, _ arguments: [String]) throws -> pid_t {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        running.append(process)
        return process.processIdentifier
    }

    /// Waits until the spawned processes have exec'd, so the kernel reports their final argv.
    func table() async throws -> HelperProcessTable {
        try await Task.sleep(for: .milliseconds(200))
        return try HelperProcessTable.read(executable: helper)
    }

    @Test func matchesTheHelpersExecutableAndTheExactSocketArgument() async throws {
        let daemon = try spawn(helper, ["serve", "--socket", socket.path, "--no-permissions-gate"])
        let proxy = try spawn(helper, ["mcp", "--socket", socket.path])
        let request = try spawn(helper, [HelperProcessTable.requestFlag])
        // Lookalikes that must never be adopted or signaled.
        _ = try spawn(try install("cmux.app"), ["serve", "--socket", socket.path])
        _ = try spawn(URL(fileURLWithPath: "/usr/bin/yes"), ["\(helper.path) serve --socket \(socket.path)"])
        _ = try spawn(URL(fileURLWithPath: "/usr/bin/yes"), [helper.path, "serve", "--socket", socket.path])
        _ = try spawn(helper, ["serve", "--socket", socket.path + " "])
        _ = try spawn(helper, ["serve", "--socket", socket.path + ".other"])
        _ = try spawn(helper, ["mcp", "--socket", socket.path + " suffix"])

        let table = try await table()
        #expect(table.servers(socket: socket).map(\.pid) == [daemon])
        #expect(table.proxies(socket: socket).map(\.pid) == [proxy])
        #expect(table.requests().map(\.pid) == [request])
    }

    @Test func aProcessThatExitedIsNotSignaled() async throws {
        _ = try spawn(helper, ["serve", "--socket", socket.path])
        let daemon = try #require(try await table().servers(socket: socket).first)
        #expect(daemon.isAlive)
        #expect(daemon.signal(SIGKILL))
        running[0].waitUntilExit()
        #expect(!daemon.isAlive)
        #expect(!daemon.signal(SIGKILL))
    }

    /// What `install.ts` does: `ditto` writes the new build beside the old one and renames it over the path.
    @Test func aDaemonStartedBeforeAnInPlaceUpgradeRunsAnOlderBuild() async throws {
        _ = try spawn(helper, ["serve", "--socket", socket.path])
        let old = try #require(try await table().servers(socket: socket).first)
        #expect(try await table().runsInstalledBuild(old))

        let upgrade = helper.appendingPathExtension("new")
        try FileManager.default.copyItem(at: helper, to: upgrade)
        try #require(rename(upgrade.path, helper.path) == 0)
        _ = try spawn(helper, ["serve", "--socket", socket.path + ".new"])

        let upgraded = try await table()
        #expect(upgraded.servers(socket: socket) == [old])
        #expect(!upgraded.runsInstalledBuild(old))
        let new = try #require(upgraded.servers(socket: URL(fileURLWithPath: socket.path + ".new")).first)
        #expect(upgraded.runsInstalledBuild(new))
    }

    @Test func aHelperThatIsNotInstalledHasNoProcesses() throws {
        let missing = root.appendingPathComponent("Missing.app/Contents/MacOS/cua-driver")
        #expect(try HelperProcessTable.read(executable: missing).servers(socket: socket).isEmpty)
    }
}

@Suite("ComputerUse.HelperSocket") struct ComputerUse_HelperSocket {
    @Test func reportsTheListenersPid() throws {
        let path = "/tmp/helper-socket-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        defer { unlink(path) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        #expect(HelperSocket.listener(at: path, timeout: .milliseconds(100)) == nil)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try #require(bound == 0 && listen(fd, 4) == 0)
        #expect(HelperSocket.listener(at: path, timeout: .milliseconds(100)) == getpid())
    }
}
