import Foundation

public struct HelperLifecyclePolicy: Sendable {
    public enum Action: Equatable, Sendable {
        case start
        case stop
    }

    private enum State: Sendable {
        case stopped
        case connected(Set<UUID>)
        case idle(until: ContinuousClock.Instant)
    }

    private var state: State = .stopped

    public init() {}

    public var idleDeadline: ContinuousClock.Instant? {
        guard case let .idle(deadline) = state else { return nil }
        return deadline
    }

    public mutating func connect(_ client: UUID) -> Action? {
        switch state {
        case .stopped:
            state = .connected([client])
            return .start
        case .idle:
            state = .connected([client])
            return nil
        case .connected(var clients):
            clients.insert(client)
            state = .connected(clients)
            return nil
        }
    }

    public mutating func disconnect(_ client: UUID, at now: ContinuousClock.Instant) {
        guard case .connected(var clients) = state, clients.remove(client) != nil else { return }
        state = clients.isEmpty ? .idle(until: now.advanced(by: .seconds(60))) : .connected(clients)
    }

    public mutating func stopIfIdle(at now: ContinuousClock.Instant) -> Action? {
        guard let deadline = idleDeadline, now >= deadline else { return nil }
        state = .stopped
        return .stop
    }
}
