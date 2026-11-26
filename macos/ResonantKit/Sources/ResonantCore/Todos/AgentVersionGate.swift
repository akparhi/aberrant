public enum TodoAgent: Hashable, Sendable {
    case claude, codex
}

public enum TodoAdapter: Equatable, Sendable {
    case taskFiles, transcript, codexPlan
}

/// Maps an agent version to the adapters known to work for it. Only versions with recorded
/// fixtures are listed; anything else is unsupported rather than guessed.
public struct AgentVersionGate: Sendable {
    public static let recorded = AgentVersionGate(known: [
        .claude: ["2.1.332": [.taskFiles, .transcript]],
        .codex: ["0.172.0": [.codexPlan]],
    ])

    private let known: [TodoAgent: [String: [TodoAdapter]]]

    public init(known: [TodoAgent: [String: [TodoAdapter]]]) {
        self.known = known
    }

    /// Empty for an unknown or missing version.
    public func adapters(for agent: TodoAgent, version: String?) -> [TodoAdapter] {
        version.flatMap { known[agent]?[$0] } ?? []
    }

    /// `.unsupported` when no adapter is known; nil when the version may proceed.
    public func blockedState(for agent: TodoAgent, version: String?) -> TodoSourceState? {
        adapters(for: agent, version: version).isEmpty ? .unsupported : nil
    }
}
