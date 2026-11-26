import Foundation
import ResonantCore
import Testing

extension Methods {
    @Suite struct Hooks {
        private static let tab = TabID(rawValue: UUID())
        private static let project = WorkspaceFixtures.resonant.id
        private static let claude = AgentKey(rawValue: "510:1800000000:17")
        private static let codex = AgentKey(rawValue: "511:1800000000:19")

        @Test func claudeLifecycleDispatchesOnlyForTheCurrentSession() async throws {
            let fixture = Fixture()
            let connection = try await fixture.connect()
            await replay([
                ("SessionStart", "old", ["source": .string("startup"), "transcript_path": .string("/tmp/old.jsonl"),
                                         "version": .string("2.1.332"), "task_list": .string("shared")]),
                ("PreToolUse", "old", [:]),
                ("SessionStart", "new", ["source": .string("clear")]),
                ("UserPromptSubmit", "new", [:]),
                ("Stop", "old", [:]),
                ("SessionEnd", "old", [:]),
                ("Stop", "new", ["generation": .integer(1)]),
                ("PermissionRequest", "new", [:]),
                ("Stop", "new", [:]),
                ("SessionEnd", "new", [:]),
            ], on: connection)
            #expect(await fixture.workspace.deliveries == [
                .agent(.started(.init(key: Self.claude, agent: "claude", sessionID: "old", taskList: "shared",
                                      transcriptPath: "/tmp/old.jsonl", version: "2.1.332"))),
                .signal(Self.claude, .toolStarted),
                .agent(.cleared(.init(key: Self.claude, agent: "claude", sessionID: "new", taskList: "new"))),
                .signal(Self.claude, .promptSubmitted),
                .signal(Self.claude, .needsInput),
                .signal(Self.claude, .turnFinished),
                .agent(.ended(Self.claude, generation: 2)),
            ])
        }

        @Test func codexNotifyFinishesTheMatchedSessionOrFallsBackToPassiveStatus() async throws {
            let fixture = Fixture()
            let connection = try await fixture.connect()
            await post("agent-turn-complete", session: "before-trust", agent: "codex", key: Self.codex, id: 1, to: connection)
            await post("SessionStart", session: "thread", agent: "codex", key: Self.codex, id: 2, to: connection,
                       fields: ["transcript_path": .string("/tmp/rollout.jsonl")])
            await post("agent-turn-complete", session: "before-trust", agent: "codex", key: Self.codex, id: 3, to: connection)
            await post("agent-turn-complete", session: "thread", agent: "codex", key: Self.codex, id: 4, to: connection)
            #expect(await fixture.workspace.deliveries == [
                .signal(nil, .turnFinished),
                .agent(.started(.init(key: Self.codex, agent: "codex", sessionID: "thread", transcriptPath: "/tmp/rollout.jsonl"))),
                .signal(Self.codex, .turnFinished),
            ])
        }

        @Test func noTokenCannotDeliverEvenAValidStart() async throws {
            let fixture = Fixture()
            let connection = try await fixture.connect(token: nil)
            await post("SessionStart", session: "valid", agent: "claude", key: Self.claude, id: 1, to: connection,
                       expected: .error(.init(code: .unauthenticated)))
            #expect(await fixture.workspace.deliveries.isEmpty)
        }

        private func replay(
            _ steps: [(String, String, [String: JSONRPC.Value])], on connection: ControlRouter.Connection
        ) async {
            for (index, (event, session, fields)) in steps.enumerated() {
                await post(event, session: session, agent: "claude", key: Self.claude, id: index + 1, to: connection, fields: fields)
            }
        }

        private func post(
            _ event: String, session: String, agent: String, key: AgentKey, id: Int, to connection: ControlRouter.Connection,
            fields: [String: JSONRPC.Value] = [:], expected: JSONRPC.Response.Outcome = .result(.null)
        ) async {
            let payload: [String: JSONRPC.Value] = [
                "agent": .string(agent), "agent_key": .string(key.rawValue), "event": .string(event), "session_id": .string(session),
            ]
            let reply = await connection.route(.init(
                id: .integer(Int64(id)), method: "hook.event", params: .object(payload.merging(fields) { _, field in field }),
                op: .init(client: "hooks-tests", key: String(id))
            ))
            #expect(reply.outcome == expected)
        }

        private struct Fixture {
            let workspace = Workspace()
            let router: ControlRouter

            init() {
                let handlers = HooksMethods.handlers { [workspace] in await workspace.apply($0) }
                let authorizer = Authorizer { token in
                    guard token == "hooks-token" else { return nil }
                    return .init(scope: .tab(tab), isActive: { true })
                }
                router = ControlRouter(authorizer: authorizer, registry: .init(handlers: handlers))
            }

            func connect(token: String? = "hooks-token") async throws -> ControlRouter.Connection {
                let connection = router.makeConnection()
                var fields: [String: JSONRPC.Value] = ["protocol": .integer(1), "client": .string("hooks-tests")]
                fields["token"] = token.map(JSONRPC.Value.string)
                let reply = await connection.route(.init(id: .integer(0), method: "hello", params: .object(fields)))
                guard case .result = reply.outcome else { throw JSONRPC.RPCError(code: .unauthenticated) }
                return connection
            }
        }

        private enum Observed: Equatable {
            case agent(AgentEvent)
            case signal(AgentKey?, StatusSignal)
            case unexpected
        }

        private actor Workspace {
            private(set) var deliveries: [Observed] = []
            private var state = WorkspaceState(
                tabs: [project: [ResonantCore.Tab(id: tab, project: project, content: .terminal(TerminalSession()))]],
                theme: WorkspaceFixtures.oldestHouse
            )

            func apply(_ delivery: HooksMethods.Delivery) {
                guard let command = delivery.command(in: state) else { return }
                _ = reduce(&state, command)
                switch command {
                case .agentEvent(tab, let event): deliveries.append(.agent(event))
                case .signal(tab, let key, let signal): deliveries.append(.signal(key, signal))
                default: deliveries.append(.unexpected)
                }
            }
        }
    }
}
