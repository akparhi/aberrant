import Foundation
import os

/// Seeds `theme.ghostty` (D12) with Oldest House when it does not exist yet, so a fresh install opens themed.
/// An existing file is never touched: it holds the user's last applied theme.
enum FirstLaunchTheme {
    private static let logger = Logger(subsystem: "aberrant", category: "theme")
    static let name = "Oldest House"

    static func create(at file: URL) {
        let files = FileManager.default
        guard !files.fileExists(atPath: file.path) else { return }
        do {
            // The state directory also holds the control socket, which requires mode 0700.
            try files.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try Data("theme = \(name)\n".utf8).write(to: file, options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            return
        } catch {
            logger.error("Could not create theme.ghostty: \(error.localizedDescription, privacy: .public)")
        }
    }
}
