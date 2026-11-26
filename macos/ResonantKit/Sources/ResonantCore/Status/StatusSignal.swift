public enum StatusSignal: Equatable, Sendable {
    case promptSubmitted
    case toolStarted
    case needsInput
    case turnFinished
    case processExited
    case progress(Bool)
    case bell
    case viewed
    case setStatus(AgentStatus, detail: String?)
}

public func reduce(_ activity: Activity, _ signal: StatusSignal, visible: Bool) -> Activity {
    activity
}
