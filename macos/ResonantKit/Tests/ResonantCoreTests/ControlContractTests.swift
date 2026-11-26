import Foundation
import ResonantCore
import Testing

extension Contracts {
    struct Control {
        @Test func catalogMatchesV1ToolTable() {
            let expected = [
                "status.set|tab|status set|set_status",
                "status.clear|tab||",
                "notify|tab|notify|notify",
                "tab.rename|tab|tab rename|rename_tab",
                "browser.open|tab|browser open|",
                "hook.event|tab|hook claude,hook codex|",
                "file.open|tab|open <path>|open_file",
                "diff.open|tab|diff <path>|open_diff",
                "pr.link|tab|pr link <url>|link_pull_request",
                "pr.unlink|tab|pr unlink <url>|unlink_pull_request",
                "pr.list|tab|pr list|list_tab_pull_requests",
                "notes.read|tab|notes get|notes_read",
                "notes.update|tab|notes set|notes_update",
                "notes.append|tab|notes append|notes_append",
                "todos.write|tab|todos set|todos_write",
                "todos.update|tab|todos update|todos_update",
                "todos.get|tab|todos get|",
                "cua.ensure|tab|cua mcp|",
                "cua.status|tab|cua status|",
                "workspace.project.select|harness||",
                "workspace.tab.new|harness||",
                "workspace.tab.select|harness||",
                "workspace.tab.close|harness||",
                "workspace.tab.move|harness||",
                "workspace.theme.set|harness||",
                "workspace.theme.cycle|harness||",
                "workspace.panel.set|harness||",
                "debug.snapshot|harness||",
                "debug.perform|harness||",
                "debug.capture|harness||",
                "debug.counters|harness||",
            ]
            let actual = ToolCatalog.entries.map { entry in
                let cli = entry.cli.map { route in
                    (route.path + route.operands.map { "<\($0)>" }).joined(separator: " ")
                }.sorted().joined(separator: ",")
                return "\(entry.method.rawValue)|\(entry.capability.rawValue)|\(cli)|\(entry.mcp?.name ?? "")"
            }
            #expect(actual.sorted() == expected.sorted())
            #expect(Set(ToolCatalog.entries.map(\.method)) == Set(ControlMethod.allCases))
            #expect(ToolCatalog.entries.filter { $0.mcp?.destructive == true }.map(\.method) == [.prUnlink])
        }

        @Test(arguments: ToolCatalog.entries) func everyStubReturnsMethodNotFound(entry: ToolCatalog.Entry) async throws {
            let registry = MethodRegistry(harnessEnabled: true)
            let handler = try #require(registry.handler(for: entry.method))
            let scope: ControlScope = entry.capability == .harness ? .harness : .tab(TabID(rawValue: UUID()))
            await #expect(throws: JSONRPC.RPCError(code: .methodNotFound)) {
                try await handler(entry.method, .object([:]), scope)
            }
        }

        @Test func normalLaunchDoesNotRegisterHarnessMethods() {
            let registry = MethodRegistry()
            #expect(registry.handler(for: .debugSnapshot) == nil)
            #expect(registry.handler(for: .workspaceTabNew) == nil)
            #expect(registry.handler(for: .statusSet) != nil)
        }

        @Test func helloUsesTheV1WireShape() throws {
            let request = try JSONDecoder().decode(ControlProtocol.HelloRequest.self, from: Data(
                #"{"protocol":1,"client":"resonant-mcp","token":"fixture-token"}"#.utf8
            ))
            #expect(request == .init(client: "resonant-mcp", token: "fixture-token"))
            let reply = ControlProtocol.HelloResponse(instance: "fixture-instance", capabilities: [.tab])
            let encoded = try JSONDecoder().decode(JSONRPC.Value.self, from: JSONEncoder().encode(reply))
            #expect(encoded == .object([
                "protocol": .integer(1), "instance": .string("fixture-instance"), "capabilities": .array([.string("tab")]),
            ]))
        }

        @Test func expiredAppendRetryKeepsItsOperationIdentityAndHasADistinctWireError() throws {
            let request = try JSONDecoder().decode(JSONRPC.Request.self, from: Data("""
                {"jsonrpc":"2.0","id":12,"method":"notes.append","params":{"text":"Recheck the fixture"},
                 "op":{"client":"resonant-mcp","key":"call-17","retry":true}}
                """.utf8))
            let operation = try #require(request.op)
            #expect(operation.isRetry)
            #expect(operation.identity == OperationKey(client: "resonant-mcp", key: "call-17").identity)
            #expect(ToolCatalog.entry(for: .notesAppend)?.operation == .keyed)
            let response = JSONRPC.Response(id: request.id, outcome: .error(.init(code: .operationExpired)))
            let wire = try JSONDecoder().decode(JSONRPC.Value.self, from: JSONEncoder().encode(response))
            #expect(wire == .object([
                "jsonrpc": .string("2.0"), "id": .integer(12),
                "error": .object(["code": .integer(-32011), "message": .string("operation_expired")]),
            ]))
        }

        @Test func nullIsAResultAndCannotAppearAlongsideAnError() throws {
            let decoder = JSONDecoder()
            let success = try decoder.decode(JSONRPC.Response.self, from: Data(#"{"jsonrpc":"2.0","id":1,"result":null}"#.utf8))
            #expect(success.outcome == .result(.null))
            #expect(throws: DecodingError.self) {
                try decoder.decode(JSONRPC.Response.self, from: Data(
                    #"{"jsonrpc":"2.0","id":1,"result":null,"error":{"code":-32601,"message":"method_not_found"}}"#.utf8
                ))
            }
        }
    }
}
