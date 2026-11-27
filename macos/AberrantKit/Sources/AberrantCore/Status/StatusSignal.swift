public enum StatusSignal: Equatable, Sendable {
    case promptSubmitted
    case toolStarted
    case needsInput
    case turnFinished
    /// The user stopped the turn, which Claude reports through no hook. See `ClaudeInterrupt`.
    case interrupted
    case subagentStarted
    case subagentStopped
    case processExited
    case progress(Bool)
    case bell
    case viewed
    case setStatus(AgentStatus, detail: String?)
}
