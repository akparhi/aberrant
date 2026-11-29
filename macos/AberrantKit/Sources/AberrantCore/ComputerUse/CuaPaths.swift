import Foundation

public struct CuaPaths: Sendable {
    public let helperBundle: URL
    public let socket: URL

    public var executable: URL {
        helperBundle.appendingPathComponent("Contents/MacOS/cua-driver")
    }

    /// `applicationsDirectory` is where `install.ts` puts the helper beside Aberrant.
    public init(
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        userID: UInt32 = getuid()
    ) {
        helperBundle = applicationsDirectory.appendingPathComponent("Aberrant Computer Use.app", isDirectory: true)
        let suffix = "aberrant-cua-\(userID)/cua.sock"
        let candidate = temporaryDirectory.appendingPathComponent(suffix)
        // Darwin's 104-byte sun_path must also fit a terminating NUL.
        socket = candidate.path.utf8.count < 104 ? candidate : URL(fileURLWithPath: "/tmp/\(suffix)")
    }
}
