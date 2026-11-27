import Foundation
import AberrantCore
import Testing

struct DebugTests {
    private static let methods: [ControlMethod] = [.debugSnapshot, .debugPerform, .debugCapture, .debugCounters]
    private static let action: JSONRPC.Value = .object(["action": .string("focus"), "target": .string("editor")])
    private static let token = "r53-synthetic-token-fixture-e4aa"

    @Test(arguments: methods) func registeredDebugMethodDeniesNonHarnessScopes(method: ControlMethod) async throws {
        let services = Self.services()
        #expect(MethodRegistry(handlers: services.handlers).handler(for: method) == nil)
        let params = method == .debugPerform ? Self.action : nil
        for registry in [MethodRegistry(harnessEnabled: true), Self.registry(services)] {
            let handler = try #require(registry.handler(for: method))
            for scope in [ControlScope.none, .tab(TabID(rawValue: UUID()))] {
                await #expect(throws: JSONRPC.RPCError(code: .forbidden)) {
                    try await handler(method, params, scope)
                }
            }
        }
    }

    @Test func snapshotEncodesVersionedWorkspaceWithoutCredentials() async throws {
        var workspace = WorkspaceFixtures.emptyProject
        let project = WorkspaceFixtures.docs.id
        let tab = TabID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
        let agent = AgentInstance(
            key: .init(rawValue: "test-agent"), agent: "claude", sessionID: Self.token,
            activity: Activity(status: .needsInput, unread: true, detail: Self.token)
        )
        workspace.tabs[project] = [Tab(id: tab, project: project, content: .terminal(TerminalSession(agents: [agent])))]
        workspace.selectedTab[project] = tab
        workspace.panels[project] = PanelState(isOpen: true, collapsed: [.upper], split: 0.6, width: 350)
        let registry = Self.registry(Self.services(snapshot: DebugSnapshot(workspace: workspace, materializedTabs: [tab])))
        let handler = try #require(registry.handler(for: .debugSnapshot))
        let result = try await handler(.debugSnapshot, nil, .harness)
        let wire = try JSONEncoder().encode(result)
        let expected = Data(#"""
            {
              "version": 1, "selectedProject": "docs", "sidebarCollapsed": false,
              "theme": {"ghostty": "Noctis", "claude": "Noctis"},
              "materializedTabs": ["00000000-0000-4000-8000-000000000001"],
              "projects": [{
                "id": "docs", "name": "Docs", "selectedTab": "00000000-0000-4000-8000-000000000001",
                "panel": {"open": true, "upper": "files", "lower": "todos", "collapsed": ["upper"],
                          "split": 0.6, "width": 350, "selectedPullRequest": null},
                "tabs": [{
                  "id": "00000000-0000-4000-8000-000000000001", "kind": "terminal", "launcher": null,
                  "title": "zsh", "terminalTitle": null, "titleOverride": null, "origin": null, "isPreview": false, "hasUnsavedEdits": false,
                  "passive": {"status": "idle", "unread": false},
                  "agents": [{"agent": "claude", "activity": {"status": "needsInput", "unread": true}}],
                  "pullRequests": []
                }]
              }]
            }
            """#.utf8)
        let decoder = JSONDecoder()
        #expect(try decoder.decode(JSONRPC.Value.self, from: wire) == decoder.decode(JSONRPC.Value.self, from: expected))
        let wireText = try #require(String(bytes: wire, encoding: .utf8))
        #expect(!wireText.contains(Self.token))
    }

    @Test func debugMethodsReturnResultsFromTheirProviders() async throws {
        let registry = Self.registry(Self.services())
        let perform = try #require(registry.handler(for: .debugPerform))
        let capture = try #require(registry.handler(for: .debugCapture))
        let counters = try #require(registry.handler(for: .debugCounters))
        #expect(try await perform(.debugPerform, Self.action, .harness) == .string("focus:editor"))
        #expect(try await capture(.debugCapture, .object([:]), .harness) == .string("capture.png"))
        #expect(try await counters(.debugCounters, nil, .harness) == .object(["hiddenFrames": .integer(0)]))
        await #expect(throws: JSONRPC.RPCError(code: .invalidParams)) {
            try await perform(.debugPerform, .object(["action": .string("focus")]), .harness)
        }
        await #expect(throws: JSONRPC.RPCError(code: .invalidParams)) {
            try await capture(.debugCapture, Self.action, .harness)
        }
    }

    private static func registry(_ services: DebugMethods) -> MethodRegistry {
        MethodRegistry(harnessEnabled: true, handlers: services.handlers)
    }

    private static func services(
        snapshot: DebugSnapshot = DebugSnapshot(workspace: WorkspaceFixtures.empty, materializedTabs: [])
    ) -> DebugMethods {
        DebugMethods(
            snapshot: { snapshot }, perform: { action, target in .string("\(action):\(target)") },
            capture: { .string("capture.png") }, counters: { ["hiddenFrames": 0] }
        )
    }
}
