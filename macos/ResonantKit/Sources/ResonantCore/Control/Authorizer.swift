public struct Authorizer: Sendable {
    public struct Grant: Sendable {
        public let scope: ControlScope
        fileprivate let isActive: @Sendable () async -> Bool

        /// The check must track the original credential, without retaining its plaintext.
        public init(scope: ControlScope, isActive: @escaping @Sendable () async -> Bool) {
            self.scope = scope
            self.isActive = isActive
        }
    }

    private let resolve: @Sendable (String) async -> Grant?

    public init(resolve: @escaping @Sendable (String) async -> Grant?) {
        self.resolve = resolve
    }

    func authenticate(token: String?) async -> Grant? {
        guard let token, let grant = await resolve(token), grant.scope.capability != nil else { return nil }
        return grant
    }

    func activeScope(for grant: Grant?) async throws -> ControlScope {
        guard let grant, await grant.isActive() else {
            throw JSONRPC.RPCError(code: .unauthenticated)
        }
        return grant.scope
    }
}
