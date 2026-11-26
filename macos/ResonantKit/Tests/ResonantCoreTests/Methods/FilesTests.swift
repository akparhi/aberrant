import Foundation
import ResonantCore
import Testing

extension Methods {
    struct Files {
        private static let caller = TabID(rawValue: UUID())
        private static let project = ProjectID(rawValue: "project-1")

        struct Case: Sendable {
            let method: ControlMethod
            let params: JSONRPC.Value
            let content: TabContent
            let pin: Bool
        }

        private static let accepted: [Case] = [
            Case(
                method: .fileOpen, params: .object(["path": .string("src/a.swift")]),
                content: .file(.init(rawValue: "src/a.swift")), pin: false),
            Case(
                method: .fileOpen, params: .object(["path": .string("a.md"), "pin": .bool(true)]),
                content: .file(.init(rawValue: "a.md")), pin: true),
            Case(
                method: .diffOpen, params: .object(["path": .string("src/a.swift")]),
                content: .diff(.init(rawValue: "src/a.swift"), staged: false), pin: false),
            Case(method: .diffOpen, params: .object(["path": .string("b"), "staged": .bool(true), "pin": .bool(true)]),
                 content: .diff(.init(rawValue: "b"), staged: true), pin: true),
        ]

        @Test(arguments: accepted)
        func opensTwiceWithOneCommandEach(_ opened: Case) async throws {
            let recorder = Recorder()
            let router = Self.router(recorder: recorder)
            let connection = try await Self.connect(router)
            for id in [Int64(1), 2] {
                let reply = await connection.route(.init(
                    id: .integer(id), method: opened.method.rawValue, params: opened.params,
                    op: .init(client: "tests", key: "key-\(id)")))
                #expect(reply.outcome == .result(.null))
            }
            let expected = Opened(project: Self.project, content: opened.content, pin: opened.pin, origin: Self.caller)
            #expect(await recorder.values == [expected, expected])
        }

        @Test func rejectsBadParamsWithoutCommand() async throws {
            let recorder = Recorder()
            let connection = try await Self.connect(Self.router(recorder: recorder))
            let bad: [(ControlMethod, JSONRPC.Value)] = [
                (.fileOpen, .object([:])),
                (.fileOpen, .object(["path": .string("")])),
                (.fileOpen, .object(["path": .string("a"), "staged": .bool(true)])),
                (.diffOpen, .object(["path": .string("a"), "staged": .string("yes")])),
            ]
            for (index, (method, params)) in bad.enumerated() {
                let reply = await connection.route(.init(
                    id: .integer(Int64(index)), method: method.rawValue, params: params,
                    op: .init(client: "tests", key: "bad-\(index)")))
                #expect(reply.outcome == .error(.init(code: .invalidParams)))
            }
            #expect(await recorder.values.isEmpty)
        }

        private struct Opened: Equatable {
            let project: ProjectID
            let content: TabContent
            let pin: Bool
            let origin: TabID?
        }

        private actor Recorder {
            private(set) var values: [Opened] = []

            func record(_ command: WorkspaceCommand) {
                if case .open(let project, let content, let pin, let origin) = command {
                    values.append(.init(project: project, content: content, pin: pin, origin: origin))
                }
            }
        }

        private static func router(recorder: Recorder) -> ControlRouter {
            let handlers = FilesMethods.handlers(
                project: { $0 == caller ? project : nil },
                send: { await recorder.record($0) })
            let authorizer = Authorizer { token in
                token == "tab-token" ? .init(scope: .tab(caller), isActive: { true }) : nil
            }
            return ControlRouter(authorizer: authorizer, registry: .init(handlers: handlers))
        }

        private static func connect(_ router: ControlRouter) async throws -> ControlRouter.Connection {
            let connection = router.makeConnection()
            let reply = await connection.route(.init(id: .integer(0), method: "hello", params: .object([
                "protocol": .integer(1), "client": .string("tests"), "token": .string("tab-token"),
            ])))
            guard case .result = reply.outcome else { throw JSONRPC.RPCError(code: .unauthenticated) }
            return connection
        }
    }
}
