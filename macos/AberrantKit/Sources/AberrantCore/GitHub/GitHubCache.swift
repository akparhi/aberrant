import CryptoKit
import Foundation

public actor GitHubCache: GitHubCaching {
    private static let maxBytes = 20_000_000
    private static let lifetime: TimeInterval = 24 * 60 * 60
    private let directory: URL
    private let now: @Sendable () -> Date

    public init(
        directory: URL = URL.cachesDirectory.appending(path: "aberrant/github", directoryHint: .isDirectory),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.directory = directory
        self.now = now
    }

    public func entry(for key: String) throws -> GitHubCacheEntry? {
        let file = file(for: key)
        let bytes: Data
        do {
            bytes = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard let entry = try? PropertyListDecoder().decode(GitHubCacheEntry.self, from: bytes),
              now().timeIntervalSince(entry.storedAt) < Self.lifetime else {
            try removeIfPresent(file)
            return nil
        }
        return entry
    }

    public func store(_ entry: GitHubCacheEntry, for key: String) throws {
        let file = file(for: key)
        guard entry.data.count <= Self.maxBytes else {
            try removeIfPresent(file)
            return
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(entry)
        guard bytes.count <= Self.maxBytes else {
            try removeIfPresent(file)
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try makeRoom(for: bytes.count, replacing: file)
        try bytes.write(to: file, options: .atomic)
    }

    /// Sends a cacheable GET or GraphQL query. Callers must send mutations directly to the transport.
    /// The key must identify the API, request, and viewer without including credentials.
    /// A matched 304 returns the cached body and the actual HTTP response.
    public func revalidate(
        _ request: GitHubRequest, for key: String, using transport: any GitHubTransporting
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        guard request.method == .get || request.method == .post else { return try await transport.send(request) }
        let cached = request.method == .get ? try? entry(for: key) : nil
        let eTag = request.method == .get ? cached?.eTag : nil
        let conditionalHeader = "If-None-Match"
        var headers = request.headers.filter { $0.key.caseInsensitiveCompare(conditionalHeader) != .orderedSame }
        headers[conditionalHeader] = eTag
        let outgoing = GitHubRequest(
            host: request.host, method: request.method, path: request.path,
            query: request.query, headers: headers, body: request.body
        )
        let result = try await transport.send(outgoing)
        switch result.response.statusCode {
        case 200:
            try? store(GitHubCacheEntry(
                data: result.data, eTag: result.response.value(forHTTPHeaderField: "ETag"), storedAt: now()
            ), for: key)
        case 304:
            guard let eTag, let cached else { return result }
            if let current = try? entry(for: key), current.storedAt == cached.storedAt, current.eTag == eTag {
                try? store(GitHubCacheEntry(
                    data: cached.data,
                    eTag: result.response.value(forHTTPHeaderField: "ETag") ?? eTag,
                    storedAt: now()
                ), for: key)
            }
            return (cached.data, result.response)
        default:
            break
        }
        return result
    }

    private func file(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "\(digest).cache")
    }

    private func removeIfPresent(_ file: URL) throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    private func makeRoom(for incomingBytes: Int, replacing target: URL) throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        let candidates = try files.filter { $0.pathExtension == "cache" && $0.lastPathComponent != target.lastPathComponent }
            .compactMap { file -> (url: URL, bytes: Int, modified: Date)? in
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, let bytes = values.fileSize else { return nil }
                return (file, bytes, values.contentModificationDate ?? .distantPast)
            }
        var remaining = candidates.reduce(incomingBytes) { $0 + $1.bytes }
        guard remaining > Self.maxBytes else { return }
        for candidate in candidates.sorted(by: { $0.modified < $1.modified }) {
            try removeIfPresent(candidate.url)
            remaining -= candidate.bytes
            if remaining <= Self.maxBytes { break }
        }
    }
}
