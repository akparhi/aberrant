import Foundation

public enum NotesMethods {
    /// `project` resolves the caller's tab to its project. A tab that no longer exists gets `forbidden`.
    public static func handlers(
        notes: any NotesService,
        project: @escaping @Sendable (TabID) async -> ProjectID?
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.notesRead: { _, params, scope in
            let id = try await projectID(scope, project)
            guard params == nil || params == .object([:]) else { throw invalidParams }
            return try await encode { try await notes.read(projectID: id) }
        }, .notesUpdate: { _, params, scope in
            let id = try await projectID(scope, project)
            let fields = try strings(params, ["content", "base_revision"])
            return try await encode {
                try await notes.update(projectID: id, content: fields[0], baseRevision: fields[1])
            }
        }, .notesAppend: { _, params, scope in
            let id = try await projectID(scope, project)
            let fields = try strings(params, ["text"])
            // The router's operation ledger already replays a repeated key; this key only serves the service's own contract.
            return try await encode {
                try await notes.append(projectID: id, text: fields[0], operationKey: UUID().uuidString)
            }
        }]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private static let invalidParams = JSONRPC.RPCError(code: .invalidParams)

    private static func projectID(
        _ scope: ControlScope, _ resolve: @Sendable (TabID) async -> ProjectID?
    ) async throws -> ProjectID {
        guard case .tab(let tab) = scope, let id = await resolve(tab) else { throw JSONRPC.RPCError(code: .forbidden) }
        return id
    }

    private static func strings(_ params: JSONRPC.Value?, _ names: [String]) throws -> [String] {
        guard case .object(let fields) = params, Set(fields.keys) == Set(names) else { throw invalidParams }
        return try names.map {
            guard case .string(let value) = fields[$0] else { throw invalidParams }
            return value
        }
    }

    private static func encode(_ body: () async throws -> NotesSnapshot) async throws -> JSONRPC.Value {
        do {
            let snapshot = try await body()
            return .object(["content": .string(snapshot.content), "revision": .string(snapshot.revision)])
        } catch NotesError.conflict {
            throw JSONRPC.RPCError(code: .conflict)
        }
    }
}
