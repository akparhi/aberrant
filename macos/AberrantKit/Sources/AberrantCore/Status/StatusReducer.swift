public func reduce(_ activity: Activity, _ signal: StatusSignal, visible: Bool) -> Activity {
    switch signal {
    case .promptSubmitted, .toolStarted, .progress(true):
        return Activity(status: .working, unread: activity.unread)
    case .needsInput:
        return Activity(status: .needsInput, unread: activity.unread || !visible)
    case .turnFinished:
        return Activity(unread: activity.unread || !visible)
    case .processExited, .progress(false):
        return Activity(unread: activity.unread)
    case .bell, .viewed:
        var next = activity
        next.unread = signal == .bell && (activity.unread || !visible)
        return next
    case .setStatus(let status, let detail):
        return Activity(status: status, unread: activity.unread || (status == .needsInput && !visible), detail: detail)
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
