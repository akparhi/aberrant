public enum TodoSourceState: Equatable, Sendable {
    case loading
    case empty
    case unsupported
    case unavailable
    case ambiguous
    case available(TodoList)
}

public protocol TodoSource: Sendable {
    func updates(for tabID: TabID) async -> AsyncStream<TodoSourceState>
}

public struct FakeTodoSource: TodoSource {
    private let states: [TabID: TodoSourceState]

    public init(states: [TabID: TodoSourceState]) {
        self.states = states
    }

    public func updates(for tabID: TabID) async -> AsyncStream<TodoSourceState> {
        let state = states[tabID] ?? .unavailable
        return AsyncStream { continuation in
            continuation.yield(state)
            continuation.finish()
        }
    }
}
