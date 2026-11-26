import Foundation
import ResonantCore
import Testing

@Suite struct GitHub_Queries_Files {
    private let ref = PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: 12726)
    private let head = "b988efcfe584e88a3d0330e2c17c386ffa419d72"
    private let recordedPageSize = 100

    @Test func walksTheRecordedFilesOnePageAtATime() async throws {
        let transport = try RecordedFiles()
        let queries = GitHubFileQueries(transport: transport, pageSize: recordedPageSize)

        var pages: [PullRequestFilePage] = []
        var page: Int? = 1
        while let current = page {
            let before = await transport.requests.count
            let result = try await queries.files(for: ref, headSHA: head, page: current)
            #expect(await transport.requests.count == before + 1, "page \(current) costs one request")
            pages.append(result)
            page = result.nextPage
        }

        #expect(pages.map(\.files.count) == [100, 100, 100, 67])
        #expect(pages.map(\.nextPage) == [2, 3, 4, nil])
        let requests = await transport.requests
        #expect(requests.map(\.path) == Array(repeating: "/repos/ghostty-org/ghostty/pulls/12726/files", count: 4))
        #expect(requests.map(\.query) == (1...4).map {
            [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String($0))]
        })

        let files = pages.flatMap(\.files)
        #expect(Set(files.map(\.path)).count == 367)
        let clangFormat = try #require(files.first)
        #expect(clangFormat == PullRequestFile(path: RepoPath(rawValue: ".clang-format"), status: .modified, additions: 0, deletions: 1))
        #expect(files.first { $0.path.rawValue == "pkg/harfbuzz/c.zig" }?.status == .deleted)
        #expect(files.first { $0.path.rawValue == "src/lib/compat/README.md" }?.status == .added)
    }

    @Test func requestsThirtyFilesPerPageByDefault() async throws {
        let transport = try RecordedFiles()
        _ = try await GitHubFileQueries(transport: transport).files(for: ref, headSHA: head, page: 1)
        #expect(await transport.requests.first?.query.first == URLQueryItem(name: "per_page", value: "30"))
    }

    @Test func patchesCarryTextOrTheReasonTheyAreUnavailable() async throws {
        let queries = GitHubFileQueries(transport: try RecordedFiles(), pageSize: recordedPageSize)
        let patch = { (path: String) in try await queries.patch(for: ref, headSHA: head, path: RepoPath(rawValue: path)) }

        guard case .text(let text) = try await patch(".clang-format") else {
            Issue.record("expected a text patch")
            return
        }
        #expect(text.hasPrefix("@@ -179,4 +179,3 @@ WhitespaceSensitiveMacros:"))
        #expect(try await patch("src/font/testdata/glyf_rasterize.png") == .unavailable(.binary))
        #expect(try await patch("src/terminal/Terminal.zig") == .unavailable(.truncated))
    }

    @Test func aPatchOverTheByteCapIsOversize() async throws {
        let queries = GitHubFileQueries(transport: try RecordedFiles(), pageSize: recordedPageSize, maxPatchBytes: 16)
        #expect(try await queries.patch(for: ref, headSHA: head, path: RepoPath(rawValue: ".clang-format")) == .unavailable(.oversize))
    }

    @Test func aPathOutsideThePullRequestIsNotFoundAfterTheLastPage() async throws {
        let transport = try RecordedFiles()
        let queries = GitHubFileQueries(transport: transport, pageSize: recordedPageSize)
        await #expect(throws: PullRequestServiceError.notFound) {
            try await queries.patch(for: ref, headSHA: head, path: RepoPath(rawValue: "missing.txt"))
        }
        #expect(await transport.requests.count == 4)
    }

    @Test func filesFromAnotherHeadAreRejected() async throws {
        let queries = GitHubFileQueries(transport: try RecordedFiles(), pageSize: recordedPageSize)
        await #expect(throws: PullRequestServiceError.headChanged(actual: head)) {
            try await queries.files(for: ref, headSHA: String(repeating: "0", count: 40), page: 1)
        }
    }

    @Test func pullRequestsByHeadBranchKeepDraftsApart() async throws {
        let pulls = try ["open", "draft"].map { try JSONSerialization.jsonObject(with: Fixture.body(of: "\($0)/pull.json")) }
        let transport = Replay(body: try JSONSerialization.data(withJSONObject: pulls))

        let summaries = try await GitHubFileQueries(transport: transport)
            .pullRequests(host: "github.com", repo: "ghostty-org/ghostty", headBranch: "empty-links")

        let request = try #require(await transport.requests.first)
        #expect(request.path == "/repos/ghostty-org/ghostty/pulls")
        #expect(request.query == [URLQueryItem(name: "head", value: "ghostty-org:empty-links"), URLQueryItem(name: "state", value: "open")])
        #expect(summaries == [
            PullRequestSummary(
                ref: PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: 15360),
                title: "macos: resync performable menu shortcuts when terminal is unfocused", state: .open,
                headBranch: "macos-resync-performable-menu-shortcuts", baseBranch: "main", author: "joariasl"
            ),
            PullRequestSummary(
                ref: PullRequestRef(host: "github.com", repo: "ghostty-org/ghostty", number: 15326),
                title: "renderer: skip the link lookup when no links are highlighted", state: .draft,
                headBranch: "empty-links", baseBranch: "main", author: "teddytennant"
            ),
        ])
    }

    private enum Fixture {
        struct Recording: Decodable {
            let headers: [String: String]
        }

        static func url(_ name: String) -> URL {
            let root = (0..<7).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            return root.appending(path: "resonant/fixtures/github/\(name)")
        }

        static func body(of name: String) throws -> Data {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url(name))) as? [String: Any]
            return try JSONSerialization.data(withJSONObject: try #require(object?["body"]))
        }

        static func headers(of name: String) throws -> [String: String] {
            try JSONDecoder().decode(Recording.self, from: Data(contentsOf: url(name))).headers
        }
    }

    /// Serves the recorded 367-file PR by the requested page, with its recorded `Link` header.
    private actor RecordedFiles: GitHubTransporting {
        private let pages: [String: (body: Data, headers: [String: String])]
        private(set) var requests: [GitHubRequest] = []

        init() throws {
            pages = try Dictionary(uniqueKeysWithValues: (1...4).map { page in
                let name = "large/files-page-\(page).json"
                return (String(page), (try Fixture.body(of: name), try Fixture.headers(of: name)))
            })
        }

        func send(_ request: GitHubRequest) throws -> (data: Data, response: HTTPURLResponse) {
            requests.append(request)
            let page = try #require(request.query.first { $0.name == "page" }?.value)
            let recorded = try #require(pages[page], "no recording for page \(page)")
            let url = try #require(URL(string: "https://api.github.com\(request.path)"))
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200, httpVersion: nil, headerFields: recorded.headers
            ))
            return (recorded.body, response)
        }
    }

    private actor Replay: GitHubTransporting {
        private let body: Data
        private(set) var requests: [GitHubRequest] = []

        init(body: Data) {
            self.body = body
        }

        func send(_ request: GitHubRequest) throws -> (data: Data, response: HTTPURLResponse) {
            requests.append(request)
            let url = try #require(URL(string: "https://api.github.com\(request.path)"))
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return (body, response)
        }
    }
}
