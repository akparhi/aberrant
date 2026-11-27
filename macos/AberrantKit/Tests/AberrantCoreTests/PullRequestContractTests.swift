import AberrantCore
import Testing

@Suite("Contracts.PullRequests")
struct Contracts_PullRequests {
    @Test(arguments: [42: PullRequestState.open, 43: .draft, 38: .merged, 39: .closed, 44: .open])
    func loadsFixture(number: Int, state: PullRequestState) async throws {
        let service: any PullRequestService = FakePullRequestService(fixtures: PullRequestFixtures.all)
        let request = try await service.pullRequest(ref(number))
        #expect(request.summary.ref == ref(number))
        #expect(request.summary.state == state)
        #expect(request.headSHA.count == 40)
    }

    @Test func pagesFilesAndLoadsPatchesByHead() async throws {
        let service: any PullRequestService = FakePullRequestService(fixtures: PullRequestFixtures.all)
        let ref = ref(44)
        let request = try await service.pullRequest(ref)
        #expect(request.changes.fileCount == 300)
        var paths: Set<RepoPath> = []
        for page in 1...10 {
            let result = try await service.files(for: ref, headSHA: request.headSHA, page: page)
            #expect(result.files.count == 30)
            #expect(result.nextPage == (page < 10 ? page + 1 : nil))
            paths.formUnion(result.files.map(\.path))
        }
        #expect(paths.count == 300)
        for (file, reason) in [
            ("Preview.png", PullRequestPatch.UnavailableReason.binary),
            ("catalogue.json", .truncated),
            ("swatches.svg", .oversize),
        ] {
            let path = RepoPath(rawValue: "Assets/Themes/\(file)")
            #expect(paths.contains(path))
            let patch = try await service.patch(for: ref, headSHA: request.headSHA, path: path)
            #expect(patch == .unavailable(reason))
        }
        let visited = RepoPath(rawValue: "Assets/Themes/Palettes/palette-1.conf")
        let first = try await service.files(for: ref, headSHA: request.headSHA, page: 1)
        #expect(first.files.first(where: { $0.path == visited })?.isViewed == true)
        try await service.setViewed(false, for: ref, headSHA: request.headSHA, path: visited)
        let updated = try await service.files(for: ref, headSHA: request.headSHA, page: 1)
        #expect(updated.files.first(where: { $0.path == visited })?.isViewed == false)
    }

    @Test func refusesStaleReviewsAndDisabledMergeMethods() async throws {
        let service: any PullRequestService = FakePullRequestService(fixtures: PullRequestFixtures.all)
        let ref = ref(42)
        let request = try await service.pullRequest(ref)
        let stale = "1234567890123456789012345678901234567890"
        await #expect(throws: PullRequestServiceError.headChanged(actual: request.headSHA)) {
            try await service.approve(ref, expectedHead: stale)
        }
        await #expect(throws: PullRequestServiceError.headChanged(actual: request.headSHA)) {
            try await service.merge(ref, method: .squash, expectedHead: stale)
        }
        await #expect(throws: PullRequestServiceError.mergeMethodNotAllowed(.merge)) {
            try await service.merge(ref, method: .merge, expectedHead: request.headSHA)
        }
        let stillOpen = try await service.pullRequest(ref)
        #expect(stillOpen.summary.state == .open)
        try await service.approve(ref, expectedHead: request.headSHA)
        try await service.merge(ref, method: .squash, expectedHead: request.headSHA)
        let merged = try await service.pullRequest(ref)
        #expect(merged.summary.state == .merged)
    }

    @Test func makesDraftReadyAndKeepsItsConversation() async throws {
        let service: any PullRequestService = FakePullRequestService(fixtures: PullRequestFixtures.all)
        let draft = ref(43)
        let body = "I'll check the layout at minimum window width."
        try await service.readyForReview(draft)
        let comment = try await service.comment(on: draft, body: body)
        let conversation = try await service.conversation(for: draft)
        #expect(conversation.map(\.body) == [body])
        #expect(conversation.first?.id == comment.id)
        let linked = try await service.pullRequests(host: draft.host, repo: draft.repo, headBranch: "sidebar/compact-status")
        #expect(linked.map(\.ref) == [draft])
        #expect(linked.first?.state == .open)
    }

    private func ref(_ number: Int) -> PullRequestRef {
        PullRequestRef(host: "github.com", repo: "example/terminal-lab", number: number)
    }
}
