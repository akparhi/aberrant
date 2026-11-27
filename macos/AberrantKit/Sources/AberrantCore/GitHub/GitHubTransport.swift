import Foundation

public actor GitHubTransport: GitHubTransporting {
    private let credentials: any GitHubCredentialProviding
    private let session: URLSession
    private let baseURL: String?
    private let clock = ContinuousClock()
    private var resumeAfter: [String: ContinuousClock.Instant] = [:]
    private var availableSlots = 4
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

    public init(
        credentials: any GitHubCredentialProviding,
        session: URLSession? = nil,
        baseURL: URL? = nil
    ) {
        self.credentials = credentials
        self.baseURL = baseURL?.absoluteString ?? ProcessInfo.processInfo.environment["ABERRANT_GITHUB_API"]
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    public func send(_ request: GitHubRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        let host = request.host.lowercased()
        var outgoing = URLRequest(url: try url(for: request, host: host))
        outgoing.httpMethod = request.method.rawValue
        outgoing.httpBody = request.body
        outgoing.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        for (name, value) in request.headers {
            outgoing.setValue(value, forHTTPHeaderField: name)
        }
        let token = try await credentials.token(for: request.host)
        outgoing.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        try await acquireSlot()
        while let deadline = resumeAfter[host], deadline > clock.now {
            releaseSlot()
            try await clock.sleep(until: deadline)
            try await acquireSlot()
        }
        defer { releaseSlot() }
        try Task.checkCancellation()

        let (data, response) = try await session.data(for: outgoing)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if let delay = Self.rateLimitDelay(for: response) {
            let deadline = clock.now + delay
            resumeAfter[host] = max(resumeAfter[host] ?? deadline, deadline)
        } else if let deadline = resumeAfter[host], deadline <= clock.now {
            resumeAfter.removeValue(forKey: host)
        }
        return (data, response)
    }

    private func url(for request: GitHubRequest, host: String) throws -> URL {
        var components: URLComponents
        if let baseURL {
            guard let override = URLComponents(string: baseURL),
                  let scheme = override.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = override.host, !host.isEmpty,
                  override.user == nil, override.password == nil,
                  override.query == nil, override.fragment == nil else {
                throw URLError(.badURL)
            }
            components = override
        } else {
            components = URLComponents()
            components.scheme = "https"
            components.host = host == "github.com" ? "api.github.com" : host
            if host != "github.com" {
                components.path = request.path == "/graphql" ? "/api" : "/api/v3"
            }
        }
        guard request.path.hasPrefix("/") else { throw URLError(.badURL) }
        if components.path.hasSuffix("/") { components.path.removeLast() }
        components.path += request.path
        components.queryItems = request.query.isEmpty ? nil : request.query
        guard let url = components.url, let destination = url.host, !destination.isEmpty else {
            throw URLError(.badURL)
        }
        return url
    }

    private func acquireSlot() async throws {
        if availableSlots > 0 {
            availableSlots -= 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func releaseSlot() {
        if waiters.isEmpty {
            availableSlots += 1
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private static func rateLimitDelay(for response: HTTPURLResponse) -> Duration? {
        let limited = response.statusCode == 403 || response.statusCode == 429
        let exhausted = response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
        let now = Date.now
        if limited, let retry = response.value(forHTTPHeaderField: "Retry-After") {
            if let seconds = UInt32(retry) { return .seconds(seconds) }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
            if let date = formatter.date(from: retry) {
                return .seconds(max(0, date.timeIntervalSince(now)))
            }
        }
        if exhausted,
           let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(UInt32.init) {
            return .seconds(max(0, Double(reset) - now.timeIntervalSince1970))
        }
        return response.statusCode == 429 || (limited && exhausted) ? .seconds(60) : nil
    }
}
