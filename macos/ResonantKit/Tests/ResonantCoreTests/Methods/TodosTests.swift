import Foundation
import ResonantCore
import Testing

extension Methods {
    struct Todos {
        private static let firstTab = TabID(rawValue: UUID())
        private static let otherTab = TabID(rawValue: UUID())

        private static func items(_ texts: String...) -> JSONRPC.Value {
            .array(texts.map { .object(["text": .string($0), "status": .string("pending")]) })
        }

        @Test func writesOneListTwiceAndReadsItOnce() async throws {
            let fixture = try await Fixture()
            _ = await fixture.request(.todosWrite, ["items": Self.items("a", "b", "c")], connection: fixture.first)
            let second = await fixture.request(.todosWrite, ["items": Self.items("x", "y")], connection: fixture.first)
            guard case .result(.object(let written)) = second, case .array(let stored) = written["items"] else {
                Issue.record("Expected the stored list, got \(second)")
                return
            }
            #expect(stored.count == 2)
            #expect(written["source"] == .string("published"))

            let read = await fixture.request(.todosGet, nil, connection: fixture.first)
            #expect(read == second)
        }

        @Test func updatesOneItem() async throws {
            let fixture = try await Fixture()
            _ = await fixture.request(.todosWrite, ["items": Self.items("a", "b")], connection: fixture.first)
            let reply = await fixture.request(.todosUpdate, [
                "id": .string("published-2"), "status": .string("completed"),
            ], connection: fixture.first)
            guard case .result(.object(let fields)) = reply, case .array(let list) = fields["items"] else {
                Issue.record("Expected the stored list, got \(reply)")
                return
            }
            let statuses = list.compactMap { item -> JSONRPC.Value? in
                guard case .object(let object) = item else { return nil }
                return object["status"]
            }
            #expect(statuses == [.string("pending"), .string("completed")])
        }

        @Test func listIsVisibleOnlyOnTheCallingTab() async throws {
            let fixture = try await Fixture()
            _ = await fixture.request(.todosWrite, ["items": Self.items("a")], connection: fixture.first)
            let other = await fixture.request(.todosGet, nil, connection: fixture.other)
            #expect(other == .result(.object(["source": .null, "items": .array([])])))
        }

        @Test func rejectsBadInputAndNonTabCallers() async throws {
            let fixture = try await Fixture()
            let unknownParent = JSONRPC.Value.array([.object([
                "text": .string("a"), "status": .string("pending"), "parent_id": .string("nope"),
            ])])
            #expect(await fixture.request(.todosWrite, ["items": unknownParent], connection: fixture.first)
                == .error(.init(code: .invalidParams)))
            #expect(await fixture.request(.todosWrite, ["items": .string("a")], connection: fixture.first)
                == .error(.init(code: .invalidParams)))
            #expect(await fixture.request(.todosUpdate, ["id": .string("missing")], connection: fixture.first)
                == .error(.init(code: .invalidParams)))
            #expect(await fixture.request(.todosGet, nil, connection: fixture.harness)
                == .error(.init(code: .forbidden)))
        }

        private struct Fixture {
            let harness: ControlRouter.Connection
            let first: ControlRouter.Connection
            let other: ControlRouter.Connection

            init() async throws {
                let harnessToken = "todos-test-harness"
                let tokens = TokenStore(harnessToken: harnessToken)
                let firstToken = try await tokens.mint(for: firstTab)
                let otherToken = try await tokens.mint(for: otherTab)
                let authorizer = Authorizer { token in
                    let credential = TokenStore.Credential(token)
                    let scope = await tokens.resolve(credential: credential)
                    return .init(scope: scope, isActive: { await tokens.resolve(credential: credential) == scope })
                }
                let registry = MethodRegistry(
                    harnessEnabled: tokens.harnessEnabled, handlers: TodosMethods.handlers(store: PublishedTodoStore())
                )
                let router = ControlRouter(authorizer: authorizer, registry: registry)
                harness = try await Self.connect(router, token: harnessToken)
                first = try await Self.connect(router, token: firstToken.rawValue)
                other = try await Self.connect(router, token: otherToken.rawValue)
            }

            func request(
                _ method: ControlMethod, _ params: [String: JSONRPC.Value]?, connection: ControlRouter.Connection
            ) async -> JSONRPC.Response.Outcome {
                await connection.route(.init(
                    id: .integer(1), method: method.rawValue, params: params.map(JSONRPC.Value.object),
                    op: .init(client: "tests", key: UUID().uuidString, retry: false)
                )).outcome
            }

            private static func connect(_ router: ControlRouter, token: String) async throws -> ControlRouter.Connection {
                let connection = router.makeConnection()
                let reply = await connection.route(.init(id: .integer(0), method: ControlProtocol.helloMethod, params: .object([
                    "protocol": .integer(Int64(ControlProtocol.version)), "client": .string("tests"), "token": .string(token),
                ])))
                guard case .result = reply.outcome else { throw JSONRPC.RPCError(code: .unauthenticated) }
                return connection
            }
        }
    }
}
