import Foundation

public enum GitHubMutationError: Error, Equatable {
    case unexpectedStatus(Int)
    case graphQL(String)
    case malformedResponse
}

/// Writes that touch conversation and per-file review state. Neither call is retried here: a comment is not idempotent.
public struct GitHubCommentMutations: Sendable {
    private let transport: any GitHubTransporting

    public init(transport: any GitHubTransporting) {
        self.transport = transport
    }

    public func comment(on ref: PullRequestRef, body: String) async throws -> PullRequestComment {
        let request = GitHubRequest(
            host: ref.host, method: .post, path: "/repos/\(ref.repo)/issues/\(ref.number)/comments",
            headers: ["Content-Type": "application/json"],
            body: try JSONEncoder().encode(["body": body]))
        let (data, response) = try await transport.send(request)
        try Self.check(status: response.statusCode)
        guard let created = try? Self.decoder.decode(CreatedComment.self, from: data) else {
            throw GitHubMutationError.malformedResponse
        }
        return PullRequestComment(
            id: String(created.id), author: created.user?.login, body: created.body, createdAt: created.createdAt)
    }

    /// GraphQL needs the pull request node id and takes no SHA, so one lookup supplies the id and the head to compare.
    public func setViewed(_ viewed: Bool, for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws {
        let lookup: PullRequestLookup = try await graphQL(
            host: ref.host,
            query: "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name)"
                + "{pullRequest(number:$number){id headRefOid}}}",
            variables: ["owner": owner(of: ref), "name": name(of: ref), "number": .int(ref.number)])
        guard let pullRequest = lookup.repository?.pullRequest else { throw PullRequestServiceError.notFound }
        guard pullRequest.headRefOid == headSHA else {
            throw PullRequestServiceError.headChanged(actual: pullRequest.headRefOid)
        }
        let mutation = viewed ? "markFileAsViewed" : "unmarkFileAsViewed"
        let _: Ignored = try await graphQL(
            host: ref.host,
            query: "mutation($id:ID!,$path:String!){\(mutation)(input:{pullRequestId:$id,path:$path}){clientMutationId}}",
            variables: ["id": .string(pullRequest.id), "path": .string(path.rawValue)])
    }

    private func owner(of ref: PullRequestRef) -> JSONValue {
        .string(String(ref.repo.split(separator: "/", maxSplits: 1).first ?? ""))
    }

    private func name(of ref: PullRequestRef) -> JSONValue {
        .string(String(ref.repo.split(separator: "/", maxSplits: 1).last ?? ""))
    }

    private func graphQL<T: Decodable>(host: String, query: String, variables: [String: JSONValue]) async throws -> T {
        let request = GitHubRequest(
            host: host, method: .post, path: "/graphql", headers: ["Content-Type": "application/json"],
            body: try JSONEncoder().encode(GraphQLBody(query: query, variables: variables)))
        let (data, response) = try await transport.send(request)
        try Self.check(status: response.statusCode)
        guard let envelope = try? JSONDecoder().decode(GraphQLEnvelope<T>.self, from: data) else {
            throw GitHubMutationError.malformedResponse
        }
        if let message = envelope.errors?.first?.message { throw GitHubMutationError.graphQL(message) }
        guard let value = envelope.data else { throw GitHubMutationError.malformedResponse }
        return value
    }

    private static func check(status: Int) throws {
        switch status {
        case 200..<300: return
        case 404: throw PullRequestServiceError.notFound
        default: throw GitHubMutationError.unexpectedStatus(status)
        }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

private struct CreatedComment: Decodable {
    struct User: Decodable { let login: String }
    let id: Int
    let user: User?
    let body: String
    let createdAt: Date
}

private struct PullRequestLookup: Decodable {
    struct Repository: Decodable {
        struct PullRequest: Decodable {
            let id: String
            let headRefOid: String
        }
        let pullRequest: PullRequest?
    }
    let repository: Repository?
}

private struct Ignored: Decodable {}

private struct GraphQLBody: Encodable {
    let query: String
    let variables: [String: JSONValue]
}

private struct GraphQLEnvelope<T: Decodable>: Decodable {
    struct Failure: Decodable { let message: String }
    let data: T?
    let errors: [Failure]?
}

private enum JSONValue: Encodable, Sendable {
    case string(String)
    case int(Int)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        }
    }
}
