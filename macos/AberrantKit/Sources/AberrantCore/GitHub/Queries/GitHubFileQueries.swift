import Foundation

/// REST reads for the Code view and branch linking: changed files a page at a time, one file's patch, and open PRs by head branch.
public struct GitHubFileQueries: Sendable {
    public enum Failure: Error, Equatable {
        case httpStatus(Int)
    }

    private let transport: any GitHubTransporting
    private let pageSize: Int
    private let maxPatchBytes: Int

    public init(transport: any GitHubTransporting, pageSize: Int = 30, maxPatchBytes: Int = 1 << 20) {
        self.transport = transport
        self.pageSize = pageSize
        self.maxPatchBytes = maxPatchBytes
    }

    /// Pages are one-based. Throws `headChanged` when the listed files belong to another head.
    public func files(for ref: PullRequestRef, headSHA: String, page: Int) async throws -> PullRequestFilePage {
        let (entries, nextPage) = try await entries(for: ref, headSHA: headSHA, page: page)
        return PullRequestFilePage(files: entries.map(\.file), nextPage: nextPage)
    }

    /// GitHub has no per-file patch endpoint, so this walks the file pages until it finds the path.
    public func patch(for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws -> PullRequestPatch {
        // yagni: rescans from page one; remember the path's page if large PRs make expansion slow.
        var page: Int? = 1
        while let current = page {
            let (entries, nextPage) = try await entries(for: ref, headSHA: headSHA, page: current)
            if let entry = entries.first(where: { $0.filename == path.rawValue }) {
                return entry.patch(maxBytes: maxPatchBytes)
            }
            page = nextPage
        }
        throw PullRequestServiceError.notFound
    }

    /// Open and draft PRs whose head is `headBranch` in `repo` itself; PRs from forks are not matched.
    public func pullRequests(host: String, repo: String, headBranch: String) async throws -> [PullRequestSummary] {
        let owner = repo.split(separator: "/").first.map(String.init) ?? repo
        let (data, _) = try await get(GitHubRequest(
            host: host, method: .get, path: "/repos/\(repo)/pulls",
            query: [
                URLQueryItem(name: "head", value: "\(owner):\(headBranch)"),
                URLQueryItem(name: "state", value: "open"),
            ]
        ))
        return try JSONDecoder().decode([PullEntry].self, from: data).map { $0.summary(host: host, repo: repo) }
    }

    private func entries(
        for ref: PullRequestRef, headSHA: String, page: Int
    ) async throws -> (entries: [FileEntry], nextPage: Int?) {
        let (data, response) = try await get(GitHubRequest(
            host: ref.host, method: .get, path: "/repos/\(ref.repo)/pulls/\(ref.number)/files",
            query: [
                URLQueryItem(name: "per_page", value: String(pageSize)),
                URLQueryItem(name: "page", value: String(page)),
            ]
        ))
        let entries = try JSONDecoder().decode([FileEntry].self, from: data)
        // The files endpoint has no head field; blob URLs of files that still exist name the head commit.
        if let actual = entries.lazy.compactMap(\.headCommit).first(where: { $0 != headSHA }) {
            throw PullRequestServiceError.headChanged(actual: actual)
        }
        return (entries, Self.nextPage(link: response.value(forHTTPHeaderField: "Link")))
    }

    private func get(_ request: GitHubRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200...299: return (data, response)
        case 404: throw PullRequestServiceError.notFound
        default: throw Failure.httpStatus(response.statusCode)
        }
    }

    private static func nextPage(link: String?) -> Int? {
        guard let next = link?.split(separator: ",").first(where: { $0.contains(#"rel="next""#) }),
              let open = next.firstIndex(of: "<"), let close = next.firstIndex(of: ">"),
              let url = URLComponents(string: String(next[next.index(after: open)..<close])) else { return nil }
        return url.queryItems?.first { $0.name == "page" }?.value.flatMap(Int.init)
    }

    private struct FileEntry: Decodable {
        let filename: String
        let status: String
        let previous_filename: String?
        let additions: Int
        let deletions: Int
        let changes: Int
        let blob_url: String?
        let patch: String?

        var file: PullRequestFile {
            PullRequestFile(path: RepoPath(rawValue: filename), status: fileStatus, additions: additions, deletions: deletions)
        }

        var headCommit: String? {
            guard status != "removed", let blob_url, let marker = blob_url.range(of: "/blob/") else { return nil }
            return blob_url[marker.upperBound...].split(separator: "/").first.map(String.init)
        }

        /// GitHub omits `patch` for binary files and for diffs too large to inline; a binary file reports no line changes.
        func patch(maxBytes: Int) -> PullRequestPatch {
            if let patch {
                return patch.utf8.count > maxBytes ? .unavailable(.oversize) : .text(patch)
            }
            if changes > 0 { return .unavailable(.truncated) }
            return status == "renamed" ? .text("") : .unavailable(.binary)
        }

        private var fileStatus: PullRequestFile.Status {
            switch status {
            case "added", "copied": .added
            case "removed": .deleted
            case "renamed": previous_filename.map { .renamed(from: RepoPath(rawValue: $0)) } ?? .modified
            default: .modified
            }
        }
    }

    private struct PullEntry: Decodable {
        struct Branch: Decodable { let ref: String }
        struct User: Decodable { let login: String }

        let number: Int
        let title: String
        let draft: Bool?
        let head: Branch
        let base: Branch
        let user: User?

        func summary(host: String, repo: String) -> PullRequestSummary {
            PullRequestSummary(
                ref: PullRequestRef(host: host, repo: repo, number: number), title: title,
                state: draft == true ? .draft : .open,
                headBranch: head.ref, baseBranch: base.ref, author: user?.login
            )
        }
    }
}
