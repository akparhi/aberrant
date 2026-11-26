import Foundation
import ResonantCore
import Testing

extension Methods {
    struct PullRequests {
        private static let firstTab = TabID(rawValue: UUID())
        private static let otherTab = TabID(rawValue: UUID())
        private static let url = "https://github.com/acme/app/pull/12"

        @Test func linksTwiceWithOneKeyThenUnlinksAndLists() async throws {
            let fixture = try await Fixture()
            let key = UUID().uuidString
            let first = await fixture.request(.prLink, ["url": .string(Self.url)], key: key)
            let repeated = await fixture.request(.prLink, ["url": .string(Self.url)], key: key, retry: true)
            #expect(first == repeated)
            #expect(Self.numbers(first) == [12])
            #expect(Self.numbers(await fixture.request(.prList, nil)) == [12])
            #expect(Self.numbers(await fixture.request(.prList, nil, tab: Self.otherTab)) == [])

            #expect(Self.numbers(await fixture.request(.prUnlink, ["url": .string("acme/app#12")])) == [])
            #expect(Self.numbers(await fixture.request(.prList, nil)) == [])
        }

        @Test func rejectsIssueUrlsAndHarnessCallers() async throws {
            let fixture = try await Fixture()
            #expect(await fixture.request(.prLink, ["url": .string("https://github.com/acme/app/issues/3")])
                == .error(.init(code: .invalidParams)))
            #expect(await fixture.request(.prList, nil, harness: true) == .error(.init(code: .forbidden)))
        }

        private static func numbers(_ outcome: JSONRPC.Response.Outcome) -> [Int64] {
            guard case .result(.object(let fields)) = outcome, case .array(let items)? = fields["pull_requests"] else {
                return [-1]
            }
            return items.compactMap { item in
                guard case .object(let object) = item, case .integer(let number)? = object["number"] else { return nil }
                return number
            }
        }

        /// Stands in for the reducer: one link per ref, per tab.
        private actor Model {
            private var byTab: [TabID: [PullRequestLink]] = [:]

            func send(_ command: WorkspaceCommand) {
                switch command {
                case .linkPullRequest(let tab, let link):
                    if !(byTab[tab] ?? []).contains(where: { $0.ref == link.ref }) { byTab[tab, default: []].append(link) }
                case .unlinkPullRequest(let tab, let ref, _):
                    byTab[tab]?.removeAll { $0.ref == ref }
                default: break
                }
            }

            func links(_ tab: TabID) -> [PullRequestLink] { byTab[tab] ?? [] }
        }

        private struct Fixture {
            let harness: ControlRouter.Connection
            let tabs: [TabID: ControlRouter.Connection]

            init() async throws {
                let harnessToken = "pr-test-harness"
                let tokens = TokenStore(harnessToken: harnessToken)
                let authorizer = Authorizer { token in
                    let credential = TokenStore.Credential(token)
                    let scope = await tokens.resolve(credential: credential)
                    return .init(scope: scope, isActive: { await tokens.resolve(credential: credential) == scope })
                }
                let model = Model()
                let handlers = PullRequestsMethods.handlers(
                    send: { await model.send($0) }, links: { await model.links($0) }
                )
                let router = ControlRouter(
                    authorizer: authorizer, registry: MethodRegistry(harnessEnabled: tokens.harnessEnabled, handlers: handlers)
                )
                harness = try await Self.connect(router, token: harnessToken)
                var tabs: [TabID: ControlRouter.Connection] = [:]
                for tab in [firstTab, otherTab] {
                    tabs[tab] = try await Self.connect(router, token: try await tokens.mint(for: tab).rawValue)
                }
                self.tabs = tabs
            }

            func request(
                _ method: ControlMethod, _ params: [String: JSONRPC.Value]?, key: String = UUID().uuidString,
                retry: Bool = false, tab: TabID = firstTab, harness useHarness: Bool = false
            ) async -> JSONRPC.Response.Outcome {
                let connection = useHarness ? harness : tabs[tab]!
                return await connection.route(.init(
                    id: .integer(1), method: method.rawValue, params: params.map(JSONRPC.Value.object),
                    op: .init(client: "tests", key: key, retry: retry)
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
