import Foundation

public struct ControlRouter: Sendable {
    private let authorizer: Authorizer
    private let registry: MethodRegistry
    private let ledger = OperationLedger()
    private let instance = UUID().uuidString

    public init(authorizer: Authorizer, registry: MethodRegistry = .init()) {
        self.authorizer = authorizer
        self.registry = registry
    }

    public func makeConnection() -> Connection {
        Connection(router: self)
    }

    public actor Connection {
        private enum Session {
            case awaitingHello
            case negotiating
            case established(Authorizer.Grant?)
        }

        private let router: ControlRouter
        private var session = Session.awaitingHello

        fileprivate init(router: ControlRouter) {
            self.router = router
        }

        public func route(_ request: JSONRPC.Request) async -> JSONRPC.Response {
            let outcome: JSONRPC.Response.Outcome
            do {
                let value = if request.method == ControlProtocol.helloMethod {
                    try await hello(request.params)
                } else {
                    try await dispatch(request)
                }
                outcome = .result(value)
            } catch let error as JSONRPC.RPCError {
                outcome = .error(error)
            } catch {
                outcome = .error(.init(code: .internalError))
            }
            return JSONRPC.Response(id: request.id, outcome: outcome)
        }

        private func hello(_ params: JSONRPC.Value?) async throws -> JSONRPC.Value {
            guard case .awaitingHello = session else { throw JSONRPC.RPCError(code: .invalidRequest) }
            guard case .object(let fields) = params,
                  case .integer(let version) = fields["protocol"],
                  case .string = fields["client"] else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            let token: String?
            switch fields["token"] {
            case .none, .null: token = nil
            case .string(let value): token = value
            default: throw JSONRPC.RPCError(code: .invalidParams)
            }
            guard version == ControlProtocol.version else { throw JSONRPC.RPCError(code: .unsupportedProtocol) }

            session = .negotiating
            let grant = await router.authorizer.authenticate(token: token)
            session = .established(grant)
            let capabilities = grant?.scope.capability.map { [JSONRPC.Value.string($0.rawValue)] } ?? []
            return .object(["protocol": .integer(version), "instance": .string(router.instance), "capabilities": .array(capabilities)])
        }

        private func dispatch(_ request: JSONRPC.Request) async throws -> JSONRPC.Value {
            guard case .established(let grant) = session else {
                throw JSONRPC.RPCError(code: .unauthenticated)
            }
            let scope = try await router.authorizer.activeScope(for: grant)
            guard let method = ControlMethod(rawValue: request.method), let entry = ToolCatalog.entry(for: method) else {
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            guard scope.capability == entry.capability else { throw JSONRPC.RPCError(code: .forbidden) }
            guard let handler = router.registry.handler(for: method) else {
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            switch entry.operation {
            case .readOnly:
                return try await handler(method, request.params, scope)
            case .keyed:
                guard let op = request.op, !op.client.isEmpty, !op.key.isEmpty else {
                    throw JSONRPC.RPCError(code: .invalidParams)
                }
                return try await router.ledger.perform(op, in: scope, payload: .init(method: method, params: request.params)) {
                    try await handler(method, request.params, scope)
                }
            }
        }
    }
}
