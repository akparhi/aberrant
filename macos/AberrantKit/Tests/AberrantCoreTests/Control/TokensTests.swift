import CryptoKit
import Foundation
import AberrantCore
import Testing

struct TokensTests {
    @Test func mintsDistinctTokensAndRevokesOnlyTheNamedTab() async throws {
        let store = TokenStore()
        let firstTab = TabID(rawValue: UUID())
        let secondTab = TabID(rawValue: UUID())
        let first = try await store.mint(for: firstTab)
        let second = try await store.mint(for: secondTab)
        let firstByteCount = Data(base64Encoded: first.rawValue)?.count
        let secondByteCount = Data(base64Encoded: second.rawValue)?.count
        let distinct = first.rawValue != second.rawValue
        #expect(firstByteCount == 32)
        #expect(secondByteCount == 32)
        #expect(distinct)
        #expect(await store.resolve(first.rawValue) == .tab(firstTab))
        #expect(await store.resolve(second.rawValue) == .tab(secondTab))

        let replacement = try await store.mint(for: firstTab)
        #expect(await store.resolve(first.rawValue) == .none)
        #expect(await store.resolve(replacement.rawValue) == .tab(firstTab))

        let credential = try #require(TokenStore.Credential(replacement.rawValue))
        #expect(await store.resolve(credential: credential) == .tab(firstTab))
        await store.revoke(firstTab)
        await store.revoke(firstTab)
        #expect(await store.resolve(credential: credential) == .none)
        #expect(await store.resolve(second.rawValue) == .tab(secondTab))
    }

    @Test func harnessScopeRequiresAnExplicitNonemptyStartupCredential() async {
        let credential = "fixture-harness-credential"
        let normal = TokenStore()
        let empty = TokenStore(harnessToken: "")
        let harness = TokenStore(harnessToken: credential)
        #expect(!normal.harnessEnabled)
        #expect(!empty.harnessEnabled)
        #expect(harness.harnessEnabled)
        #expect(await normal.resolve(credential) == .none)
        #expect(await empty.resolve("") == .none)
        #expect(await harness.resolve(nil) == .none)
        #expect(await harness.resolve("unrecognized") == .none)
        #expect(await harness.resolve(credential) == .harness)
    }

    @Test func storeRetainsDigestsAndDropsRevokedDigests() async throws {
        let harness = "fixture-harness-credential"
        let store = TokenStore(harnessToken: harness)
        let tab = TabID(rawValue: UUID())
        let token = try await store.mint(for: tab)
        let tabDigest = SHA256.hash(data: Data(token.rawValue.utf8))
        let harnessDigest = SHA256.hash(data: Data(harness.utf8))
        let active = await storedDigests(store, credentials: [token.rawValue, harness])
        #expect(active == [tabDigest, harnessDigest])
        await store.revoke(tab)
        let remaining = await storedDigests(store, credentials: [token.rawValue, harness])
        #expect(remaining == [harnessDigest])
    }

    @Test func tokenDiagnosticsRedactPlaintext() async throws {
        let token = try await TokenStore().mint(for: TabID(rawValue: UUID()))
        var dumpOutput = ""
        dump(token, to: &dumpOutput)
        let displays = [String(describing: token), String(reflecting: token), dumpOutput]
        let exposesToken = displays.contains { $0.contains(token.rawValue) }
        #expect(!exposesToken)
    }

    private func storedDigests(_ store: isolated TokenStore, credentials: [String]) -> Set<SHA256.Digest> {
        let credentialBytes = credentials.map { Data($0.utf8) } + credentials.compactMap { Data(base64Encoded: $0) }
        var digests = Set<SHA256.Digest>()
        func inspect(_ value: Any) {
            if let digest = value as? SHA256.Digest {
                digests.insert(digest)
                return
            }
            if let string = value as? String {
                let retainsSecret = credentials.contains(string)
                #expect(!retainsSecret)
            } else if let data = value as? Data {
                let retainsSecret = credentialBytes.contains(data)
                #expect(!retainsSecret)
            } else if let bytes = value as? [UInt8] {
                let retainsSecret = credentialBytes.contains(Data(bytes))
                #expect(!retainsSecret)
            }
            for child in Mirror(reflecting: value).children {
                inspect(child.value)
            }
        }
        inspect(store)
        return digests
    }
}
