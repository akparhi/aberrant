import Foundation

public enum TodosMethods {
    public static func handlers(store: PublishedTodoStore) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            switch method {
            case .todosWrite:
                let payload = try decode(PublishedTodos.self, from: params)
                do { return encode(try await store.replace(payload, for: tab)) } catch {
                    throw JSONRPC.RPCError(code: .invalidParams)
                }
            case .todosUpdate:
                let change = try decode(Update.self, from: params)
                do {
                    return encode(try await store.update(id: change.id, for: tab, status: change.status, text: change.text))
                } catch {
                    throw JSONRPC.RPCError(code: .invalidParams)
                }
            case .todosGet:
                guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
                return encode(await store.list(for: tab))
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
        }
        return [.todosWrite: dispatch, .todosUpdate: dispatch, .todosGet: dispatch]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private struct Update: Decodable {
        let id: String
        let status: TodoStatus?
        let text: String?
    }

    private static func decode<T: Decodable>(_ type: T.Type, from params: JSONRPC.Value?) throws -> T {
        guard let params, let data = try? JSONEncoder().encode(params),
              let value = try? JSONDecoder().decode(type, from: data) else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        return value
    }

    /// A tab with no list gets `{"source": null, "items": []}`.
    private static func encode(_ list: TodoList?) -> JSONRPC.Value {
        let items = list?.items.map { item -> JSONRPC.Value in
            var fields: [String: JSONRPC.Value] = [
                "id": .string(item.id), "text": .string(item.text), "status": .string(item.status.rawValue),
            ]
            fields["active_text"] = item.activeText.map(JSONRPC.Value.string)
            fields["parent_id"] = item.parentID.map(JSONRPC.Value.string)
            return .object(fields)
        } ?? []
        return .object(["source": list.map { _ in .string("published") } ?? .null, "items": .array(items)])
    }
}
