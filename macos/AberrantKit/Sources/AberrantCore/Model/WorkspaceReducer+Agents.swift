func reduceAgents(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .agentEvent(let tab, let event):
        updateTerminal(&state, tab) { session, _ in
            switch event {
            case .started(let instance), .cleared(let instance):
                session.start(instance)
            case .ended(let key, let generation):
                session.agents.removeAll { $0.key == key && $0.generation == generation }
            }
        }
    case .signal(let tab, let key, let signal):
        updateTerminal(&state, tab) { session, visible in
            session.apply(signal, from: key, visible: visible)
        }
    case .setTerminalTitle(let tab, let title):
        let agent = TerminalTitle.agent(title)
        // A title with nothing readable keeps the last one, as cmux does.
        guard let title = TerminalTitle.clean(title) else { break }
        updateTerminal(&state, tab) { session, _ in
            session.terminalTitle = title
            session.titleAgent = agent
        }
    default:
        break
    }
    return []
}

/// Applies a decoded hook to its authorized tab, checking session identity at the point of mutation.
public func reduce(_ state: inout WorkspaceState, tab: TabID, hook event: HookEvents.Event) {
    updateTerminal(&state, tab) { session, visible in
        switch event {
        case .started(let instance), .cleared(let instance):
            session.start(instance)
        case .signal(let key, let sessionID, let signal):
            guard session.agents.contains(where: { $0.key == key && $0.sessionID == sessionID }) else { return }
            session.apply(signal, from: key, visible: visible)
        case .ended(let key, let sessionID):
            session.agents.removeAll { $0.key == key && $0.sessionID == sessionID }
        }
    }
}

public func projectStatus(_ tabs: [Tab]) -> AgentStatus {
    tabs.compactMap { tab -> AgentStatus? in
        guard case .terminal(let session) = tab.content else { return nil }
        return session.effectiveStatus
    }.max() ?? .idle
}

extension TerminalSession {
    public func foregroundAgent(matching key: AgentKey? = nil) -> AgentInstance? {
        if let key { return agents.first { $0.key == key } }
        return agents.count == 1 ? agents.first : nil
    }

    /// A start that keeps the session id is a compact: the same instance moves to a new generation mid-turn or between turns,
    /// so its activity carries over.
    fileprivate mutating func start(_ instance: AgentInstance) {
        let index = agents.firstIndex { $0.key == instance.key }
        let current = index.map { agents[$0] }
        let generation = current?.generation ?? 0
        guard instance.generation == 0 || instance.generation > generation else { return }
        var next = instance
        if next.generation == 0 {
            guard generation < Int.max else { return }
            next.generation = generation + 1
        }
        if let current, current.sessionID == instance.sessionID {
            next.activity = current.activity
        }
        if let index {
            agents[index] = next
        } else {
            agents.append(next)
        }
    }

    fileprivate mutating func apply(_ signal: StatusSignal, from key: AgentKey?, visible: Bool) {
        if let key, let index = agents.firstIndex(where: { $0.key == key }) {
            guard !agents[index].isLeftover(signal) else { return }
            if signal == .processExited {
                agents.remove(at: index)
            } else {
                agents[index].activity = reduce(agents[index].activity, signal, visible: visible)
            }
        } else if key != nil {
            // An agent no hook attached, such as Codex with its hook untrusted, reports set_status for the tab alone.
            if case .setStatus = signal { applyPassiveSignal(signal, visible: visible) }
        } else if signal == .viewed {
            passive = reduce(passive, signal, visible: visible)
            for index in agents.indices {
                agents[index].activity = reduce(agents[index].activity, signal, visible: visible)
            }
        } else if case .setStatus = signal, !agents.isEmpty {
            // A set_status with no agent key, as from `aberrant status set`, cannot tell the tab's agents apart.
            for index in agents.indices {
                agents[index].activity = reduce(agents[index].activity, signal, visible: visible)
            }
        } else {
            applyPassiveSignal(signal, visible: visible)
        }
    }
}

extension AgentInstance {
    /// Claude's UserPromptSubmit hook runs before every turn, so a Claude Stop with no turn open belongs to an
    /// earlier generation, such as the turn before a compact. Codex reports only turn ends, so it never qualifies.
    fileprivate func isLeftover(_ signal: StatusSignal) -> Bool {
        signal == .turnFinished && agent == "claude" && activity.status == .idle
    }
}

private func updateTerminal(
    _ state: inout WorkspaceState, _ id: TabID, update: (inout TerminalSession, Bool) -> Void
) {
    for (project, tabs) in state.tabs {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { continue }
        guard case .terminal(var session) = tabs[index].content else { return }
        update(&session, state.selectedProject == project && state.selectedTab[project] == id)
        if tabs[index].content != .terminal(session) {
            state.tabs[project]?[index].content = .terminal(session)
        }
        return
    }
}
