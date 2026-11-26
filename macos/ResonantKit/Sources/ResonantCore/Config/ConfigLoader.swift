import Foundation

public enum ConfigLoader {
    public enum ValidationError: LocalizedError, Equatable {
        case invalidName(String)
        case duplicateProjectName(String)
        case duplicateLauncherName(String)
        case invalidProjectColor(project: String, color: String)

        public var errorDescription: String? {
            switch self {
            case .invalidName(let name):
                "Config name must contain a letter or number: \(name.debugDescription)."
            case .duplicateProjectName(let name):
                "Duplicate project name or slug: \(name.debugDescription)."
            case .duplicateLauncherName(let name):
                "Duplicate launcher name or slug: \(name.debugDescription)."
            case .invalidProjectColor(let project, let color):
                "Invalid color \(color.debugDescription) for project \(project.debugDescription). Use a palette name or #RRGGBB."
            }
        }
    }

    public static func load(from url: URL) throws -> ResonantConfig {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ResonantConfig(themes: ThemeCatalog.defaults)
        }

        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let config = try decoder.decode(ConfigFile.self, from: data)
        let directory = url.deletingLastPathComponent()
        var projectIDs: Set<ProjectID> = []
        var launcherIDs: Set<LauncherID> = []

        let projects = try (config.projects ?? []).map { entry in
            let id = ProjectID(rawValue: try slug(entry.name))
            guard projectIDs.insert(id).inserted else { throw ValidationError.duplicateProjectName(entry.name) }
            let cwd = fileURL(entry.cwd, relativeTo: directory)
            return Project(
                id: id,
                name: entry.name,
                cwd: cwd,
                color: try projectColor(entry.color ?? "charcoal", project: entry.name),
                iconOverride: entry.iconOverride.map { fileURL($0, relativeTo: cwd) }
            )
        }
        let launchers = try (config.launchers ?? []).map { entry in
            let id = LauncherID(rawValue: try slug(entry.name))
            guard launcherIDs.insert(id).inserted else { throw ValidationError.duplicateLauncherName(entry.name) }
            return Launcher(
                id: id, name: entry.name, run: entry.run, mode: entry.mode ?? .initialInput,
                computerUse: entry.computerUse ?? true
            )
        }
        return ResonantConfig(
            projects: projects,
            launchers: launchers,
            themes: config.themes ?? ThemeCatalog.defaults,
            shortcuts: config.shortcuts ?? [:],
            externalEditor: config.externalEditor
        )
    }

    private static func slug(_ name: String) throws -> String {
        let slug = name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        guard !slug.isEmpty else { throw ValidationError.invalidName(name) }
        return slug
    }

    private static func fileURL(_ path: String, relativeTo directory: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let base = URL(fileURLWithPath: directory.path, isDirectory: true)
        return URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL
    }

    private static let paletteNames: Set<String> = [
        "amber", "aqua", "blue", "brown", "charcoal", "crimson", "green", "indigo",
        "magenta", "navy", "olive", "orange", "purple", "red", "rose", "teal",
    ]

    private static func projectColor(_ value: String, project: String) throws -> ProjectColor {
        let name = value.lowercased()
        if paletteNames.contains(name) { return .named(name) }
        if value.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil { return .hex(value) }
        throw ValidationError.invalidProjectColor(project: project, color: value)
    }

    private struct ConfigFile: Decodable {
        struct ProjectEntry: Decodable {
            let name: String
            let cwd: String
            let color: String?
            let iconOverride: String?
        }

        struct LauncherEntry: Decodable {
            let name: String
            let run: String
            let mode: LauncherMode?
            let computerUse: Bool?
        }

        let projects: [ProjectEntry]?
        let launchers: [LauncherEntry]?
        let themes: [ThemePair]?
        let shortcuts: [String: String]?
        let externalEditor: String?
    }
}
