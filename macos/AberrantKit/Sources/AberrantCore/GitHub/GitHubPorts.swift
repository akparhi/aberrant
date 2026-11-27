import Foundation

public protocol GitHubCredentialProviding: Sendable {
    func token(for host: String) async throws -> String
}

public struct GitHubRequest: Sendable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
    }

    public let host: String
    public let method: Method
    public let path: String
    public let query: [URLQueryItem]
    public let headers: [String: String]
    public let body: Data?

    public init(
        host: String, method: Method, path: String, query: [URLQueryItem] = [],
        headers: [String: String] = [:], body: Data? = nil
    ) {
        self.host = host
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }
}

public protocol GitHubTransporting: Sendable {
    func send(_ request: GitHubRequest) async throws -> (data: Data, response: HTTPURLResponse)
}

public struct GitHubCacheEntry: Codable, Sendable {
    public let data: Data
    public let eTag: String?
    public let storedAt: Date

    public init(data: Data, eTag: String?, storedAt: Date) {
        self.data = data
        self.eTag = eTag
        self.storedAt = storedAt
    }
}

/// Stores disposable response data. Keys must be scoped to requests and viewers without including credentials.
public protocol GitHubCaching: Sendable {
    func entry(for key: String) async throws -> GitHubCacheEntry?
    func store(_ entry: GitHubCacheEntry, for key: String) async throws
}
