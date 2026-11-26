public struct AgentKey: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct AgentInstance: Equatable, Sendable {
    public let key: AgentKey
    public let agent: String
    public var generation: Int
    public var sessionID: String?
    public var taskList: String?
    public var transcriptPath: String?
    public var version: String?
    public var activity: Activity

    public init(
        key: AgentKey,
        agent: String,
        generation: Int = 0,
        sessionID: String? = nil,
        taskList: String? = nil,
        transcriptPath: String? = nil,
        version: String? = nil,
        activity: Activity = Activity()
    ) {
        self.key = key
        self.agent = agent
        self.generation = generation
        self.sessionID = sessionID
        self.taskList = taskList
        self.transcriptPath = transcriptPath
        self.version = version
        self.activity = activity
    }
}

public enum AgentEvent: Equatable, Sendable {
    case started(AgentInstance)
    case cleared(AgentInstance)
    case ended(AgentKey, generation: Int)
}
