import Foundation

public protocol PullRequestService: Sendable {
    func pullRequest(_ ref: PullRequestRef) async throws -> PullRequest
    func pullRequests(host: String, repo: String, headBranch: String) async throws -> [PullRequestSummary]
    func conversation(for ref: PullRequestRef) async throws -> [PullRequestComment]
    /// Pages are one-based. Reject the read if the service cannot return files for the requested head.
    func files(for ref: PullRequestRef, headSHA: String, page: Int) async throws -> PullRequestFilePage
    func patch(for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws -> PullRequestPatch
    func comment(on ref: PullRequestRef, body: String) async throws -> PullRequestComment
    func setViewed(_ viewed: Bool, for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws
    func readyForReview(_ ref: PullRequestRef) async throws
    func approve(_ ref: PullRequestRef, expectedHead: String) async throws
    func merge(_ ref: PullRequestRef, method: PullRequestMergeMethod, expectedHead: String) async throws
}

public enum PullRequestServiceError: Error, Equatable {
    case notFound
    case headChanged(actual: String)
    case invalidState(PullRequestState)
    case mergeMethodNotAllowed(PullRequestMergeMethod)
}

public actor FakePullRequestService: PullRequestService {
    public struct Fixture: Sendable {
        public fileprivate(set) var pullRequest: PullRequest
        public fileprivate(set) var comments: [PullRequestComment]
        public fileprivate(set) var files: [PullRequestFile]
        fileprivate let patches: [RepoPath: PullRequestPatch]

        public init(
            pullRequest: PullRequest, comments: [PullRequestComment] = [], files: [PullRequestFile] = [],
            patches: [RepoPath: PullRequestPatch] = [:]
        ) {
            self.pullRequest = pullRequest
            self.comments = comments
            self.files = files
            self.patches = patches
        }
    }

    private var fixtures: [PullRequestRef: Fixture]
    private let order: [PullRequestRef]
    private let pageSize = 30

    public init(fixtures: [Fixture]) {
        self.fixtures = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.pullRequest.summary.ref, $0) })
        self.order = fixtures.map(\.pullRequest.summary.ref)
    }

    public func pullRequest(_ ref: PullRequestRef) throws -> PullRequest {
        try fixture(for: ref).pullRequest
    }

    public func pullRequests(host: String, repo: String, headBranch: String) -> [PullRequestSummary] {
        order.filter { $0.host == host && $0.repo == repo }.compactMap { ref in
            guard let summary = fixtures[ref]?.pullRequest.summary,
                  summary.headBranch == headBranch,
                  summary.state == .open || summary.state == .draft else { return nil }
            return summary
        }
    }

    public func conversation(for ref: PullRequestRef) throws -> [PullRequestComment] {
        try fixture(for: ref).comments
    }

    public func files(for ref: PullRequestRef, headSHA: String, page: Int) throws -> PullRequestFilePage {
        let files = try fixture(for: ref, expectedHead: headSHA).files
        guard page > 0, page <= max(1, (files.count + pageSize - 1) / pageSize) else {
            return PullRequestFilePage(files: [], nextPage: nil)
        }
        let start = (page - 1) * pageSize
        let end = min(start + pageSize, files.count)
        return PullRequestFilePage(files: Array(files[start..<end]), nextPage: end < files.count ? page + 1 : nil)
    }

    public func patch(for ref: PullRequestRef, headSHA: String, path: RepoPath) throws -> PullRequestPatch {
        guard let patch = try fixture(for: ref, expectedHead: headSHA).patches[path] else {
            throw PullRequestServiceError.notFound
        }
        return patch
    }

    public func comment(on ref: PullRequestRef, body: String) throws -> PullRequestComment {
        _ = try fixture(for: ref)
        let comment = PullRequestComment(id: UUID().uuidString, author: "local-reviewer", body: body, createdAt: Date())
        fixtures[ref]?.comments.append(comment)
        return comment
    }

    public func setViewed(_ viewed: Bool, for ref: PullRequestRef, headSHA: String, path: RepoPath) throws {
        let files = try fixture(for: ref, expectedHead: headSHA).files
        guard let index = files.firstIndex(where: { $0.path == path }) else {
            throw PullRequestServiceError.notFound
        }
        let file = files[index]
        fixtures[ref]?.files[index] = PullRequestFile(
            path: file.path, status: file.status, additions: file.additions, deletions: file.deletions, isViewed: viewed
        )
    }

    public func readyForReview(_ ref: PullRequestRef) throws {
        let request = try pullRequest(ref)
        guard request.summary.state == .draft else { throw PullRequestServiceError.invalidState(request.summary.state) }
        setState(.open, for: request)
    }

    public func approve(_ ref: PullRequestRef, expectedHead: String) throws {
        let state = try fixture(for: ref, expectedHead: expectedHead).pullRequest.summary.state
        guard state == .open else { throw PullRequestServiceError.invalidState(state) }
    }

    public func merge(_ ref: PullRequestRef, method: PullRequestMergeMethod, expectedHead: String) throws {
        let request = try fixture(for: ref, expectedHead: expectedHead).pullRequest
        guard request.summary.state == .open else { throw PullRequestServiceError.invalidState(request.summary.state) }
        let allowed = method == .squash ? request.mergeSettings.squashMergeAllowed : request.mergeSettings.mergeCommitAllowed
        guard allowed else { throw PullRequestServiceError.mergeMethodNotAllowed(method) }
        setState(.merged, for: request)
    }

    private func fixture(for ref: PullRequestRef, expectedHead: String? = nil) throws -> Fixture {
        guard let fixture = fixtures[ref] else { throw PullRequestServiceError.notFound }
        let actual = fixture.pullRequest.headSHA
        if let expectedHead, expectedHead != actual { throw PullRequestServiceError.headChanged(actual: actual) }
        return fixture
    }

    private func setState(_ state: PullRequestState, for request: PullRequest) {
        let summary = request.summary
        fixtures[summary.ref]?.pullRequest = PullRequest(
            summary: PullRequestSummary(
                ref: summary.ref, title: summary.title, state: state,
                headBranch: summary.headBranch, baseBranch: summary.baseBranch, author: summary.author
            ),
            body: request.body, headSHA: request.headSHA, changes: request.changes,
            checks: request.checks, mergeSettings: request.mergeSettings
        )
    }
}
