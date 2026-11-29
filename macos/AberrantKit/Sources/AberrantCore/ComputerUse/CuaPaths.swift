import Foundation

public struct CuaPaths: Sendable {
    public let helperBundle: URL
    /// Where the serving daemon listens. Each helper install gets its own, so an isolated Aberrant never meets the
    /// user's daemon.
    public let socket: URL
    /// Where a short-lived helper answers Settings' permission reads, away from the serving daemon.
    public let grantsSocket: URL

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
        var name = "aberrant-cua-\(userID)"
        if applicationsDirectory.standardizedFileURL.path != "/Applications" {
            // FNV-1a, because the name must be the same in every process that computes it.
            let hash = applicationsDirectory.standardizedFileURL.path.utf8
                .reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
            name += String(format: "-%08x", UInt32(truncatingIfNeeded: hash))
        }
        var directory = temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        // Darwin's 104-byte sun_path must also fit a terminating NUL.
        if directory.appendingPathComponent("grants.sock").path.utf8.count >= 104 {
            directory = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        }
        socket = directory.appendingPathComponent("cua.sock")
        grantsSocket = directory.appendingPathComponent("grants.sock")
    }
}
