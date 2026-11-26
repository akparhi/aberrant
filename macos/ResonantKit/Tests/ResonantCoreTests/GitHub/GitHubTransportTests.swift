import Foundation
import os
import ResonantCore
import Testing

@Suite struct GitHub_Transport {
    @Test func capsConcurrentRequestsAtFour() async throws {
        let requests = OSAllocatedUnfairLock(initialState: (active: 0, peak: 0, total: 0))
        let fixture = try TransportFixture { stub in
            requests.withLock { state in
                state.active += 1
                state.peak = max(state.peak, state.active)
                state.total += 1
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(150)) {
                requests.withLock { $0.active -= 1 }
                stub.respond(status: 200)
            }
        }
        defer { fixture.close() }
        let transport = fixture.transport
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    try await transport.send(GitHubRequest(host: "github.com", method: .get, path: "/repos")).response.statusCode
                }
            }
            for try await status in group { #expect(status == 200) }
        }
        #expect(requests.withLock { $0.total } == 12)
        #expect(requests.withLock { $0.peak } == 4)
    }

    @Test(arguments: [Limit.retryAfter, Limit.reset])
    func rateLimitHeadersDelayLaterRequests(_ limit: Limit) async throws {
        let clock = ContinuousClock()
        let arrivals = OSAllocatedUnfairLock(initialState: [ContinuousClock.Instant]())
        let fixture = try TransportFixture { stub in
            let first = arrivals.withLock { arrivals in
                arrivals.append(clock.now)
                return arrivals.count == 1
            }
            if first {
                stub.respond(status: limit.status, headers: limit.headers)
            } else {
                stub.respond(status: 200)
            }
        }
        defer { fixture.close() }
        let request = GitHubRequest(host: "github.com", method: .post, path: "/graphql")
        let limited = try await fixture.transport.send(request)
        #expect(limited.response.statusCode == limit.status)
        let next = try await fixture.transport.send(request)
        #expect(next.response.statusCode == 200)
        let times = arrivals.withLock { $0 }
        try #require(times.count == 2)
        #expect(times[0].duration(to: times[1]) >= .milliseconds(900))
    }

    @Test func sendsAuthenticatedConditionalRequestToOverride() async throws {
        let received = OSAllocatedUnfairLock(initialState: Optional<URLRequest>.none)
        let fixture = try TransportFixture { stub in
            received.withLock { $0 = stub.request }
            stub.respond(status: 304)
        }
        defer { fixture.close() }
        let result = try await fixture.transport.send(GitHubRequest(
            host: "github.com", method: .get, path: "/repos/example/project/pulls/1/files",
            query: [URLQueryItem(name: "page", value: "2")], headers: ["If-None-Match": "\"saved\""]
        ))
        #expect(result.response.statusCode == 304)
        let outgoing = try #require(received.withLock { $0 })
        #expect(outgoing.url?.absoluteString == "\(fixture.baseURL.absoluteString)/repos/example/project/pulls/1/files?page=2")
        #expect(outgoing.httpMethod == "GET")
        #expect(outgoing.value(forHTTPHeaderField: "If-None-Match") == "\"saved\"")
        #expect(outgoing.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
    }

    enum Limit: Sendable {
        case retryAfter, reset

        var status: Int {
            switch self {
            case .retryAfter: 429
            case .reset: 403
            }
        }

        var headers: [String: String] {
            switch self {
            case .retryAfter: ["Retry-After": "1"]
            case .reset: [
                "X-RateLimit-Remaining": "0",
                "X-RateLimit-Reset": String(Int(Date.now.timeIntervalSince1970.rounded(.up)) + 1),
            ]
            }
        }
    }
}

private struct TransportFixture {
    let baseURL: URL
    let transport: GitHubTransport
    private let session: URLSession

    init(handler: @escaping TransportURLProtocol.Handler) throws {
        let host = "fixture-\(UUID().uuidString.lowercased()).invalid"
        baseURL = try #require(URL(string: "http://\(host)/fixture"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TransportURLProtocol.self]
        session = URLSession(configuration: configuration)
        transport = GitHubTransport(credentials: Credentials(), session: session, baseURL: baseURL)
        TransportURLProtocol.handlers.withLock { $0[host] = handler }
    }

    func close() {
        session.invalidateAndCancel()
        if let host = baseURL.host {
            _ = TransportURLProtocol.handlers.withLock { $0.removeValue(forKey: host) }
        }
    }

    private struct Credentials: GitHubCredentialProviding {
        func token(for host: String) async throws -> String {
            guard host == "github.com" else { throw URLError(.userAuthenticationRequired) }
            return "fixture-token"
        }
    }
}

private final class TransportURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (TransportURLProtocol) -> Void
    static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = request.url?.host.flatMap { host in Self.handlers.withLock { $0[host] } }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        handler(self)
    }

    override func stopLoading() {}

    func respond(status: Int, headers: [String: String] = [:]) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
