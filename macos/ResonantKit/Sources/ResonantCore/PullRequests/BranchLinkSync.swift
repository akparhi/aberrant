import Foundation

public actor BranchLinkSync {
    private struct Head: Equatable, Sendable {
        let host: String
        let repo: String
        let branch: String

        init?(worktree: GitWorktree) {
            guard let branch = worktree.branch, let remote = worktree.remoteURL else { return nil }
            let address = remote.contains("://") ? remote : Self.sshAddress(remote)
            guard let components = URLComponents(string: address),
                  let scheme = components.scheme, ["https", "http", "ssh", "git"].contains(scheme),
                  let host = components.host?.lowercased(), !host.isEmpty,
                  components.query == nil, components.fragment == nil else { return nil }
            let path = components.path.split(separator: "/")
            guard path.count == 2 else { return nil }
            let owner = path[0]
            let name = path[1].hasSuffix(".git") ? path[1].dropLast(4) : path[1]
            guard owner.wholeMatch(of: /[A-Za-z0-9-]+/) != nil,
                  name.wholeMatch(of: /[A-Za-z0-9_.-]+/) != nil,
                  name != ".", name != ".." else { return nil }
            self.host = host
            self.repo = "\(owner)/\(name)"
            self.branch = branch
        }

        private static func sshAddress(_ remote: String) -> String {
            let parts = remote.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, !parts[0].contains("/"), !parts[1].hasPrefix("/") else { return "" }
            return "ssh://\(parts[0])/\(parts[1])"
        }

        func link(_ summary: PullRequestSummary) -> PullRequestLink? {
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.path = "/\(repo)/pull/\(summary.ref.number)"
            guard let url = components.url else { return nil }
            return PullRequestLink(ref: summary.ref, url: url, source: .branch)
        }
    }

    private struct Lookup {
        let head: Head
        let started: ContinuousClock.Instant
        let links: Task<[PullRequestLink], Error>
    }

    private struct Session {
        var revision: UUID
        var lookup: Lookup?
    }

    private let git: any GitService
    private let pullRequests: any PullRequestService
    private let allowedHosts: Set<String>
    private let now: @Sendable () -> ContinuousClock.Instant
    private var sessions: [TabID: Session] = [:]

    public init(
        git: any GitService,
        pullRequests: any PullRequestService,
        allowedHosts: Set<String> = ["github.com"],
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }
    ) {
        self.git = git
        self.pullRequests = pullRequests
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
        self.now = now
    }

    /// Call on directory, HEAD, or selection changes with the focused surface's directory.
    /// A different head inside the cooldown clears old links; the next eligible event can link it.
    public func refresh(tab: TabID, directory: URL?) async throws -> WorkspaceCommand? {
        try Task.checkCancellation()
        let revision = UUID()
        sessions[tab] = Session(revision: revision, lookup: sessions[tab]?.lookup)
        let worktree: GitWorktree? = if let directory { try await git.worktree(containing: directory) } else { nil }
        try Task.checkCancellation()
        guard sessions[tab]?.revision == revision else { return nil }
        guard let head = worktree.flatMap(Head.init), allowedHosts.contains(head.host) else {
            return .syncBranchLinks(tab, [])
        }

        let time = now()
        let lookup: Lookup
        if let previous = sessions[tab]?.lookup, time < previous.started + .seconds(30) {
            guard previous.head == head else { return .syncBranchLinks(tab, []) }
            lookup = previous
        } else {
            let links = Task { [pullRequests] in
                try await pullRequests.pullRequests(host: head.host, repo: head.repo, headBranch: head.branch)
                    .compactMap(head.link)
            }
            lookup = Lookup(head: head, started: time, links: links)
            sessions[tab]?.lookup = lookup
        }
        let result = await lookup.links.result
        try Task.checkCancellation()
        guard sessions[tab]?.revision == revision else { return nil }
        return .syncBranchLinks(tab, try result.get())
    }

    /// Call when the tab closes to discard its cooldown and suppress outstanding results.
    public func remove(tab: TabID) {
        sessions.removeValue(forKey: tab)?.lookup?.links.cancel()
    }
}
