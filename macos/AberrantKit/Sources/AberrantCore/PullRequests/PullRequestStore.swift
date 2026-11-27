public actor PullRequestStore {
    public struct State: Sendable {
        public let pullRequest: PullRequest
        fileprivate let newerPullRequest: PullRequest?

        public var movedHeadSHA: String? { newerPullRequest?.headSHA }
    }

    private let ref: PullRequestRef
    private let cachedPullRequest: @Sendable (PullRequestRef) async -> PullRequest?
    private let revalidate: @Sendable (PullRequestRef) async throws -> PullRequest
    private let now: @Sendable () -> ContinuousClock.Instant
    private var lastRevalidation: ContinuousClock.Instant?
    private var isRevalidating = false

    public private(set) var state: State?

    /// Use a cache-only reader for `cachedPullRequest` and the service's conditional read for `revalidate`.
    public init(
        ref: PullRequestRef,
        cachedPullRequest: @escaping @Sendable (PullRequestRef) async -> PullRequest? = { _ in nil },
        revalidate: @escaping @Sendable (PullRequestRef) async throws -> PullRequest,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.ref = ref
        self.cachedPullRequest = cachedPullRequest
        self.revalidate = revalidate
        self.now = now
    }

    /// Loads cached data for first paint. A cache miss falls back to revalidation.
    public func load() async throws {
        guard state == nil else { return }
        let cached = await cachedPullRequest(ref)
        guard state == nil else { return }
        if let cached {
            state = State(pullRequest: cached, newerPullRequest: nil)
        } else {
            try await refresh()
        }
    }

    /// Revalidates on focus or refresh. Overlapping requests and attempts within 30 seconds are skipped.
    public func refresh() async throws {
        guard !isRevalidating else { return }
        let startedAt = now()
        if let lastRevalidation, lastRevalidation.duration(to: startedAt) < .seconds(30) { return }
        lastRevalidation = startedAt
        isRevalidating = true
        defer { isRevalidating = false }

        let latest = try await revalidate(ref)
        if let pinned = state?.pullRequest, pinned.headSHA != latest.headSHA {
            state = State(pullRequest: pinned, newerPullRequest: latest)
        } else {
            state = State(pullRequest: latest, newerPullRequest: nil)
        }
    }

    public func loadNewCommits() {
        guard let newer = state?.newerPullRequest else { return }
        state = State(pullRequest: newer, newerPullRequest: nil)
    }
}
