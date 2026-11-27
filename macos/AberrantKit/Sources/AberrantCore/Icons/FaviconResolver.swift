import Foundation

public enum FaviconResolver {
    public enum Resolution: Equatable, Sendable {
        case file(URL)
        case initialTile
    }

    // Candidate order adapted from t3code's ProjectFaviconResolver (MIT).
    private static let candidates = [
        "favicon.svg", "favicon.ico", "favicon.png",
        "public/favicon.svg", "public/favicon.ico", "public/favicon.png",
        "app/favicon.ico", "app/favicon.png", "app/icon.svg", "app/icon.png", "app/icon.ico",
        "src/favicon.ico", "src/favicon.svg",
        "src/app/favicon.ico", "src/app/icon.svg", "src/app/icon.png",
        "assets/icon.svg", "assets/icon.png", "assets/logo.svg", "assets/logo.png",
        ".idea/icon.svg", "Resources/AppIcon.icns", "AppIcon.icns",
    ]

    public static func resolve(projectRoot: URL, declaredIconPath: String? = nil) -> Resolution {
        guard projectRoot.isFileURL else { return .initialTile }
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL

        if let declaredIconPath, let icon = localFile(at: declaredIconPath, under: root) {
            return .file(icon)
        }
        for path in candidates {
            if let icon = localFile(at: path, under: root) { return .file(icon) }
        }
        if let icon = localFile(at: "web/favicon.png", under: root) { return .file(icon) }
        return .initialTile
    }

    private static func localFile(at path: String, under root: URL) -> URL? {
        guard !path.isEmpty, !path.utf8.contains(0), !path.split(separator: "/").contains("..") else {
            return nil
        }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        guard file.pathComponents.starts(with: root.pathComponents),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            return nil
        }
        return file
    }
}
