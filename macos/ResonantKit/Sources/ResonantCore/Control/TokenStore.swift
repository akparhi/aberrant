import CryptoKit
import Foundation

public actor TokenStore {
    public struct Credential: Sendable {
        fileprivate let digest: SHA256.Digest

        public init?(_ token: String?) {
            guard let token, !token.isEmpty else { return nil }
            digest = TokenStore.digest(token)
        }
    }

    private var tabsByDigest: [SHA256.Digest: TabID] = [:]
    private let harnessDigest: SHA256.Digest?
    public nonisolated let harnessEnabled: Bool

    public init(harnessToken: String? = nil) {
        let digest = Credential(harnessToken)?.digest
        harnessDigest = digest
        harnessEnabled = digest != nil
    }

    public func mint(for tabID: TabID) throws -> TabToken {
        while true {
            let token = try TabToken()
            let digest = Self.digest(token.rawValue)
            guard digest != harnessDigest, tabsByDigest[digest] == nil else { continue }
            revoke(tabID)
            tabsByDigest[digest] = tabID
            return token
        }
    }

    public func resolve(_ token: String?) -> ControlScope {
        resolve(credential: Credential(token))
    }

    public func resolve(credential: Credential?) -> ControlScope {
        guard let digest = credential?.digest else { return .none }
        if digest == harnessDigest { return .harness }
        return tabsByDigest[digest].map(ControlScope.tab) ?? .none
    }

    public func revoke(_ tabID: TabID) {
        if let digest = tabsByDigest.first(where: { $0.value == tabID })?.key {
            tabsByDigest.removeValue(forKey: digest)
        }
    }

    private static func digest(_ token: String) -> SHA256.Digest {
        SHA256.hash(data: Data(token.utf8))
    }
}
