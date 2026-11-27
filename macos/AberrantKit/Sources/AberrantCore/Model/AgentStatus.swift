public enum AgentStatus: Int, Comparable, Codable, Sendable {
    case idle
    case working
    case needsInput

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct Activity: Equatable, Sendable {
    public var status: AgentStatus
    public var unread: Bool
    public var detail: String?
    /// Subagents started and not yet stopped; a turn that ends while any run stays working.
    public var subagents: Int
    /// The main turn ended while subagents still ran, so the last one to stop ends the work.
    public var turnEnded: Bool

    public init(status: AgentStatus = .idle, unread: Bool = false, detail: String? = nil, subagents: Int = 0, turnEnded: Bool = false) {
        self.status = status
        self.unread = unread
        self.detail = detail
        self.subagents = subagents
        self.turnEnded = turnEnded
    }
}
