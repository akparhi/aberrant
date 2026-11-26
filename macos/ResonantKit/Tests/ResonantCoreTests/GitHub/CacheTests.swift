import Foundation
import ResonantCore
import Testing

@Suite struct GitHub_Cache {
    @Test func conditionalRequestReusesBodyAndKeepsCredentialsOffDisk() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storedAt = Date(timeIntervalSinceReferenceDate: 100_000)
        let refreshedAt = storedAt.addingTimeInterval(60)
        let transport = CacheTransportStub()
        let request = GitHubRequest(
            host: "github.com", method: .get, path: "/repos/example/repo/pulls/1",
            headers: ["Authorization": "Bearer \(transport.token)"]
        )
        let key = "viewer:github.com:\(request.path)"
        let first = GitHubCache(directory: directory, now: { storedAt })
        let initial = try await first.revalidate(request, for: key, using: transport)
        #expect(initial.response.statusCode == 200)
        #expect(initial.data == transport.body)

        let reopened = GitHubCache(directory: directory, now: { refreshedAt })
        let unchanged = try await reopened.revalidate(request, for: key, using: transport)
        #expect(unchanged.response.statusCode == 304)
        #expect(unchanged.data == transport.body)
        let diskEntry = try #require(await reopened.entry(for: key))
        #expect(diskEntry.eTag == transport.eTag)
        #expect(diskEntry.storedAt == refreshedAt)

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(!files.isEmpty)
        for file in files {
            #expect(!file.lastPathComponent.contains(transport.token))
            let bytes = try Data(contentsOf: file)
            #expect(bytes.range(of: Data(transport.token.utf8)) == nil)
        }
    }

    @Test func diskEntriesExpireAtOneDay() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storedAt = Date(timeIntervalSinceReferenceDate: 100_000)
        let body = Data("cached response".utf8)
        let cache = GitHubCache(directory: directory, now: { storedAt })
        try await cache.store(GitHubCacheEntry(data: body, eTag: nil, storedAt: storedAt), for: "pr")

        let beforeExpiry = GitHubCache(directory: directory, now: { storedAt.addingTimeInterval(86_399) })
        #expect(try await beforeExpiry.entry(for: "pr")?.data == body)
        let atExpiry = GitHubCache(directory: directory, now: { storedAt.addingTimeInterval(86_400) })
        #expect(try await atExpiry.entry(for: "pr") == nil)
    }

    @Test func evictsOlderResponsesToStayWithinDiskCap() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date.now
        let cache = GitHubCache(directory: directory, now: { now })
        let older = Data(repeating: 1, count: 10_000_000)
        let newer = Data(repeating: 2, count: 10_000_000)
        try await cache.store(GitHubCacheEntry(data: older, eTag: nil, storedAt: now), for: "older")
        #expect(try await cache.entry(for: "older")?.data == older)
        try await cache.store(GitHubCacheEntry(data: newer, eTag: nil, storedAt: now), for: "newer")
        let oversized = Data(repeating: 3, count: 20_000_000)
        try await cache.store(GitHubCacheEntry(data: oversized, eTag: nil, storedAt: now), for: "oversized")

        #expect(try await cache.entry(for: "older") == nil)
        #expect(try await cache.entry(for: "newer")?.data == newer)
        #expect(try await cache.entry(for: "oversized") == nil)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        let bytesOnDisk = try files.reduce(0) { total, file in
            total + (try #require(file.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        }
        #expect(bytesOnDisk <= 20_000_000)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private struct CacheTransportStub: GitHubTransporting {
    let token = "ghp_cache_fixture_token"
    let eTag = "W/\"pr-one\""
    let body = Data("{\"number\":1}".utf8)

    func send(_ request: GitHubRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        #expect(request.headers["Authorization"] == "Bearer \(token)")
        let unchanged = request.headers["If-None-Match"] == eTag
        let response = try #require(HTTPURLResponse(
            url: URL(string: "https://api.github.com/repos/example/repo/pulls/1")!,
            statusCode: unchanged ? 304 : 200, httpVersion: nil,
            headerFields: unchanged ? nil : ["ETag": eTag]
        ))
        return (unchanged ? Data() : body, response)
    }
}
