import Foundation

public struct ProjectID: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct TabID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(rawValue: UUID) {
        self.rawValue = rawValue
    }
}

public struct LauncherID: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct RepoPath: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// An absolute path (a config file outside every project) stands alone; any other resolves under `root`.
    public func url(in root: URL) -> URL {
        rawValue.hasPrefix("/") ? URL(fileURLWithPath: rawValue) : root.appendingPathComponent(rawValue)
    }
}
