import Foundation

/// Reads a pull request's header, description, head, checks and the repository's merge settings in one GraphQL call.
public struct GitHubPullRequestCoreQuery: Sendable {
    public enum Failure: Error, Equatable {
        case httpStatus(Int)
        case graphQL([String])
        case invalidRepo(String)
    }

    static let query = """
        query PullRequestCore($owner: String!, $repo: String!, $number: Int!) {
          repository(owner: $owner, name: $repo) {
            squashMergeAllowed mergeCommitAllowed
            pullRequest(number: $number) {
              number title body state isDraft headRefName baseRefName headRefOid additions deletions changedFiles
              author { login }
              commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes {
                __typename
                ... on CheckRun { id name status conclusion detailsUrl startedAt completedAt }
                ... on StatusContext { id context state targetUrl }
              } } } } } }
            }
          }
        }
        """

    private let transport: any GitHubTransporting

    public init(transport: any GitHubTransporting) {
        self.transport = transport
    }

    public func pullRequest(_ ref: PullRequestRef) async throws -> PullRequest {
        let parts = ref.repo.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { throw Failure.invalidRepo(ref.repo) }
        let body = Request(query: Self.query, variables: .init(owner: parts[0], repo: parts[1], number: ref.number))
        let (data, response) = try await transport.send(GitHubRequest(
            host: ref.host, method: .post, path: "/graphql",
            headers: ["Content-Type": "application/json"], body: try JSONEncoder().encode(body)
        ))
        guard (200...299).contains(response.statusCode) else { throw Failure.httpStatus(response.statusCode) }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let repository = decoded.data?.repository, let pull = repository.pullRequest else {
            if let errors = decoded.errors, !errors.contains(where: { $0.type == "NOT_FOUND" }) {
                throw Failure.graphQL(errors.map(\.message))
            }
            throw PullRequestServiceError.notFound
        }
        return pull.model(ref: ref, repository: repository)
    }

    private struct Request: Encodable {
        struct Variables: Encodable {
            let owner: String
            let repo: String
            let number: Int
        }
        let query: String
        let variables: Variables
    }

    private struct Response: Decodable {
        struct Payload: Decodable { let repository: Repository? }
        struct GraphQLError: Decodable {
            let type: String?
            let message: String
        }
        let data: Payload?
        let errors: [GraphQLError]?
    }

    private struct Repository: Decodable {
        let squashMergeAllowed: Bool
        let mergeCommitAllowed: Bool
        let pullRequest: Pull?
    }

    private struct Pull: Decodable {
        struct Author: Decodable { let login: String }
        struct Commits: Decodable {
            struct Node: Decodable { let commit: Commit }
            struct Commit: Decodable { let statusCheckRollup: Rollup? }
            struct Rollup: Decodable {
                struct Contexts: Decodable { let nodes: [Context?] }
                let contexts: Contexts
            }
            let nodes: [Node?]
        }

        let title: String
        let body: String
        let state: String
        let isDraft: Bool
        let headRefName: String
        let baseRefName: String
        let headRefOid: String
        let additions: Int
        let deletions: Int
        let changedFiles: Int
        let author: Author?
        let commits: Commits

        func model(ref: PullRequestRef, repository: Repository) -> PullRequest {
            let contexts = commits.nodes.last??.commit.statusCheckRollup?.contexts.nodes.compactMap { $0 } ?? []
            return PullRequest(
                summary: PullRequestSummary(
                    ref: ref, title: title, state: summaryState, headBranch: headRefName,
                    baseBranch: baseRefName, author: author?.login
                ),
                body: body,
                headSHA: headRefOid,
                changes: PullRequestChanges(additions: additions, deletions: deletions, fileCount: changedFiles),
                checks: contexts.enumerated().compactMap { index, context in context.check(index: index) },
                mergeSettings: PullRequestMergeSettings(
                    squashMergeAllowed: repository.squashMergeAllowed, mergeCommitAllowed: repository.mergeCommitAllowed
                )
            )
        }

        private var summaryState: PullRequestState {
            switch state {
            case "MERGED": .merged
            case "CLOSED": .closed
            default: isDraft ? .draft : .open
            }
        }
    }

    /// One node of a status check rollup. CheckRun carries `status` and `conclusion`; StatusContext carries `state`.
    private struct Context: Decodable {
        let __typename: String
        let id: String?
        let name: String?
        let context: String?
        let status: String?
        let conclusion: String?
        let state: String?
        let detailsUrl: String?
        let targetUrl: String?
        let startedAt: String?
        let completedAt: String?

        func check(index: Int) -> PullRequestCheck? {
            guard let name = name ?? context, let state = checkState else { return nil }
            // Recorded fixtures predate the `id` field, and one workflow can repeat a check name.
            let id = id ?? "\(index):\(name)"
            return PullRequestCheck(
                id: id, name: name, state: state, url: (detailsUrl ?? targetUrl).flatMap(URL.init(string:)),
                startedAt: startedAt.flatMap(Self.date), completedAt: completedAt.flatMap(Self.date)
            )
        }

        private static func date(_ text: String) -> Date? {
            try? Date(text, strategy: .iso8601)
        }

        private var checkState: PullRequestCheck.State? {
            switch __typename {
            case "CheckRun":
                guard status == "COMPLETED" else { return .pending }
                switch conclusion {
                case "SUCCESS": return .passed
                case "SKIPPED", "NEUTRAL", "STALE": return .skipped
                default: return .failed
                }
            case "StatusContext":
                switch state {
                case "SUCCESS": return .passed
                case "PENDING", "EXPECTED": return .pending
                default: return .failed
                }
            default:
                return nil
            }
        }
    }
}
