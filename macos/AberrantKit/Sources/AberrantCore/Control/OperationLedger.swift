actor OperationLedger {
    private enum Scope: Hashable {
        case tab(TabID)
        case harness
    }

    struct Payload: Equatable, Sendable {
        let method: ControlMethod
        let params: JSONRPC.Value?
    }

    private struct Entry {
        let key: OperationKey.Identity
        let payload: Payload
        let task: Task<JSONRPC.Value, any Error>
        var expiresAt: ContinuousClock.Instant?

        func hasExpired(at now: ContinuousClock.Instant) -> Bool {
            expiresAt.map { $0 <= now } ?? false
        }
    }

    private let clock = ContinuousClock()
    private var nextSweep: ContinuousClock.Instant?
    private var entries: [Scope: [Entry]] = [:]

    func perform(
        _ op: OperationKey,
        in scope: ControlScope,
        payload: Payload,
        execute: @escaping @Sendable () async throws -> JSONRPC.Value
    ) async throws -> JSONRPC.Value {
        let scope: Scope = switch scope {
        case .none: throw JSONRPC.RPCError(code: .unauthenticated)
        case .tab(let tab): .tab(tab)
        case .harness: .harness
        }
        let now = clock.now
        if nextSweep.map({ $0 <= now }) ?? true {
            entries = entries.compactMapValues { bucket in
                let live = bucket.filter { !$0.hasExpired(at: now) }
                return live.isEmpty ? nil : live
            }
            nextSweep = now.advanced(by: ControlProtocol.operationRetention)
        }
        entries[scope]?.removeAll { $0.hasExpired(at: now) }

        let key = op.identity
        if let prior = entries[scope]?.first(where: { $0.key == key }) {
            guard prior.payload == payload else { throw JSONRPC.RPCError(code: .keyReused) }
            return try await prior.task.value
        }
        guard !op.isRetry else { throw JSONRPC.RPCError(code: .operationExpired) }

        if entries[scope]?.count == ControlProtocol.operationLedgerCapacity {
            // Eviction cannot make an operation that is still running eligible for dispatch again.
            guard let oldestCompleted = entries[scope]?.firstIndex(where: { $0.expiresAt != nil }) else {
                throw JSONRPC.RPCError(code: .unavailable)
            }
            entries[scope]?.remove(at: oldestCompleted)
        }

        // The operation outlives a timed-out or disconnected waiter.
        let task = Task {
            defer { complete(key, in: scope) }
            return try await execute()
        }
        entries[scope, default: []].append(Entry(key: key, payload: payload, task: task))
        return try await task.value
    }

    private func complete(_ key: OperationKey.Identity, in scope: Scope) {
        guard let index = entries[scope]?.firstIndex(where: { $0.key == key }) else { return }
        entries[scope]?[index].expiresAt = clock.now.advanced(by: ControlProtocol.operationRetention)
    }
}
