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

    public init(status: AgentStatus = .idle, unread: Bool = false, detail: String? = nil) {
        self.status = status
        self.unread = unread
        self.detail = detail
    }
}
