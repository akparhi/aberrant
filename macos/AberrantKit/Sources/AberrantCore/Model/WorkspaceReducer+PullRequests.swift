func reducePullRequests(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .linkPullRequest(let tab, let link):
        updatePullRequests(&state, tab) { $0.linkPullRequest(link) }
    case .unlinkPullRequest(let tab, let ref, let byUser):
        updatePullRequests(&state, tab) { session in
            session.pullRequests.removeAll { $0.ref == ref }
            if byUser { session.dismissedPullRequests.insert(ref) }
        }
    case .syncBranchLinks(let tab, let links):
        updatePullRequests(&state, tab) { $0.syncBranchLinks(links) }
    default:
        []
    }
}

public func projectPullRequests(_ tabs: [Tab]) -> [PullRequestRef] {
    var seen: Set<PullRequestRef> = []
    return tabs.flatMap { tab -> [PullRequestRef] in
        guard case .terminal(let session) = tab.content else { return [] }
        return session.pullRequests.map(\.ref).filter { seen.insert($0).inserted }
    }
}

private func updatePullRequests(
    _ state: inout WorkspaceState, _ id: TabID, update: (inout TerminalSession) -> Void
) -> [Effect] {
    for (project, tabs) in state.tabs {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { continue }
        guard case .terminal(var session) = tabs[index].content else { return [] }
        update(&session)
        guard tabs[index].content != .terminal(session) else { return [] }
        state.tabs[project]?[index].content = .terminal(session)
        return [.persist]
    }
    return []
}

extension TerminalSession {
    fileprivate mutating func linkPullRequest(_ link: PullRequestLink) {
        if link.source == .branch {
            guard !dismissedPullRequests.contains(link.ref) else { return }
        } else {
            dismissedPullRequests.remove(link.ref)
        }

        if let index = pullRequests.firstIndex(where: { $0.ref == link.ref }) {
            if pullRequests[index].source == .branch && link.source != .branch {
                pullRequests[index] = link
            }
        } else {
            pullRequests.append(link)
        }
    }

    fileprivate mutating func syncBranchLinks(_ links: [PullRequestLink]) {
        let explicit = pullRequests.filter { $0.source != .branch }
        var seen = dismissedPullRequests.union(explicit.map(\.ref))
        let branch = links.filter { $0.source == .branch && seen.insert($0.ref).inserted }
        if branch != pullRequests.filter({ $0.source == .branch }) {
            pullRequests = explicit + branch
        }
    }
}
