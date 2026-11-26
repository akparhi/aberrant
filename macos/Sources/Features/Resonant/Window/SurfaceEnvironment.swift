import Foundation
import os
import ResonantCore

/// Puts the tab variables of PLAN 1.6 in every surface of a tab: its first one and, through the
/// controller's `newSplit` override, each split, which upstream starts without the parent's environment.
/// Variables the app inherited from the user's shell pass through untouched.
@MainActor
final class SurfaceEnvironment: SplitEnvironment {
    private static let logger = Logger(subsystem: "resonant", category: "surface-environment")

    private let socket: URL
    private let tokens: TokenStore
    // yagni: entries of closed tabs stay until the window goes; prune on discard if tab churn ever matters.
    /// The token each tab's surfaces share. Minting revokes the tab's previous token, so a split must reuse it.
    private var tokensByTab: [TabID: TabToken] = [:]

    init(socket: URL, tokens: TokenStore) {
        self.socket = socket
        self.tokens = tokens
    }

    func configuration(for tab: TabID, base: Ghostty.SurfaceConfiguration?) -> Ghostty.SurfaceConfiguration? {
        var config = base ?? Ghostty.SurfaceConfiguration()
        config.environmentVariables["RESONANT_SOCKET"] = socket.path
        config.environmentVariables["RESONANT_TAB_ID"] = tab.rawValue.uuidString
        config.environmentVariables["CLAUDE_CODE_ENABLE_TODO_TOOLS"] = "1"
        if let token = token(for: tab) {
            config.environmentVariables["RESONANT_TAB_TOKEN"] = token.rawValue
        } else {
            config.environmentVariables.removeValue(forKey: "RESONANT_TAB_TOKEN")
        }
        return config
    }

    /// The tab's live token, minted when it has none or its last one was revoked, as on close and restore.
    private func token(for tab: TabID) -> TabToken? {
        let result = Result { try Self.waitFor { [tokens, cached = tokensByTab[tab]] in
            if let cached, await tokens.resolve(cached.rawValue) == .tab(tab) { return cached }
            return try await tokens.mint(for: tab)
        } }
        switch result {
        case .success(let token):
            tokensByTab[tab] = token
            return token
        case .failure(let error):
            tokensByTab.removeValue(forKey: tab)
            Self.logger.error("No token for a new surface: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Runs `work` on the token store and blocks until it returns. A surface's configuration is built
    /// synchronously, and `TokenStore` never waits on the main actor, so the wait cannot deadlock.
    private nonisolated static func waitFor(
        _ work: @escaping @Sendable () async throws -> TabToken
    ) throws -> TabToken {
        let done = DispatchSemaphore(value: 0)
        let outcome = OSAllocatedUnfairLock<Result<TabToken, any Error>?>(initialState: nil)
        Task.detached {
            let result: Result<TabToken, any Error>
            do { result = .success(try await work()) } catch { result = .failure(error) }
            outcome.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        return try outcome.withLock { $0! }.get()
    }
}
