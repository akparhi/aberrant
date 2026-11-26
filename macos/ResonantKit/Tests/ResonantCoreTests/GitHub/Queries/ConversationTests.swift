import Foundation
import ResonantCore
import Testing

@Suite("GitHub.Queries.Conversation") struct GitHub_Queries_Conversation {
    private let ref = PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: 12726)

    /// The largest recorded PR has 16 comments; repeating them with fresh ids gives 100 real-shaped comments.
    @Test func decodesHundredCommentFixture() async throws {
        let recorded = try recordedComments("large")
        let hundred: [[String: Any]] = (0..<100).map { index in
            var comment = recorded[index % recorded.count]
            comment["id"] = 1_000 + index
            return comment
        }
        let transport = ConversationStubTransport(replies: [.init(body: try JSONSerialization.data(withJSONObject: hundred))])

        let comments = try await GitHubConversationQuery(transport: transport).comments(for: ref)

        #expect(comments.count == 100)
        #expect(comments.map(\.id) == (0..<100).map { String(1_000 + $0) })
        let first = recorded[0]
        #expect(comments[0].author == (first["user"] as? [String: Any])?["login"] as? String)
        #expect(comments[0].body == first["body"] as? String)
        #expect(comments[16].body == comments[0].body)
        let createdAt = try #require(first["created_at"] as? String)
        let created = try #require(ISO8601DateFormatter().date(from: createdAt))
        #expect(comments[0].createdAt == created)
        #expect(transport.sent.count == 1)
    }

    @Test func decodesRecordedOpenPullRequest() async throws {
        let data = try JSONSerialization.data(withJSONObject: try recordedComments("open"))
        let transport = ConversationStubTransport(replies: [.init(body: data)])
        let open = PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: 15360)

        let comments = try await GitHubConversationQuery(transport: transport).comments(for: open)

        #expect(comments.map(\.author) == ["ghostty-vouch[bot]", "bo2themax", "ghostty-vouch[bot]"])
        #expect(comments[0].id == "7187011462")
        let sent = try #require(transport.sent.first)
        #expect(sent.method == .get)
        #expect(sent.host == "github.com")
        #expect(sent.path == "/repos/ghostty-org/ghostty/issues/15360/comments")
        #expect(sent.query == [URLQueryItem(name: "per_page", value: "100")])
    }

    @Test func followsNextLinkAcrossPages() async throws {
        let next = #"<https://api.github.com/repositories/1/issues/12726/comments?per_page=100&page=2>; rel="next", "#
            + #"<https://api.github.com/repositories/1/issues/12726/comments?per_page=100&page=2>; rel="last""#
        let transport = ConversationStubTransport(replies: [
            .init(body: Data(Self.comments(ids: [1, 2]).utf8), link: next),
            .init(body: Data(Self.comments(ids: [3]).utf8)),
        ])

        let comments = try await GitHubConversationQuery(transport: transport).comments(for: ref)

        #expect(comments.map(\.id) == ["1", "2", "3"])
        #expect(transport.sent.count == 2)
        #expect(transport.sent[1].query.contains(URLQueryItem(name: "page", value: "2")))
    }

    @Test func deletedAuthorDecodesAsNil() async throws {
        let body = #"[{"id":9,"user":null,"body":"gone","created_at":"2026-11-01T10:00:00Z"}]"#
        let transport = ConversationStubTransport(replies: [.init(body: Data(body.utf8))])
        let comments = try await GitHubConversationQuery(transport: transport).comments(for: ref)
        #expect(comments.first?.author == nil)
        #expect(comments.first?.body == "gone")
    }

    @Test func errorsSurface() async throws {
        let query = { (status: Int, body: String) in
            GitHubConversationQuery(transport: ConversationStubTransport(replies: [.init(status: status, body: Data(body.utf8))]))
        }
        await #expect(throws: PullRequestServiceError.notFound) { _ = try await query(404, "{}").comments(for: ref) }
        await #expect(throws: GitHubConversationQuery.Failure.unexpectedStatus(502)) {
            _ = try await query(502, "").comments(for: ref)
        }
        await #expect(throws: GitHubConversationQuery.Failure.malformedResponse) {
            _ = try await query(200, #"{"message":"not a list"}"#).comments(for: ref)
        }
    }

    private static func comments(ids: [Int]) -> String {
        let items = ids.map { #"{"id":\#($0),"user":{"login":"octo"},"body":"c\#($0)","created_at":"2026-11-01T10:00:00Z"}"# }
        return "[" + items.joined(separator: ",") + "]"
    }

    private func recordedComments(_ fixture: String) throws -> [[String: Any]] {
        let root = (0..<7).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let url = root.appending(path: "resonant/fixtures/github/\(fixture)/issue-comments.json")
        let recording = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(recording["body"] as? [[String: Any]])
    }
}

private final class ConversationStubTransport: GitHubTransporting, @unchecked Sendable {
    struct Reply {
        var status = 200
        let body: Data
        var link: String?
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var log: [GitHubRequest] = []

    init(replies: [Reply]) { self.replies = replies }

    var sent: [GitHubRequest] { lock.withLock { log } }

    func send(_ request: GitHubRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        let reply = lock.withLock { () -> Reply in
            log.append(request)
            return replies.removeFirst()
        }
        let response = HTTPURLResponse(
            url: URL(string: "https://example.test")!, statusCode: reply.status, httpVersion: nil,
            headerFields: reply.link.map { ["Link": $0] })!
        return (reply.body, response)
    }
}
