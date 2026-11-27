import Foundation
import AberrantCore
import Testing

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current.addTimeInterval(seconds) } }
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = []
    func record(_ host: String) { lock.withLock { hosts.append(host) } }
    var all: [String] { lock.withLock { hosts } }
}

@Suite("GitHub.Credentials") struct GitHub_Credentials {
    static let stub = "ghp_STUBTOKEN_do_not_leak_0123456789"

    private func make(
        _ clock: Clock, _ calls: Calls, result: @escaping @Sendable (String) throws -> String = { _ in stub }
    ) -> GitHubCredentials {
        GitHubCredentials(now: { clock.now }, lookup: { host in
            calls.record(host)
            return try result(host)
        })
    }

    @Test func holdsTokenForFiveMinutesThenLooksUpAgain() async throws {
        let clock = Clock(), calls = Calls()
        let credentials = make(clock, calls) { _ in Self.stub + "\n" }

        #expect(try await credentials.token(for: "github.com") == Self.stub)
        clock.advance(299)
        #expect(try await credentials.token(for: "github.com") == Self.stub)
        #expect(calls.all == ["github.com"])

        clock.advance(2)
        #expect(try await credentials.token(for: "github.com") == Self.stub)
        #expect(calls.all == ["github.com", "github.com"])
    }

    @Test func eachHostHasItsOwnEntry() async throws {
        let clock = Clock(), calls = Calls()
        let credentials = make(clock, calls)
        _ = try await credentials.token(for: "github.com")
        _ = try await credentials.token(for: "ghe.example.com")
        _ = try await credentials.token(for: "github.com")
        #expect(calls.all == ["github.com", "ghe.example.com"])
    }

    @Test func forgetDropsTheToken() async throws {
        let clock = Clock(), calls = Calls()
        let credentials = make(clock, calls)
        _ = try await credentials.token(for: "github.com")
        await credentials.forget()
        _ = try await credentials.token(for: "github.com")
        #expect(calls.all.count == 2)
    }

    @Test func failureAndEmptyOutputSurfaceAsUnavailable() async {
        struct Boom: Error, CustomStringConvertible { let description = "boom \(GitHub_Credentials.stub)" }
        let clock = Clock(), calls = Calls()
        let failing = make(clock, calls) { _ in throw Boom() }
        let empty = make(clock, calls) { _ in " \n" }

        await #expect(throws: GitHubCredentialError.unavailable(host: "github.com")) {
            try await failing.token(for: "github.com")
        }
        await #expect(throws: GitHubCredentialError.unavailable(host: "github.com")) {
            try await empty.token(for: "github.com")
        }
    }

    @Test func tokenAppearsInNoDescriptionOrErrorText() async throws {
        struct Boom: Error, CustomStringConvertible { let description = "boom \(GitHub_Credentials.stub)" }
        let clock = Clock(), calls = Calls()
        let credentials = make(clock, calls)
        _ = try await credentials.token(for: "github.com")
        let failing = make(clock, calls) { _ in throw Boom() }

        var lines = [
            String(describing: credentials), String(reflecting: credentials), "\(credentials)",
        ]
        do { _ = try await failing.token(for: "github.com") } catch {
            lines += [String(describing: error), String(reflecting: error), error.localizedDescription]
        }
        #expect(lines.count == 6)
        for line in lines { #expect(!line.contains(Self.stub)) }
    }
}
