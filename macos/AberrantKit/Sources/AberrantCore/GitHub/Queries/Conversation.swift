import Foundation

/// Reads a pull request's conversation from REST, across every page: issue comments, and reviews that carry a
/// verdict or a body. REST rather than GraphQL so comment ids match the ones `GitHubCommentMutations.comment` returns.
public struct GitHubConversationQuery: Sendable {
    public enum Failure: Error, Equatable {
        case unexpectedStatus(Int)
        case malformedResponse
    }

    private static let pageSize = 100
    private let transport: any GitHubTransporting

    public init(transport: any GitHubTransporting) {
        self.transport = transport
    }

    /// Comments and reviews, oldest first.
    public func conversation(for ref: PullRequestRef) async throws -> [PullRequestComment] {
        async let comments = comments(for: ref)
        async let reviews = reviews(for: ref)
        return try await (comments + reviews).sorted { $0.createdAt < $1.createdAt }
    }

    public func comments(for ref: PullRequestRef) async throws -> [PullRequestComment] {
        try await pages(of: IssueComment.self, path: "/repos/\(ref.repo)/issues/\(ref.number)/comments", host: ref.host)
            .map { PullRequestComment(id: String($0.id), author: $0.user?.login, body: $0.body, createdAt: $0.createdAt) }
    }

    /// Pending reviews are the viewer's unsent drafts. A plain "commented" review becomes a comment, and one with no
    /// body only carries line comments, which the viewer does not show.
    public func reviews(for ref: PullRequestRef) async throws -> [PullRequestComment] {
        try await pages(of: Review.self, path: "/repos/\(ref.repo)/pulls/\(ref.number)/reviews", host: ref.host)
            .compactMap { review in
                guard let submittedAt = review.submittedAt else { return nil }
                let body = review.body ?? ""
                let verdict: PullRequestComment.Verdict?
                switch review.state {
                case "APPROVED": verdict = .approved
                case "CHANGES_REQUESTED": verdict = .changesRequested
                case "DISMISSED": verdict = .dismissed
                case "COMMENTED" where !body.isEmpty: verdict = nil
                default: return nil
                }
                return PullRequestComment(
                    id: "review-\(review.id)", author: review.user?.login, body: body, createdAt: submittedAt,
                    verdict: verdict
                )
            }
    }

    private func pages<Item: Decodable>(of _: Item.Type, path: String, host: String) async throws -> [Item] {
        var items: [Item] = []
        var page = 1
        while true {
            let (data, response) = try await transport.send(request(path: path, host: host, page: page))
            switch response.statusCode {
            case 200..<300: break
            case 404: throw PullRequestServiceError.notFound
            default: throw Failure.unexpectedStatus(response.statusCode)
            }
            guard let decoded = try? Self.decoder.decode([Item].self, from: data) else {
                throw Failure.malformedResponse
            }
            items += decoded
            guard Self.hasNextPage(response) else { return items }
            page += 1
        }
    }

    /// The first page carries no `page` item so it matches the recorded fixture request.
    private func request(path: String, host: String, page: Int) -> GitHubRequest {
        var query = [URLQueryItem(name: "per_page", value: String(Self.pageSize))]
        if page > 1 { query.append(URLQueryItem(name: "page", value: String(page))) }
        return GitHubRequest(host: host, method: .get, path: path, query: query)
    }

    private static func hasNextPage(_ response: HTTPURLResponse) -> Bool {
        guard let link = response.value(forHTTPHeaderField: "Link") else { return false }
        return link.split(separator: ",").contains { $0.contains(#"rel="next""#) }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

private struct User: Decodable { let login: String }

private struct IssueComment: Decodable {
    let id: Int
    let user: User?
    let body: String
    let createdAt: Date
}

private struct Review: Decodable {
    let id: Int
    let user: User?
    let body: String?
    let state: String
    let submittedAt: Date?
}
