import Foundation

/// Reads a pull request's conversation from the REST issue comments, oldest first, across every page.
/// REST rather than GraphQL so ids match the ones `GitHubCommentMutations.comment` returns.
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

    public func comments(for ref: PullRequestRef) async throws -> [PullRequestComment] {
        var comments: [PullRequestComment] = []
        var page = 1
        while true {
            let (data, response) = try await transport.send(request(for: ref, page: page))
            switch response.statusCode {
            case 200..<300: break
            case 404: throw PullRequestServiceError.notFound
            default: throw Failure.unexpectedStatus(response.statusCode)
            }
            guard let decoded = try? Self.decoder.decode([IssueComment].self, from: data) else {
                throw Failure.malformedResponse
            }
            comments += decoded.map {
                PullRequestComment(id: String($0.id), author: $0.user?.login, body: $0.body, createdAt: $0.createdAt)
            }
            guard Self.hasNextPage(response) else { return comments }
            page += 1
        }
    }

    /// The first page carries no `page` item so it matches the recorded fixture request.
    private func request(for ref: PullRequestRef, page: Int) -> GitHubRequest {
        var query = [URLQueryItem(name: "per_page", value: String(Self.pageSize))]
        if page > 1 { query.append(URLQueryItem(name: "page", value: String(page))) }
        return GitHubRequest(
            host: ref.host, method: .get, path: "/repos/\(ref.repo)/issues/\(ref.number)/comments", query: query)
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

private struct IssueComment: Decodable {
    struct User: Decodable { let login: String }
    let id: Int
    let user: User?
    let body: String
    let createdAt: Date
}
