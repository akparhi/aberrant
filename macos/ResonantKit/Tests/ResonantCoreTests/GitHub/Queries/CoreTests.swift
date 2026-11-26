import Foundation
import ResonantCore
import Testing

@Suite struct GitHub_Queries_Core {
    private struct Expected: Sendable {
        let fixture: String
        let number: Int
        let title: String
        let state: PullRequestState
        let head: String
        let author: String
        let sha: String
        let changes: PullRequestChanges
        let checks: Int
        let skipped: Int
    }

    private static let recorded: [Expected] = [
        .init(
            fixture: "open", number: 15360, title: "macos: resync performable menu shortcuts when terminal is unfocused",
            state: .open, head: "macos-resync-performable-menu-shortcuts", author: "joariasl",
            sha: "ae3d11ad4fec6a1b984af26c26e682f24b784af2",
            changes: .init(additions: 212, deletions: 34, fileCount: 10), checks: 5, skipped: 0
        ),
        .init(
            fixture: "draft", number: 15326,
            title: "renderer: skip the link lookup when no links are highlighted", state: .draft, head: "empty-links", author: "teddytennant",
            sha: "0a31f7fdf57636b0ac93929d8f56085dae48c24f",
            changes: .init(additions: 3, deletions: 1, fileCount: 1), checks: 50, skipped: 5
        ),
        .init(
            fixture: "merged", number: 15355,
            title: "gtk: wait for the bell test's pipelines before dropping them", state: .merged, head: "gtk-bell-test-unref", author: "jcollie",
            sha: "6be3e37f320be45865e575cd58133f7842283f5e",
            changes: .init(additions: 23, deletions: 0, fileCount: 1), checks: 50, skipped: 4
        ),
        .init(
            fixture: "large", number: 12726, title: "Update to Zig 0.16.0", state: .merged, head: "zig-0.16", author: "vancluever",
            sha: "b988efcfe584e88a3d0330e2c17c386ffa419d72",
            changes: .init(additions: 9933, deletions: 6187, fileCount: 367), checks: 50, skipped: 2
        ),
    ]

    @Test(arguments: recorded)
    private func decodesTheRecordedResponse(_ expected: Expected) async throws {
        let ref = PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: expected.number)
        let transport = Transport(status: 200, body: try Self.recordedBody(expected.fixture))

        let pull = try await GitHubPullRequestCoreQuery(transport: transport).pullRequest(ref)

        #expect(pull.summary.ref == ref)
        #expect(pull.summary.title == expected.title)
        #expect(pull.summary.state == expected.state)
        #expect(pull.summary.headBranch == expected.head)
        #expect(pull.summary.baseBranch == "main")
        #expect(pull.summary.author == expected.author)
        #expect(pull.headSHA == expected.sha)
        #expect(pull.changes == expected.changes)
        #expect(pull.mergeSettings == PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true))
        #expect(pull.checks.count == expected.checks)
        #expect(pull.checks.filter { $0.state == .skipped }.count == expected.skipped)
        #expect(pull.checks.filter { $0.state == .passed }.count == expected.checks - expected.skipped)
        #expect(Set(pull.checks.map(\.id)).count == pull.checks.count)
        #expect(pull.checks.allSatisfy { $0.url?.host() == "github.com" })
    }

    @Test func sendsOneGraphQLRequestForTheReference() async throws {
        let ref = PullRequestRef(host: "github.example.com", repo: "example/project", number: 7)
        let transport = Transport(status: 200, body: try Self.recordedBody("open"))

        _ = try await GitHubPullRequestCoreQuery(transport: transport).pullRequest(ref)

        let requests = await transport.requests
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.host == "github.example.com")
        #expect(request.method == .post)
        #expect(request.path == "/graphql")
        let sent = try JSONDecoder().decode(GraphQLRequest.self, from: #require(request.body))
        #expect(sent.variables == .init(owner: "example", repo: "project", number: 7))
        #expect(sent.query.contains("squashMergeAllowed mergeCommitAllowed"))
    }

    @Test func mapsEveryCheckOutcomeAndForbiddenMergeMethods() async throws {
        let body = Self.syntheticBody(squash: false, merge: true, contexts: """
            {"__typename":"CheckRun","id":"CR_1","name":"build","status":"IN_PROGRESS","conclusion":null,"detailsUrl":null},
            {"__typename":"CheckRun","id":"CR_2","name":"test","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://ci.example/2"},
            {"__typename":"CheckRun","id":"CR_3","name":"lint","status":"COMPLETED","conclusion":"NEUTRAL","detailsUrl":null},
            {"__typename":"CheckRun","id":"CR_4","name":"docs","status":"COMPLETED","conclusion":"CANCELLED","detailsUrl":null},
            {"__typename":"StatusContext","id":"SC_1","context":"ci/legacy","state":"PENDING","targetUrl":null},
            {"__typename":"StatusContext","id":"SC_2","context":"ci/deploy","state":"ERROR","targetUrl":"https://ci.example/d"},
            {"__typename":"StatusContext","id":"SC_3","context":"ci/ok","state":"SUCCESS","targetUrl":null}
            """)
        let pull = try await GitHubPullRequestCoreQuery(transport: Transport(status: 200, body: body)).pullRequest(Self.ref)

        #expect(pull.mergeSettings == PullRequestMergeSettings(squashMergeAllowed: false, mergeCommitAllowed: true))
        #expect(pull.checks.map(\.id) == ["CR_1", "CR_2", "CR_3", "CR_4", "SC_1", "SC_2", "SC_3"])
        #expect(pull.checks.map(\.state) == [.pending, .failed, .skipped, .failed, .pending, .failed, .passed])
        #expect(pull.checks.map(\.name)[4] == "ci/legacy")
        #expect(pull.checks[5].url == URL(string: "https://ci.example/d"))
        #expect(pull.summary.state == .closed)
    }

    @Test func checkRunsCarryTheirRunTime() async throws {
        let body = Self.syntheticBody(squash: true, merge: true, contexts: """
            {"__typename":"CheckRun","id":"CR_1","name":"build","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":null,
             "startedAt":"2026-11-27T10:00:00Z","completedAt":"2026-11-27T10:02:14Z"},
            {"__typename":"CheckRun","id":"CR_2","name":"lint","status":"IN_PROGRESS","conclusion":null,"detailsUrl":null,
             "startedAt":"2026-11-27T10:00:00Z","completedAt":null},
            {"__typename":"StatusContext","id":"SC_1","context":"ci/legacy","state":"SUCCESS","targetUrl":null}
            """)
        let pull = try await GitHubPullRequestCoreQuery(transport: Transport(status: 200, body: body)).pullRequest(Self.ref)

        #expect(pull.checks.map(\.duration) == [134, nil, nil])
        #expect(pull.checks[1].startedAt == Date(timeIntervalSince1970: 1_795_773_600))
    }

    @Test func aMissingPullRequestIsNotFound() async {
        let body = Data(#"""
            {"data":{"repository":{"squashMergeAllowed":true,"mergeCommitAllowed":true,"pullRequest":null}},
             "errors":[{"type":"NOT_FOUND","message":"Could not resolve to a PullRequest with the number of 7."}]}
            """#.utf8)
        await #expect(throws: PullRequestServiceError.notFound) {
            try await GitHubPullRequestCoreQuery(transport: Transport(status: 200, body: body)).pullRequest(Self.ref)
        }
    }

    @Test func otherGraphQLErrorsAndHTTPFailuresSurface() async {
        let body = Data(#"{"data":null,"errors":[{"type":"RATE_LIMITED","message":"API rate limit exceeded"}]}"#.utf8)
        await #expect(throws: GitHubPullRequestCoreQuery.Failure.graphQL(["API rate limit exceeded"])) {
            try await GitHubPullRequestCoreQuery(transport: Transport(status: 200, body: body)).pullRequest(Self.ref)
        }
        await #expect(throws: GitHubPullRequestCoreQuery.Failure.httpStatus(502)) {
            try await GitHubPullRequestCoreQuery(transport: Transport(status: 502, body: Data())).pullRequest(Self.ref)
        }
    }

    private static let ref = PullRequestRef(host: "github.com", repo: "example/project", number: 7)

    private static func recordedBody(_ name: String) throws -> Data {
        let root = (0..<7).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let file = root.appending(path: "resonant/fixtures/github/\(name)/graphql-core.json")
        let recording = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return try JSONSerialization.data(withJSONObject: #require(recording?["body"]))
    }

    private static func syntheticBody(squash: Bool, merge: Bool, contexts: String) -> Data {
        Data("""
            {"data":{"repository":{"squashMergeAllowed":\(squash),"mergeCommitAllowed":\(merge),"pullRequest":{
              "number":7,"title":"Closed work","body":"","state":"CLOSED","isDraft":false,
              "headRefName":"topic","baseRefName":"main","headRefOid":"0123456789abcdef0123456789abcdef01234567",
              "additions":1,"deletions":1,"changedFiles":1,"author":null,
              "commits":{"nodes":[{"commit":{"statusCheckRollup":{"contexts":{"nodes":[\(contexts)]}}}}]}
            }}}}
            """.utf8)
    }

    private struct GraphQLRequest: Decodable {
        struct Variables: Decodable, Equatable {
            let owner: String
            let repo: String
            let number: Int
        }
        let query: String
        let variables: Variables
    }

    private actor Transport: GitHubTransporting {
        private let status: Int
        private let body: Data
        private(set) var requests: [GitHubRequest] = []

        init(status: Int, body: Data) {
            self.status = status
            self.body = body
        }

        func send(_ request: GitHubRequest) throws -> (data: Data, response: HTTPURLResponse) {
            requests.append(request)
            let url = URL(string: "https://\(request.host)\(request.path)")!
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
}
