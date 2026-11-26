import Foundation

public struct GitHubReviewMutations: Sendable {
    public enum Failure: Error, Equatable {
        case httpStatus(Int)
        case readyForReviewRejected
        case mergeRejected
        case missingExpectedHead
    }

    private let transport: any GitHubTransporting

    public init(transport: any GitHubTransporting) {
        self.transport = transport
    }

    public func readyForReview(_ ref: PullRequestRef) async throws {
        let data = try await pullRequestData(ref)
        let identifier = try JSONDecoder().decode(PullRequestNode.self, from: data)
        let body = ReadyRequest(query: """
            mutation ReadyForReview($id: ID!) {
              markPullRequestReadyForReview(input: {pullRequestId: $id}) {
                pullRequest { isDraft }
              }
            }
            """, variables: .init(id: identifier.node_id))
        let (result, response) = try await transport.send(jsonRequest(ref, method: .post, path: "/graphql", body: body))
        try requireSuccess(response)
        let ready = try JSONDecoder().decode(ReadyResponse.self, from: result)
        guard ready.errors?.isEmpty != false,
              ready.data?.markPullRequestReadyForReview?.pullRequest?.isDraft == false else {
            throw Failure.readyForReviewRejected
        }
    }

    public func approve(_ ref: PullRequestRef, expectedHead: String) async throws {
        guard !expectedHead.isEmpty else { throw Failure.missingExpectedHead }
        let actual = try await headSHA(ref)
        guard actual == expectedHead else { throw PullRequestServiceError.headChanged(actual: actual) }

        // GitHub lets reviews target old commits. The preflight catches a known stale head; commit_id pins the review across races.
        let body = ApprovalRequest(event: "APPROVE", commit_id: expectedHead)
        let (_, response) = try await transport.send(jsonRequest(
            ref, method: .post, path: "\(pullPath(ref))/reviews", body: body
        ))
        try requireSuccess(response)
    }

    public func merge(_ ref: PullRequestRef, method: PullRequestMergeMethod, expectedHead: String) async throws {
        guard !expectedHead.isEmpty else { throw Failure.missingExpectedHead }
        let body = MergeRequest(sha: expectedHead, merge_method: method)
        let (result, response) = try await transport.send(jsonRequest(
            ref, method: .put, path: "\(pullPath(ref))/merge", body: body
        ))
        if response.statusCode == 409 {
            let actual = try await headSHA(ref)
            if actual != expectedHead { throw PullRequestServiceError.headChanged(actual: actual) }
        }
        try requireSuccess(response)
        guard try JSONDecoder().decode(MergeResponse.self, from: result).merged else { throw Failure.mergeRejected }
    }

    private func pullPath(_ ref: PullRequestRef) -> String {
        "/repos/\(ref.repo)/pulls/\(ref.number)"
    }

    private func pullRequestData(_ ref: PullRequestRef) async throws -> Data {
        let (data, response) = try await transport.send(GitHubRequest(host: ref.host, method: .get, path: pullPath(ref)))
        try requireSuccess(response)
        return data
    }

    private func headSHA(_ ref: PullRequestRef) async throws -> String {
        let data = try await pullRequestData(ref)
        return try JSONDecoder().decode(PullRequestHead.self, from: data).head.sha
    }

    private func requireSuccess(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200...299: return
        case 404: throw PullRequestServiceError.notFound
        default: throw Failure.httpStatus(response.statusCode)
        }
    }

    private func jsonRequest(
        _ ref: PullRequestRef, method: GitHubRequest.Method, path: String, body: some Encodable
    ) throws -> GitHubRequest {
        GitHubRequest(
            host: ref.host, method: method, path: path,
            headers: ["Content-Type": "application/json"], body: try JSONEncoder().encode(body)
        )
    }

    private struct PullRequestNode: Decodable {
        let node_id: String
    }

    private struct PullRequestHead: Decodable {
        struct Head: Decodable { let sha: String }
        let head: Head
    }

    private struct ReadyRequest: Encodable {
        struct Variables: Encodable { let id: String }
        let query: String
        let variables: Variables
    }

    private struct ReadyResponse: Decodable {
        struct Payload: Decodable {
            struct Action: Decodable {
                struct Pull: Decodable { let isDraft: Bool }
                let pullRequest: Pull?
            }
            let markPullRequestReadyForReview: Action?
        }
        struct GraphQLError: Decodable { let message: String }
        let data: Payload?
        let errors: [GraphQLError]?
    }

    private struct ApprovalRequest: Encodable {
        let event: String
        let commit_id: String
    }

    private struct MergeRequest: Encodable {
        let sha: String
        let merge_method: PullRequestMergeMethod
    }

    private struct MergeResponse: Decodable {
        let merged: Bool
    }
}
