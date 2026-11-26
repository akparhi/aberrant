import Foundation
import ResonantCore
import Testing

@Suite("GitHub.Mutations.Comment") struct GitHub_Mutations_Comment {
    private let ref = PullRequestRef(host: "github.com", repo: "acme/widgets", number: 7)

    @Test func commentPostsBodyToIssueComments() async throws {
        let transport = RecordingTransport(replies: [
            (201, #"{"id":42,"user":{"login":"octo"},"body":"hi \"there\"","created_at":"2026-11-01T10:00:00Z"}"#)
        ])
        let comment = try await GitHubCommentMutations(transport: transport).comment(on: ref, body: "hi \"there\"")
        let sent = try #require(transport.sent.first)
        #expect(transport.sent.count == 1)
        #expect(sent.method == .post)
        #expect(sent.host == "github.com")
        #expect(sent.path == "/repos/acme/widgets/issues/7/comments")
        #expect(try json(sent) == ["body": "hi \"there\""] as NSDictionary)
        #expect(comment.id == "42")
        #expect(comment.author == "octo")
        #expect(comment.body == "hi \"there\"")
    }

    @Test(arguments: [true, false])
    func setViewedLooksUpThenMarks(_ viewed: Bool) async throws {
        let transport = RecordingTransport(replies: [
            (200, #"{"data":{"repository":{"pullRequest":{"id":"PR_node","headRefOid":"abc"}}}}"#),
            (200, #"{"data":{"x":{"clientMutationId":null}}}"#),
        ])
        try await GitHubCommentMutations(transport: transport)
            .setViewed(viewed, for: ref, headSHA: "abc", path: RepoPath(rawValue: "Sources/a.swift"))
        #expect(transport.sent.count == 2)
        #expect(transport.sent.allSatisfy { $0.path == "/graphql" && $0.method == .post })
        let lookup = try json(transport.sent[0])
        #expect((lookup["variables"] as? NSDictionary) == ["owner": "acme", "name": "widgets", "number": 7] as NSDictionary)
        let mutation = try json(transport.sent[1])
        let name = viewed ? "markFileAsViewed" : "unmarkFileAsViewed"
        #expect((mutation["query"] as? String)?.contains("\(name)(input:{pullRequestId:$id,path:$path})") == true)
        #expect((mutation["variables"] as? NSDictionary) == ["id": "PR_node", "path": "Sources/a.swift"] as NSDictionary)
    }

    @Test func setViewedRefusesMovedHeadWithoutMutating() async throws {
        let transport = RecordingTransport(replies: [
            (200, #"{"data":{"repository":{"pullRequest":{"id":"PR_node","headRefOid":"new"}}}}"#)
        ])
        await #expect(throws: PullRequestServiceError.headChanged(actual: "new")) {
            try await GitHubCommentMutations(transport: transport)
                .setViewed(true, for: ref, headSHA: "old", path: RepoPath(rawValue: "a"))
        }
        #expect(transport.sent.count == 1)
    }

    @Test func errorsSurface() async throws {
        let missing = RecordingTransport(replies: [(404, "{}")])
        await #expect(throws: PullRequestServiceError.notFound) {
            _ = try await GitHubCommentMutations(transport: missing).comment(on: ref, body: "x")
        }
        let denied = RecordingTransport(replies: [(200, #"{"errors":[{"message":"nope"}]}"#)])
        await #expect(throws: GitHubMutationError.graphQL("nope")) {
            try await GitHubCommentMutations(transport: denied)
                .setViewed(true, for: ref, headSHA: "a", path: RepoPath(rawValue: "a"))
        }
    }

    private func json(_ request: GitHubRequest) throws -> NSDictionary {
        let body = try #require(request.body)
        return try #require(JSONSerialization.jsonObject(with: body) as? NSDictionary)
    }
}

private final class RecordingTransport: GitHubTransporting, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Int, String)]
    private var log: [GitHubRequest] = []

    init(replies: [(Int, String)]) { self.replies = replies }

    var sent: [GitHubRequest] { lock.withLock { log } }

    func send(_ request: GitHubRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, String) in
            log.append(request)
            return replies.removeFirst()
        }
        let response = HTTPURLResponse(
            url: URL(string: "https://example.test")!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}
