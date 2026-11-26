import Foundation
import Security

public struct TabToken: Sendable, CustomStringConvertible, CustomReflectable {
    public let rawValue: String

    public enum MintError: Error {
        case randomSourceFailed(OSStatus)
    }

    init() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw MintError.randomSourceFailed(status) }
        rawValue = Data(bytes).base64EncodedString()
    }

    public var description: String { "TabToken(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .struct) }
}
