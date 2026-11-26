import Foundation
import ResonantCore
import Testing

extension Methods {
    struct Workspace {
        private static let project = ProjectID(rawValue: "docs")
        private static let firstTab = TabID(rawValue: UUID())
        private static let light = ThemePair(ghostty: "Light Terminal", claude: "Light Agent")
        private static let dark = ThemePair(ghostty: "Dark Terminal", claude: "Dark Agent")
        private static let projectField = JSONRPC.Value.string(project.rawValue)

        @Test func harnessCanManageTabs() async throws {
            let fixture = try await Fixture()
            try await fixture.call(.workspaceProjectSelect, ["project_id": Self.projectField])
            #expect(await fixture.model.state.selectedProject == Self.project)

            let params: [String: JSONRPC.Value] = ["project_id": Self.projectField, "launcher": .string("claude")]
            let creation = await fixture.request(.workspaceTabNew, params, key: "new-tab")
            guard case .result(.object(let result)) = creation, case .string(let rawID) = result["tab_id"],
                  let uuid = UUID(uuidString: rawID) else {
                Issue.record("Expected the ID of the new tab, got \(creation)")
                return
            }
            let newTab = TabID(rawValue: uuid)
            #expect(await fixture.request(.workspaceTabNew, params, key: "new-tab", retry: true) == creation)
            let tabs = try #require(await fixture.model.state.tabs[Self.project])
            #expect(tabs.map(\.id) == [Self.firstTab, newTab])
            #expect(tabs.last?.content == .terminal(.init(launcher: .init(rawValue: "claude"))))
            #expect(await fixture.model.state.selectedTab[Self.project] == newTab)

            try await fixture.call(.workspaceTabSelect, ["tab_id": .string(Self.firstTab.rawValue.uuidString)])
            #expect(await fixture.model.state.selectedTab[Self.project] == Self.firstTab)
            try await fixture.call(.workspaceTabMove, ["tab_id": .string(rawID), "index": .integer(0)])
            #expect(await fixture.model.state.tabs[Self.project]?.map(\.id) == [newTab, Self.firstTab])

            let firstTabField = JSONRPC.Value.string(Self.firstTab.rawValue.uuidString)
            try await fixture.call(.workspaceTabClose, ["tab_id": firstTabField])
            #expect(await fixture.model.state.tabs[Self.project]?.map(\.id) == [newTab, Self.firstTab])
            try await fixture.call(.workspaceTabClose, ["tab_id": firstTabField, "discard_edits": .bool(true)])
            #expect(await fixture.model.state.tabs[Self.project]?.map(\.id) == [newTab])
        }

        @Test func harnessCanSetAndCycleThemeAndPatchPanel() async throws {
            let fixture = try await Fixture()
            try await fixture.call(.workspaceThemeSet, [
                "ghostty": .string(Self.dark.ghostty), "claude": .string(Self.dark.claude),
            ])
            #expect(await fixture.model.state.theme == Self.dark)
            try await fixture.call(.workspaceThemeCycle)
            #expect(await fixture.model.state.theme == Self.light)
            try await fixture.call(.workspacePanelSet, [
                "project_id": Self.projectField, "open": .bool(true), "upper": .string("pullRequests"),
                "lower": .string("notes"), "split": .number(0.7), "width": .integer(420),
            ])
            #expect(await fixture.model.state.panels[Self.project] == .init(
                isOpen: true, upper: .pullRequests, lower: .notes, split: 0.7, width: 420
            ))
            try await fixture.call(.workspacePanelSet, ["project_id": Self.projectField, "open": .bool(false)])
            #expect(await fixture.model.state.panels[Self.project] == .init(
                isOpen: false, upper: .pullRequests, lower: .notes, split: 0.7, width: 420
            ))
        }

        @Test func tabTokenCannotCallWorkspaceMethods() async throws {
            let fixture = try await Fixture()
            let tabField = JSONRPC.Value.string(Self.firstTab.rawValue.uuidString)
            let calls: [(ControlMethod, [String: JSONRPC.Value]?)] = [
                (.workspaceProjectSelect, ["project_id": Self.projectField]),
                (.workspaceTabNew, ["project_id": Self.projectField]),
                (.workspaceTabSelect, ["tab_id": tabField]),
                (.workspaceTabClose, ["tab_id": tabField, "discard_edits": .bool(true)]),
                (.workspaceTabMove, ["tab_id": tabField, "index": .integer(0)]),
                (.workspaceThemeSet, ["ghostty": .string(Self.dark.ghostty), "claude": .string(Self.dark.claude)]),
                (.workspaceThemeCycle, nil),
                (.workspacePanelSet, ["project_id": Self.projectField, "open": .bool(true)]),
            ]
            let before = await fixture.model.state
            for (method, params) in calls {
                let reply = await fixture.request(method, params, connection: fixture.tab)
                #expect(reply == .error(.init(code: .forbidden)), "\(method.rawValue)")
            }
            #expect(await fixture.model.state == before)
        }

        @Test func malformedArgumentsDoNotChangeWorkspace() async throws {
            let fixture = try await Fixture()
            let before = await fixture.model.state
            let badID = await fixture.request(.workspaceTabSelect, ["tab_id": .string("not-a-uuid")])
            #expect(badID == .error(.init(code: .invalidParams)))
            let badPanel = await fixture.request(.workspacePanelSet, [
                "project_id": Self.projectField, "open": .bool(true), "width": .string("wide"),
            ])
            #expect(badPanel == .error(.init(code: .invalidParams)))
            #expect(await fixture.model.state == before)
        }

        private actor Model {
            private(set) var state = WorkspaceState(
                projects: [.init(id: project, name: "Docs", cwd: URL(fileURLWithPath: "/tmp/docs"), color: .named("blue"))],
                tabs: [project: [.init(
                    id: firstTab, project: project, content: .file(.init(rawValue: "guide.md")), hasUnsavedEdits: true
                )]],
                theme: light, themes: [light, dark]
            )

            func send(_ command: WorkspaceCommand) { _ = reduce(&state, command) }
        }

        private struct Fixture {
            let model = Model()
            let harness: ControlRouter.Connection
            let tab: ControlRouter.Connection

            init() async throws {
                let harnessToken = "workspace-test-harness"
                let tokens = TokenStore(harnessToken: harnessToken)
                let tabToken = try await tokens.mint(for: firstTab)
                let authorizer = Authorizer { token in
                    let credential = TokenStore.Credential(token)
                    let scope = await tokens.resolve(credential: credential)
                    return .init(scope: scope, isActive: { await tokens.resolve(credential: credential) == scope })
                }
                let send: @Sendable (WorkspaceCommand) async -> Void = { [model] in await model.send($0) }
                var handlers = WorkspaceMethods.handlers(send: send)
                handlers.merge(ThemeMethods.handlers(send: send)) { first, _ in first }
                let registry = MethodRegistry(harnessEnabled: tokens.harnessEnabled, handlers: handlers)
                let router = ControlRouter(authorizer: authorizer, registry: registry)
                harness = try await Self.connect(router, token: harnessToken, capability: "harness")
                tab = try await Self.connect(router, token: tabToken.rawValue, capability: "tab")
            }

            func call(_ method: ControlMethod, _ params: [String: JSONRPC.Value]? = nil) async throws {
                let outcome = await request(method, params)
                try #require(outcome == .result(.null), "\(method.rawValue)")
            }

            func request(
                _ method: ControlMethod, _ params: [String: JSONRPC.Value]?,
                key: String = UUID().uuidString, retry: Bool = false, connection: ControlRouter.Connection? = nil
            ) async -> JSONRPC.Response.Outcome {
                await (connection ?? harness).route(.init(
                    id: .integer(1), method: method.rawValue, params: params.map(JSONRPC.Value.object),
                    op: .init(client: "tests", key: key, retry: retry)
                )).outcome
            }

            private static func connect(
                _ router: ControlRouter, token: String, capability: String
            ) async throws -> ControlRouter.Connection {
                let connection = router.makeConnection()
                let reply = await connection.route(.init(id: .integer(0), method: ControlProtocol.helloMethod, params: .object([
                    "protocol": .integer(Int64(ControlProtocol.version)), "client": .string("tests"), "token": .string(token),
                ])))
                guard case .result(.object(let fields)) = reply.outcome else {
                    throw JSONRPC.RPCError(code: .unauthenticated)
                }
                try #require(fields["capabilities"] == .array([.string(capability)]))
                return connection
            }
        }
    }
}
