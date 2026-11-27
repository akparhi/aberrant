/// A session that may belong to a tab, with how aberrant learned of it.
public struct SessionClaim: Equatable, Sendable {
    public enum Mapping: Equatable, Sendable {
        case hook, pid
    }

    public let sessionID: String
    /// The `CLAUDE_CODE_TASK_LIST_ID` the hook reported, when set.
    public let taskListID: String?
    public let directory: String
    public let mapping: Mapping

    public init(sessionID: String, taskListID: String? = nil, directory: String, mapping: Mapping) {
        self.sessionID = sessionID
        self.taskListID = taskListID
        self.directory = directory
        self.mapping = mapping
    }

    /// Two sessions reporting the same task list id share one directory.
    public var taskDirectoryName: String { taskListID ?? sessionID }
}

public enum SessionIdentity: Equatable, Sendable {
    case mapped(sessionID: String, taskDirectoryName: String)
    case ambiguous
    case unavailable

    /// A watcher may open only for `.mapped`. The working directory alone is never a mapping:
    /// sessions that cannot be told apart resolve to `.ambiguous`, and nothing is guessed.
    public static func resolve(_ claims: [SessionClaim]) -> SessionIdentity {
        let hooked = claims.filter { $0.mapping == .hook }
        let candidates = hooked.isEmpty ? claims : hooked
        guard let first = candidates.first else { return .unavailable }
        guard candidates.count == 1 else { return .ambiguous }
        return .mapped(sessionID: first.sessionID, taskDirectoryName: first.taskDirectoryName)
    }

    /// The panel state for an identity that cannot open a watcher; nil when mapped.
    public var blockedState: TodoSourceState? {
        switch self {
        case .mapped: nil
        case .ambiguous: .ambiguous
        case .unavailable: .unavailable
        }
    }
}
