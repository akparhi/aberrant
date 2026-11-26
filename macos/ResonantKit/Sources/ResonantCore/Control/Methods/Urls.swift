import Foundation

public enum UrlsMethods {
    /// Open web pages and local documents in the system browser, including file URLs.
    public static func handlers(
        openInBrowser: @escaping @Sendable (URL) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.browserOpen: { _, params, scope in
            guard case .tab = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            guard case .object(let fields) = params, fields.count == 1,
                  case .string(let value) = fields["url"], let url = URL(string: value),
                  isBrowserURL(url) else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            try await openInBrowser(url)
            return .null
        }]
    }

    private static func isBrowserURL(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https":
            return url.host?.isEmpty == false
        case "file":
            let host = url.host?.lowercased() ?? ""
            return (host.isEmpty || host == "localhost") && url.path.hasPrefix("/")
        default:
            return false
        }
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
