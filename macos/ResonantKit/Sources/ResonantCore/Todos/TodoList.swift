public enum TodoStatus: String, Codable, Sendable {
    case pending
    case inProgress = "in_progress"
    case completed
}

public struct TodoItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let activeText: String?
    public let status: TodoStatus
    public let parentID: String?
    public let blockedBy: [String]

    public init(
        id: String,
        text: String,
        activeText: String? = nil,
        status: TodoStatus,
        parentID: String? = nil,
        blockedBy: [String] = []
    ) {
        self.id = id
        self.text = text
        self.activeText = activeText
        self.status = status
        self.parentID = parentID
        self.blockedBy = blockedBy
    }
}

public struct TodoList: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case published, claude, codex

        public var label: String {
            switch self {
            case .published: "Published by the agent"
            case .claude: "Claude Code tasks"
            case .codex: "Codex plan"
            }
        }
    }

    public let source: Source
    public let items: [TodoItem]

    public init(source: Source, items: [TodoItem]) {
        self.source = source
        self.items = items
    }
}
