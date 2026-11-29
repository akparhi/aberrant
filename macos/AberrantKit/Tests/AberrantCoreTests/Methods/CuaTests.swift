import Foundation
import AberrantCore
import Testing

extension Methods {
    @Suite("Methods.Cua")
    struct Cua {
        private static let paths = CuaPaths(
            applicationsDirectory: URL(fileURLWithPath: "/Users/tester/Applications"), temporaryDirectory: URL(fileURLWithPath: "/tmp"), userID: 501
        )

        private actor FakeHelper: ComputerUseService {
            private(set) var starts = 0
            private let installed: Bool

            init(installed: Bool = true) {
                self.installed = installed
            }

            private(set) var deadlines: [ContinuousClock.Instant] = []

            func ensure(by deadline: ContinuousClock.Instant) async throws -> CuaPaths {
                deadlines.append(deadline)
                guard installed else { throw CocoaError(.fileNoSuchFile) }
                starts += 1
                // Holds the start open so a concurrent duplicate would race it if the ledger let it through.
                try await Task.sleep(for: .milliseconds(20))
                return Cua.paths
            }

            func status() async -> ComputerUseStatus {
                ComputerUseStatus(running: starts > 0, paths: Cua.paths)
            }
        }

        private static func connect(_ helper: FakeHelper) async -> ControlRouter.Connection {
            let authorizer = Authorizer { _ in .init(scope: .tab(TabID(rawValue: UUID())), isActive: { true }) }
            let router = ControlRouter(authorizer: authorizer, registry: .init(handlers: CuaMethods.handlers(computerUse: helper)))
            let connection = router.makeConnection()
            _ = await connection.route(.init(id: .integer(0), method: "hello", params: .object([
                "protocol": .integer(1), "client": .string("tests"), "token": .string("tab"),
            ])))
            return connection
        }

        private static func call(
            _ connection: ControlRouter.Connection, _ method: ControlMethod, key: String? = nil
        ) async -> JSONRPC.Response.Outcome {
            let op = key.map { OperationKey(client: "tests", key: $0) }
            return await connection.route(.init(id: .integer(1), method: method.rawValue, params: nil, op: op)).outcome
        }

        private static let endpoint = JSONRPC.Value.object([
            "executable": .string(paths.executable.path), "socket": .string(paths.socket.path),
        ])

        @Test func ensureTwiceWithOneKeyStartsOnce() async {
            let helper = FakeHelper()
            let connection = await Self.connect(helper)
            async let first = Self.call(connection, .cuaEnsure, key: "k1")
            async let second = Self.call(connection, .cuaEnsure, key: "k1")
            let outcomes = await [first, second]
            #expect(outcomes == [.result(Self.endpoint), .result(Self.endpoint)])
            #expect(await helper.starts == 1)
        }

        @Test func ensureGivesUpWellInsideTheRPCDeadline() async throws {
            let helper = FakeHelper()
            let connection = await Self.connect(helper)
            let called = ContinuousClock.now
            _ = await Self.call(connection, .cuaEnsure, key: "k1")
            let deadline = try #require(await helper.deadlines.first)
            // The launcher stops a launch that gave up within about 2 s of its deadline.
            #expect(deadline < called.advanced(by: ControlProtocol.requestTimeout - .seconds(2)))
        }

        @Test func missingHelperIsUnavailable() async {
            let connection = await Self.connect(FakeHelper(installed: false))
            #expect(await Self.call(connection, .cuaEnsure, key: "k1") == .error(.init(code: .unavailable)))
        }

        @Test func statusReportsTheRunningDaemonAndItsSocket() async {
            let helper = FakeHelper()
            let connection = await Self.connect(helper)
            let before = await Self.call(connection, .cuaStatus)
            _ = await Self.call(connection, .cuaEnsure, key: "k1")
            let after = await Self.call(connection, .cuaStatus)
            guard case .result(.object(let idle)) = before, case .result(.object(let live)) = after else {
                Issue.record("status failed: \(before), \(after)")
                return
            }
            #expect(idle["running"] == .bool(false))
            #expect(live["running"] == .bool(true))
            #expect(live["socket"] == .string(Self.paths.socket.path))
        }
    }
}
