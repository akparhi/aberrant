import os
import ResonantCore
import Testing

@Suite struct PullRequestStoreTests {
    private let cached = PullRequestFixtures.open.pullRequest
    private let clock = OSAllocatedUnfairLock(initialState: ContinuousClock.now)

    @Test func showsCachedDataBeforeRevalidatingAndThrottlesFocus() async throws {
        let updated = revision(body: "Updated description")
        let remote = Remote(result: .success(updated))
        let store = makeStore(remote: remote, cached: cached)

        try await store.load()
        #expect(await store.state?.pullRequest == cached)
        #expect(await remote.requests.isEmpty)

        try await store.refresh()
        #expect(await store.state?.pullRequest == updated)
        #expect(await store.state?.movedHeadSHA == nil)

        advance(by: .seconds(29))
        try await store.refresh()
        #expect(await remote.requests == [cached.summary.ref])

        advance(by: .seconds(1))
        try await store.refresh()
        #expect(await remote.requests == [cached.summary.ref, cached.summary.ref])
    }

    @Test func showsNewHeadWithoutReplacingPinnedDataUntilAccepted() async throws {
        let pushed = revision(body: "First push", headSHA: "c19303288899c6825bb885f7ae7e50591831ef9e")
        let latest = revision(body: "Second push", headSHA: "723932ff3073caf1f5bc1485793581fd52f641f1")
        let remote = Remote(result: .success(pushed))
        let store = makeStore(remote: remote, cached: cached)

        try await store.load()
        try await store.refresh()
        #expect(await store.state?.pullRequest == cached)
        #expect(await store.state?.movedHeadSHA == pushed.headSHA)

        await remote.respond(with: .success(latest))
        advance(by: .seconds(30))
        try await store.refresh()
        #expect(await store.state?.pullRequest == cached)
        #expect(await store.state?.movedHeadSHA == latest.headSHA)

        await store.loadNewCommits()
        #expect(await store.state?.pullRequest == latest)
        #expect(await store.state?.movedHeadSHA == nil)
        #expect(await remote.requests.count == 2)
    }

    @Test func loadsFromServiceOnCacheMiss() async throws {
        let remote = Remote(result: .success(cached))
        let store = makeStore(remote: remote, cached: nil)

        try await store.load()
        #expect(await store.state?.pullRequest == cached)
        #expect(await store.state?.movedHeadSHA == nil)
        #expect(await remote.requests == [cached.summary.ref])
    }

    @Test func failedRevalidationKeepsPinnedDataAndStillCountsTowardThrottle() async throws {
        let remote = Remote(result: .failure(.notFound))
        let store = makeStore(remote: remote, cached: cached)

        try await store.load()
        await #expect(throws: PullRequestServiceError.notFound) { try await store.refresh() }
        #expect(await store.state?.pullRequest == cached)

        let updated = revision(body: "Recovered description")
        await remote.respond(with: .success(updated))
        try await store.refresh()
        #expect(await remote.requests.count == 1)

        advance(by: .seconds(30))
        try await store.refresh()
        #expect(await store.state?.pullRequest == updated)
    }

    private func makeStore(remote: Remote, cached: PullRequest?) -> PullRequestStore {
        PullRequestStore(
            ref: self.cached.summary.ref,
            cachedPullRequest: { ref in cached?.summary.ref == ref ? cached : nil },
            revalidate: { try await remote.pullRequest($0) },
            now: { [clock] in clock.withLock { $0 } }
        )
    }

    private func advance(by elapsed: Duration) {
        clock.withLock { $0 += elapsed }
    }

    private func revision(body: String, headSHA: String? = nil) -> PullRequest {
        PullRequest(
            summary: cached.summary, body: body, headSHA: headSHA ?? cached.headSHA,
            changes: cached.changes, checks: cached.checks, mergeSettings: cached.mergeSettings
        )
    }

    private actor Remote {
        private var result: Result<PullRequest, PullRequestServiceError>
        private(set) var requests: [PullRequestRef] = []

        init(result: Result<PullRequest, PullRequestServiceError>) {
            self.result = result
        }

        func respond(with result: Result<PullRequest, PullRequestServiceError>) {
            self.result = result
        }

        func pullRequest(_ ref: PullRequestRef) throws -> PullRequest {
            requests.append(ref)
            return try result.get()
        }
    }
}
