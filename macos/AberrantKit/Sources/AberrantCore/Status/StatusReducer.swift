public func reduce(_ activity: Activity, _ signal: StatusSignal, visible: Bool) -> Activity {
    let subagents = activity.subagents
    switch signal {
    case .promptSubmitted:
        return Activity(status: .working, unread: activity.unread, subagents: subagents)
    // Subagent tool calls arrive under the parent session, so they must not reopen an ended turn.
    case .toolStarted, .progress(true):
        return Activity(status: .working, unread: activity.unread, subagents: subagents, turnEnded: activity.turnEnded)
    case .needsInput:
        return Activity(
            status: .needsInput, unread: activity.unread || !visible, subagents: subagents, turnEnded: activity.turnEnded)
    case .turnFinished where subagents > 0:
        return Activity(status: .working, unread: activity.unread, subagents: subagents, turnEnded: true)
    case .turnFinished:
        return Activity(unread: activity.unread || !visible)
    case .subagentStarted:
        var next = activity
        next.subagents += 1
        if next.status == .idle { next.status = .working }
        return next
    case .subagentStopped:
        var next = activity
        next.subagents = max(0, subagents - 1)
        guard next.subagents == 0, activity.turnEnded else { return next }
        return reduce(next, .turnFinished, visible: visible)
    case .interrupted, .processExited, .progress(false):
        return Activity(unread: activity.unread)
    case .bell, .viewed:
        var next = activity
        next.unread = signal == .bell && (activity.unread || !visible)
        return next
    case .setStatus(let status, let detail):
        return Activity(
            status: status, unread: activity.unread || (status == .needsInput && !visible), detail: detail,
            subagents: subagents)
    }
}

extension TerminalSession {
    var effectiveStatus: AgentStatus {
        agents.map(\.activity.status).max() ?? passive.status
    }

    mutating func applyPassiveSignal(_ signal: StatusSignal, visible: Bool) {
        guard agents.isEmpty else { return }
        passive = reduce(passive, signal, visible: visible)
    }
}
