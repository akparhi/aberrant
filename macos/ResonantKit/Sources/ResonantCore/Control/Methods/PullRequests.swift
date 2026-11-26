import Foundation

public enum PullRequestsMethods {
    /// `pr.link` and `pr.unlink` translate to one `WorkspaceCommand`. Both answer with the tab's links
    /// as read after the command, so a repeat sees the same list. An agent's unlink is not a user
    /// dismissal, so a later branch sync may relink.
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void,
        links: @escaping @Sendable (TabID) async -> [PullRequestLink]
    ) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            switch method {
            case .prLink:
                let (ref, url) = try reference(params)
                try await send(.linkPullRequest(tab, .init(ref: ref, url: url, source: .agent)))
            case .prUnlink:
                let (ref, _) = try reference(params)
                try await send(.unlinkPullRequest(tab, ref, byUser: false))
            case .prList:
                guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            return encode(await links(tab))
        }
        return [.prLink: dispatch, .prUnlink: dispatch, .prList: dispatch]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private static func reference(_ params: JSONRPC.Value?) throws -> (PullRequestRef, URL) {
        guard case .object(let fields) = params, fields.count == 1, case .string(let text) = fields["url"],
              let ref = PullRequestRef(parsing: text),
              let url = URL(string: text).flatMap({ $0.scheme == nil ? nil : $0 })
                ?? URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)") else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        return (ref, url)
    }

    private static func encode(_ links: [PullRequestLink]) -> JSONRPC.Value {
        .object(["pull_requests": .array(links.map { link in
            .object([
                "url": .string(link.url.absoluteString), "host": .string(link.ref.host),
                "repo": .string(link.ref.repo), "number": .integer(Int64(link.ref.number)),
                "source": .string(link.source.rawValue),
            ])
        })])
    }
}
