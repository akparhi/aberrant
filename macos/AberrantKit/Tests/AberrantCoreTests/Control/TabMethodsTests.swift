import Foundation
import AberrantCore
import Testing

enum Methods {
    struct Tab {
        private static let fixtureTab = TabID(rawValue: UUID())
        private static let webURL = "https://example.com/docs?q=aberrant#launch"
        private static let fileURL = "file:///tmp/aberrant%20diagram.html"

        enum Delivery: Equatable {
            case status(TabID, AgentKey?, StatusSignal)
            case rename(TabID, String?)
            case notification(Effect)
            case browser(String)
            case unexpectedCommand
        }

        static let accepted: [(ControlMethod, JSONRPC.Value?, Delivery)] = [
            (.statusSet, .object(["status": .string("needs_input"), "detail": .string("Review needed")]),
             .status(fixtureTab, nil, .setStatus(.needsInput, detail: "Review needed"))),
            (.statusSet, .object(["status": .string("working")]), .status(fixtureTab, nil, .setStatus(.working, detail: nil))),
            (.statusSet, .object(["status": .string("working"), "agent_key": .string("43571:1800000000:12")]),
             .status(fixtureTab, AgentKey(rawValue: "43571:1800000000:12"), .setStatus(.working, detail: nil))),
            (.statusClear, nil, .status(fixtureTab, nil, .setStatus(.idle, detail: nil))),
            (.notify, .object(["title": .string("Build"), "body": .string("Finished")]),
             .notification(.notify(fixtureTab, title: "Build", body: "Finished"))),
            (.tabRename, .object(["title": .string("Release")]), .rename(fixtureTab, "Release")),
            (.tabRename, .object(["title": .null]), .rename(fixtureTab, nil)),
            (.browserOpen, .object(["url": .string(webURL)]), .browser(webURL)),
            (.browserOpen, .object(["url": .string(fileURL)]), .browser(fileURL)),
        ]

        static let rejected: [(ControlMethod, JSONRPC.Value)] = [
            (.statusSet, .object(["status": .string("busy")])),
            (.statusSet, .object(["status": .string("idle"), "detail": .null])),
            (.statusSet, .object(["status": .string("idle"), "agent_key": .string("")])),
            (.statusSet, .object(["status": .string("idle"), "agent_key": .integer(43571)])),
            (.statusClear, .object(["detail": .string("extra")])),
            (.notify, .object(["title": .string("Build")])),
            (.tabRename, .object(["title": .string("Spoof"), "tab_id": .string("another-tab")])),
            (.tabRename, .object([:])),
            (.browserOpen, .object(["url": .string("relative.html")])),
            (.browserOpen, .object(["url": .string("https:///no-host")])),
            (.browserOpen, .object(["url": .string("file://remote.example/tmp/diagram.html")])),
            (.browserOpen, .object(["url": .string("custom://unrelated-app")])),
        ]

        @Test(arguments: accepted)
        func retryDeliversOnce(method: ControlMethod, params: JSONRPC.Value?, expected: Delivery) async throws {
            let fixture = Fixture()
            let original = try await fixture.connect()
            let retry = try await fixture.connect()
            let result = await original.route(Self.request(method, params, id: 1))
            let replay = await retry.route(Self.request(method, params, id: 2, retry: true))
            #expect(result.outcome == .result(.null))
            #expect(replay == .init(id: .integer(2), outcome: result.outcome))
            #expect(await fixture.deliveries.values == [expected])
        }

        @Test(arguments: rejected)
        func rejectsInvalidParamsWithoutDelivery(method: ControlMethod, params: JSONRPC.Value) async throws {
            let fixture = Fixture()
            let connection = try await fixture.connect()
            let reply = await connection.route(Self.request(method, params, id: 1))
            #expect(reply.outcome == .error(.init(code: .invalidParams)))
            #expect(await fixture.deliveries.values.isEmpty)
        }

        private static func request(
            _ method: ControlMethod, _ params: JSONRPC.Value?, id: Int64, retry: Bool = false
        ) -> JSONRPC.Request {
            .init(id: .integer(id), method: method.rawValue, params: params,
                  op: .init(client: "tests", key: "one-action", retry: retry))
        }

        private struct Fixture {
            let deliveries = Deliveries()
            let router: ControlRouter

            init() {
                let send: @Sendable (WorkspaceCommand) async -> Void = { [deliveries] in await deliveries.record($0) }
                var handlers = StatusMethods.handlers(send: send)
                handlers.merge(TabsMethods.handlers(send: send)) { first, _ in first }
                handlers.merge(NotifyMethods.handlers { [deliveries] in await deliveries.append(.notification($0)) }) { first, _ in first }
                handlers.merge(UrlsMethods.handlers { [deliveries] in await deliveries.append(.browser($0.absoluteString)) }) { first, _ in first }
                let authorizer = Authorizer { token in
                    guard token == "tab-token" else { return nil }
                    return .init(scope: .tab(fixtureTab), isActive: { true })
                }
                router = ControlRouter(authorizer: authorizer, registry: .init(handlers: handlers))
            }

            func connect() async throws -> ControlRouter.Connection {
                let connection = router.makeConnection()
                let reply = await connection.route(.init(id: .integer(0), method: "hello", params: .object([
                    "protocol": .integer(1), "client": .string("tests"), "token": .string("tab-token"),
                ])))
                guard case .result(.object(let hello)) = reply.outcome else {
                    throw JSONRPC.RPCError(code: .unauthenticated)
                }
                try #require(hello["capabilities"] == .array([.string("tab")]))
                return connection
            }
        }

        private actor Deliveries {
            private(set) var values: [Delivery] = []

            func append(_ delivery: Delivery) { values.append(delivery) }

            func record(_ command: WorkspaceCommand) {
                switch command {
                case .signal(let tab, let key, let signal): values.append(.status(tab, key, signal))
                case .renameTab(let tab, let title): values.append(.rename(tab, title))
                default: values.append(.unexpectedCommand)
                }
            }
        }
    }
}
