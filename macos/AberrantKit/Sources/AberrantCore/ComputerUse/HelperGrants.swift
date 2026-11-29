import Foundation

/// The helper's grants, parsed from `cua-driver call check_permissions {"prompt":false}`.
public struct HelperGrants: Equatable, Sendable {
    public enum Failure: Error, Equatable {
        /// Not the object `check_permissions` prints, for example a refusal or a pending-gate message.
        case malformed
        /// macOS charged the check to another process, so the booleans say nothing about the helper.
        case attributedElsewhere(String)
    }

    public let accessibility: Bool
    public let screenRecording: Bool

    public init(accessibility: Bool, screenRecording: Bool) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
    }

    /// `helperBundleID` is the installed helper's own id. A check whose responsible process is anything else, as when
    /// the helper runs as Aberrant's child, is rejected rather than reported as the helper's.
    public init(checkPermissionsOutput output: Data, helperBundleID: String) throws {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: output) else { throw Failure.malformed }
        guard wire.source.responsibleBundleID == helperBundleID else {
            throw Failure.attributedElsewhere(wire.source.responsibleBundleID)
        }
        self.init(accessibility: wire.accessibility, screenRecording: wire.screenRecording)
    }

    public subscript(_ permission: HelperPermission) -> Bool {
        switch permission {
        case .accessibility: accessibility
        case .screenRecording: screenRecording
        }
    }

    private struct Wire: Decodable {
        struct Source: Decodable {
            let responsibleBundleID: String

            enum CodingKeys: String, CodingKey { case responsibleBundleID = "responsible_bundle_id" }
        }

        let accessibility: Bool
        let screenRecording: Bool
        let source: Source

        enum CodingKeys: String, CodingKey {
            case accessibility
            case screenRecording = "screen_recording"
            case source
        }
    }
}
