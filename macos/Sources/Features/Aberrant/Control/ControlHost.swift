import AberrantCore

final class ControlHost {
    private let server: ControlSocketServer

    init(paths: AberrantPaths, tokens: TokenStore, handlers: [ControlMethod: MethodRegistry.Handler]) throws {
        let authorizer = Authorizer { token in
            guard let credential = TokenStore.Credential(token) else { return nil }
            let scope = await tokens.resolve(credential: credential)
            guard scope.capability != nil else { return nil }
            return Authorizer.Grant(scope: scope) { await tokens.resolve(credential: credential) == scope }
        }
        let registry = MethodRegistry(harnessEnabled: tokens.harnessEnabled, handlers: handlers)
        let router = ControlRouter(authorizer: authorizer, registry: registry)
        server = try ControlSocketServer(socketPath: paths.socket.path) {
            let connection = router.makeConnection()
            return { request in await connection.route(request).outcome }
        }
    }

    func stop() {
        server.stop()
    }
}
