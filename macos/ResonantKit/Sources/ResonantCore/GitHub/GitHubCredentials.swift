import Foundation

public enum GitHubCredentialError: Error, Equatable, CustomStringConvertible {
    case unavailable(host: String)

    public var description: String {
        switch self {
        case .unavailable(let host): "No GitHub token for \(host). Run `gh auth login --hostname \(host)`."
        }
    }
}

/// Source of truth is `gh auth token`. The token lives in memory for `ttl` and is never written anywhere.
public actor GitHubCredentials: GitHubCredentialProviding, CustomStringConvertible, CustomDebugStringConvertible {
    public typealias Lookup = @Sendable (_ host: String) async throws -> String

    private struct Cached {
        let token: String
        let expires: Date
    }

    private let ttl: TimeInterval
    private let now: @Sendable () -> Date
    private let lookup: Lookup
    private var cache: [String: Cached] = [:]

    public init(
        ttl: TimeInterval = 300,
        now: @escaping @Sendable () -> Date = { Date() },
        lookup: @escaping Lookup = GitHubCredentials.ghAuthToken
    ) {
        self.ttl = ttl
        self.now = now
        self.lookup = lookup
    }

    /// Concurrent callers may each run a lookup; the last result wins. Harmless for a read-only command.
    public func token(for host: String) async throws -> String {
        if let cached = cache[host], cached.expires > now() { return cached.token }
        let token: String
        do {
            token = try await lookup(host).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            cache[host] = nil
            throw GitHubCredentialError.unavailable(host: host)
        }
        guard !token.isEmpty else {
            cache[host] = nil
            throw GitHubCredentialError.unavailable(host: host)
        }
        cache[host] = Cached(token: token, expires: now().addingTimeInterval(ttl))
        return token
    }

    public func forget() { cache.removeAll() }

    public nonisolated var description: String { "GitHubCredentials" }
    public nonisolated var debugDescription: String { "GitHubCredentials" }

    /// Looks for `gh` in the usual install paths because an app launched from Finder has a minimal PATH.
    public static let ghAuthToken: Lookup = { host in
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        guard let gh = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw GitHubCredentialError.unavailable(host: host)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: gh)
            process.arguments = ["auth", "token", "--hostname", host]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                let data = out.fileHandleForReading.readDataToEndOfFile()
                if finished.terminationStatus == 0, let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: GitHubCredentialError.unavailable(host: host))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
