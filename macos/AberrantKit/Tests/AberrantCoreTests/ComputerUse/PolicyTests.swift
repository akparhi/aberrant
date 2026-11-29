import Foundation
import AberrantCore
import Testing

@Suite("ComputerUse.Policy") struct ComputerUse_Policy {
    @Test func startsOnFirstClientAndStopsOnceAfterLastClientLeaves() {
        var policy = HelperLifecyclePolicy()
        let first = UUID()
        let second = UUID()
        let now = ContinuousClock.now
        #expect(policy.stopIfIdle(at: now) == nil)
        #expect(policy.connect(first) == .start)
        #expect(policy.connect(first) == nil)
        #expect(policy.connect(second) == nil)
        policy.disconnect(first, at: now)
        #expect(policy.idleDeadline == nil)
        #expect(policy.stopIfIdle(at: now.advanced(by: .seconds(60))) == nil)

        let lastDisconnect = now.advanced(by: .seconds(61))
        policy.disconnect(second, at: lastDisconnect)
        let deadline = lastDisconnect.advanced(by: .seconds(60))
        #expect(policy.idleDeadline == deadline)
        policy.disconnect(second, at: deadline)
        #expect(policy.stopIfIdle(at: deadline.advanced(by: .milliseconds(-1))) == nil)
        #expect(policy.stopIfIdle(at: deadline) == .stop)
        #expect(policy.stopIfIdle(at: deadline) == nil)
        #expect(policy.connect(first) == .start)
    }

    @Test func reconnectCancelsPendingShutdown() {
        var policy = HelperLifecyclePolicy()
        let client = UUID()
        let now = ContinuousClock.now
        #expect(policy.connect(client) == .start)
        policy.disconnect(client, at: now)

        let reconnect = now.advanced(by: .seconds(30))
        #expect(policy.connect(client) == nil)
        #expect(policy.idleDeadline == nil)
        policy.disconnect(client, at: reconnect)
        #expect(policy.stopIfIdle(at: now.advanced(by: .seconds(60))) == nil)
        #expect(policy.stopIfIdle(at: reconnect.advanced(by: .seconds(60))) == .stop)
    }

    @Test func usesPerUserSocketAndInstalledHelperPaths() {
        let paths = CuaPaths(temporaryDirectory: URL(fileURLWithPath: "/private/var/tmp"), userID: 501)
        #expect(paths.socket.path == "/private/var/tmp/aberrant-cua-501/cua.sock")
        #expect(paths.socket.path.utf8.count < 104)
        let bundle = "/Applications/Aberrant Computer Use.app"
        #expect(paths.helperBundle.path == bundle)
        #expect(paths.executable.path == "\(bundle)/Contents/MacOS/cua-driver")
    }

    @Test func anIsolatedHelperGetsItsOwnSockets() {
        let temporary = URL(fileURLWithPath: "/private/var/tmp")
        let installed = CuaPaths(temporaryDirectory: temporary, userID: 501)
        let isolated = CuaPaths(applicationsDirectory: URL(fileURLWithPath: "/tmp/instance/Applications"), temporaryDirectory: temporary, userID: 501)
        let other = CuaPaths(applicationsDirectory: URL(fileURLWithPath: "/tmp/other/Applications"), temporaryDirectory: temporary, userID: 501)
        #expect(isolated.helperBundle.path == "/tmp/instance/Applications/Aberrant Computer Use.app")
        let sockets = [installed, isolated, other].flatMap { [$0.socket, $0.grantsSocket] }
        #expect(Set(sockets).count == sockets.count)
        #expect(sockets.allSatisfy { $0.path.utf8.count < 104 })
    }

    @Test func anIsolatedSocketNameAlwaysCarriesEightHexDigits() {
        let applications = URL(fileURLWithPath: "/tmp/instance35/Applications")
        let paths = CuaPaths(applicationsDirectory: applications, temporaryDirectory: URL(fileURLWithPath: "/private/var/tmp"), userID: 501)
        #expect(paths.socket.path == "/private/var/tmp/aberrant-cua-501-0445b693/cua.sock")
    }

    @Test func fallsBackWhenSocketExceedsDarwinByteLimit() {
        let directory = URL(fileURLWithPath: "/tmp/" + String(repeating: "界", count: 33))
        let paths = CuaPaths(temporaryDirectory: directory, userID: 501)
        #expect(paths.socket.path == "/tmp/aberrant-cua-501/cua.sock")
    }

    @Test func registersComputerUseOnlyWhenEnabled() throws {
        #expect(CuaMcpServer.registration(computerUse: false) == nil)
        let server = try #require(CuaMcpServer.registration(computerUse: true))
        #expect(server.name == "aberrant-cua")
        #expect(server.command == "aberrant")
        #expect(server.arguments == ["cua", "mcp"])
    }
}
