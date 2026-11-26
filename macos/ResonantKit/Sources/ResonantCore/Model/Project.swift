import Foundation

public enum ProjectColor: Equatable, Sendable {
    case named(String)
    case hex(String)
}

public struct Project: Equatable, Sendable {
    public let id: ProjectID
    public var name: String
    public var cwd: URL
    public var color: ProjectColor
    public var iconOverride: URL?

    public init(id: ProjectID, name: String, cwd: URL, color: ProjectColor, iconOverride: URL? = nil) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.color = color
        self.iconOverride = iconOverride
    }
}
