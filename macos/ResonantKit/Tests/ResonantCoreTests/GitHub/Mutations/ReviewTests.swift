import Foundation
import ResonantCore
import Testing

@Suite struct GitHub_Mutations_Review {
    private let ref = PullRequestRef(host: "github.example.com", repo: "example/project", number: 7)
    private let pullPath = "/repos/example/project/pulls/7"
    private let pinned = "0123456789abcdef0123456789abcdef01234567"
    private let moved = "abcdef0123456789abcdef0123456789abcdef01"

    @Test(arguments: [PullRequestMergeMethod.squash, .merge])
    func mergeSendsOnlyTheChosenMethodAndPinnedHead(_ method: PullRequestMergeMethod) async throws {
        let transport = Transport([.init(200, #"{"merged":true}"#)])
        try await GitHubReviewMutations(transport: transport).merge(ref, method: method, expectedHead: pinned)

        let requests = await transport.requests
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.host == ref.host)
        #expect(request.method == .put)
        #expect(request.path == "\(pullPath)/merge")
        #expect(request.headers["Content-Type"] == "application/json")
        let expectedMethod = method == .squash ? "squash" : "merge"
        #expect(try stringBody(request) == ["merge_method": expectedMethod, "sha": pinned])
    }

    @Test func mergeReportsTheHeadAfterAConflictWithoutRetrying() async {
        let transport = Transport([.init(409), .init(200, #"{"head":{"sha":"\#(moved)"}}"#)])
        await #expect(throws: PullRequestServiceError.headChanged(actual: moved)) {
            try await GitHubReviewMutations(transport: transport).merge(ref, method: .squash, expectedHead: pinned)
        }
        let requests = await transport.requests
        #expect(requests.map(\.method) == [.put, .get])
        #expect(requests.map(\.path) == ["\(pullPath)/merge", pullPath])
    }

    @Test func approveSendsThePinnedCommit() async throws {
        let transport = Transport([.init(200, #"{"head":{"sha":"\#(pinned)"}}"#), .init(200)])
        try await GitHubReviewMutations(transport: transport).approve(ref, expectedHead: pinned)

        let requests = await transport.requests
        #expect(requests.map(\.method) == [.get, .post])
        #expect(requests.map(\.path) == [pullPath, "\(pullPath)/reviews"])
        let request = try #require(requests.last)
        #expect(try stringBody(request) == ["event": "APPROVE", "commit_id": pinned])
    }

    @Test func approveDoesNotPostAgainstAKnownStaleHead() async {
        let transport = Transport([.init(200, #"{"head":{"sha":"\#(moved)"}}"#)])
        await #expect(throws: PullRequestServiceError.headChanged(actual: moved)) {
            try await GitHubReviewMutations(transport: transport).approve(ref, expectedHead: pinned)
        }
        let requests = await transport.requests
        #expect(requests.map(\.method) == [.get])
    }

    @Test func readyForReviewTargetsTheResolvedNode() async throws {
        let transport = Transport([
            .init(200, #"{"node_id":"PR_example"}"#),
            .init(200, #"{"data":{"markPullRequestReadyForReview":{"pullRequest":{"isDraft":false}}}}"#),
        ])
        try await GitHubReviewMutations(transport: transport).readyForReview(ref)

        let requests = await transport.requests
        #expect(requests.map(\.method) == [.get, .post])
        #expect(requests.map(\.path) == [pullPath, "/graphql"])
        let body = try #require(requests.last?.body)
        let json = try JSONDecoder().decode(GraphQLRequest.self, from: body)
        #expect(json.variables == ["id": "PR_example"])
        #expect(json.query.contains("markPullRequestReadyForReview(input: {pullRequestId: $id})"))
    }

    @Test func readyForReviewRejectsGraphQLErrorsReturnedWithHTTP200() async {
        let transport = Transport([
            .init(200, #"{"node_id":"PR_example"}"#),
            .init(200, #"{"data":null,"errors":[{"message":"Not permitted"}]}"#),
        ])
        await #expect(throws: GitHubReviewMutations.Failure.readyForReviewRejected) {
            try await GitHubReviewMutations(transport: transport).readyForReview(ref)
        }
    }

    private func stringBody(_ request: GitHubRequest) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: #require(request.body))
    }

    private struct GraphQLRequest: Decodable {
        let query: String
        let variables: [String: String]
    }

    private actor Transport: GitHubTransporting {
        struct Response: Sendable {
            let status: Int
            let body: Data

            init(_ status: Int, _ body: String = "{}") {
                self.status = status
                self.body = Data(body.utf8)
            }
        }

        private let responses: [Response]
        private(set) var requests: [GitHubRequest] = []

        init(_ responses: [Response]) {
            self.responses = responses
        }

        func send(_ request: GitHubRequest) throws -> (data: Data, response: HTTPURLResponse) {
            requests.append(request)
            let index = requests.count - 1
            try #require(index < responses.count, "Unexpected \(request.method.rawValue) \(request.path)")
            let reply = responses[index]
            let url = try #require(URL(string: "https://example.invalid"))
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: reply.status, httpVersion: nil, headerFields: nil
            ))
            return (reply.body, response)
        }
    }
}
