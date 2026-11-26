import Foundation
import ResonantCore
import Testing

struct RouterTests {
    @Test func helloNegotiatesVersionAndKeepsConnectionsIndependent() async {
        let router = ControlRouter(authorizer: Authorizer { _ in nil })
        let first = router.makeConnection()
        let second = router.makeConnection()
        #expect(await first.route(request(.notesRead)).outcome == failure(.unauthenticated))
        #expect(await first.route(hello(version: 99)).outcome == failure(.unsupportedProtocol))
        let response = await first.route(hello())
        guard case .result(.object(let fields)) = response.outcome else {
            Issue.record("Expected a successful hello")
            return
        }
        #expect(fields["protocol"] == .integer(1))
        #expect(fields["capabilities"] == .array([]))
        #expect(await second.route(request(.notesRead)).outcome == failure(.unauthenticated))
        #expect(await second.route(hello()).outcome == response.outcome)
    }

    @Test func anonymousConnectionCannotMutate() async {
        let fixture = Fixture()
        let connection = fixture.router.makeConnection()
        _ = await connection.route(hello())
        for entry in ToolCatalog.entries where entry.operation == .keyed {
            let reply = await connection.route(request(entry.method))
            #expect(reply.outcome == failure(.unauthenticated), "\(entry.method.rawValue)")
        }
        #expect(await fixture.calls.count == 0)
    }

    @Test func tabCannotCallWorkspaceAndRevocationDeniesReadsAndReplays() async {
        let fixture = Fixture()
        let connection = fixture.router.makeConnection()
        _ = await connection.route(hello(token: "tab"))
        #expect(await connection.route(request(.workspaceTabClose)).outcome == failure(.forbidden))
        #expect(await connection.route(request(.notesRead)).outcome == .result(.integer(1)))
        #expect(await connection.route(request(.notesAppend)).outcome == .result(.integer(2)))
        await fixture.credential.revoke()
        #expect(await connection.route(request(.notesRead)).outcome == failure(.unauthenticated))
        #expect(await connection.route(request(.notesAppend, retry: true)).outcome == failure(.unauthenticated))
        #expect(await fixture.calls.count == 2)
    }

    @Test func retryReplaysOriginalAcrossConnectionsAndRejectsChanges() async {
        let fixture = Fixture()
        let first = fixture.router.makeConnection()
        let second = fixture.router.makeConnection()
        _ = await first.route(hello(token: "tab"))
        _ = await second.route(hello(token: "tab"))

        let payload = JSONRPC.Value.object(["text": .string("first")])
        let result = await first.route(request(.notesAppend, params: payload))
        let replay = await second.route(request(.notesAppend, id: 2, params: payload, retry: true))
        #expect(result.outcome == .result(.integer(1)))
        #expect(replay.id == .integer(2))
        #expect(replay.outcome == result.outcome)
        #expect(await second.route(request(.notesAppend, params: .object(["text": .string("second")]))).outcome == failure(.keyReused))
        #expect(await second.route(request(.notify, params: payload)).outcome == failure(.keyReused))
        #expect(await fixture.calls.count == 1)
        #expect(await fixture.calls.lastScope == .tab(fixture.tab))
    }

    @Test func ledgerRejectsUnseenAndEvictedRetries() async {
        let fixture = Fixture()
        let connection = fixture.router.makeConnection()
        _ = await connection.route(hello(token: "tab"))
        #expect(await connection.route(request(.notesAppend, retry: true)).outcome == failure(.operationExpired))
        for index in 0...ControlProtocol.operationLedgerCapacity {
            let reply = await connection.route(request(.notesAppend, key: String(index)))
            #expect(reply.outcome == .result(.integer(Int64(index + 1))))
        }
        #expect(await connection.route(request(.notesAppend, key: "0", retry: true)).outcome == failure(.operationExpired))
        #expect(await connection.route(request(.notesAppend, key: "1", retry: true)).outcome == .result(.integer(2)))
        #expect(await fixture.calls.count == ControlProtocol.operationLedgerCapacity + 1)
    }

    @Test func pendingOperationSharesItsFailureWithRetry() async {
        let (started, start) = AsyncStream<Void>.makeStream()
        let (release, finish) = AsyncStream<Void>.makeStream()
        let calls = Calls()
        let fixture = Fixture(calls: calls, handlers: [.notesAppend: { _, _, scope in
            _ = await calls.record(scope)
            start.yield(())
            start.finish()
            for await _ in release {}
            throw JSONRPC.RPCError(code: .conflict)
        }])
        let first = fixture.router.makeConnection()
        let second = fixture.router.makeConnection()
        _ = await first.route(hello(token: "tab"))
        _ = await second.route(hello(token: "tab"))

        let original = request(.notesAppend)
        async let firstReply = first.route(original)
        for await _ in started {}
        let retry = request(.notesAppend, retry: true)
        async let secondReply = second.route(retry)
        let changed = await second.route(request(.notesAppend, params: .object(["text": .string("different")])))
        finish.finish()
        #expect(changed.outcome == failure(.keyReused))
        #expect(await firstReply.outcome == failure(.conflict))
        #expect(await secondReply.outcome == failure(.conflict))
        #expect(await calls.count == 1)
    }

    private func hello(token: String? = nil, version: Int64 = 1) -> JSONRPC.Request {
        var fields: [String: JSONRPC.Value] = ["protocol": .integer(version), "client": .string("test")]
        fields["token"] = token.map(JSONRPC.Value.string)
        return .init(id: .integer(0), method: "hello", params: .object(fields))
    }

    private func request(
        _ method: ControlMethod, id: Int64 = 1, params: JSONRPC.Value? = nil, key: String = "operation", retry: Bool = false
    ) -> JSONRPC.Request {
        .init(id: .integer(id), method: method.rawValue, params: params, op: .init(client: "test", key: key, retry: retry))
    }

    private func failure(_ code: JSONRPC.ErrorCode) -> JSONRPC.Response.Outcome {
        .error(.init(code: code))
    }

    private struct Fixture {
        let tab = TabID(rawValue: UUID())
        let credential = Credential()
        let calls: Calls
        let router: ControlRouter

        init(calls: Calls = Calls(), handlers: [ControlMethod: MethodRegistry.Handler]? = nil) {
            self.calls = calls
            let authorizer = Authorizer { [tab, credential] token in
                guard token == "tab", await credential.active else { return nil }
                return .init(scope: .tab(tab), isActive: { await credential.active })
            }
            let handler: MethodRegistry.Handler = { _, _, scope in .integer(await calls.record(scope)) }
            let registry = MethodRegistry(harnessEnabled: true, handlers: handlers ?? Dictionary(
                uniqueKeysWithValues: ControlMethod.allCases.map { ($0, handler) }
            ))
            self.router = ControlRouter(authorizer: authorizer, registry: registry)
        }
    }

    private actor Credential {
        private(set) var active = true

        func revoke() { active = false }
    }

    private actor Calls {
        private(set) var count: Int64 = 0
        private(set) var lastScope: ControlScope?

        func record(_ scope: ControlScope) -> Int64 {
            count += 1
            lastScope = scope
            return count
        }
    }
}
