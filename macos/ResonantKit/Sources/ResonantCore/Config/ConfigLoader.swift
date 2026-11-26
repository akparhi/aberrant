import Foundation

/// Reads resonant's configuration directory. Settings live in `config` (Ghostty syntax, resonant's keys beside the
/// terminal's); the project list the sidebar manages stays in `resonant.json`.
public enum ConfigLoader {
    public static let settingsFileName = "config"
    public static let projectsFileName = "resonant.json"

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

    /// A `resonant-*` line in the settings file that resonant cannot use.
    public struct SettingsError: LocalizedError, Equatable {
        public let line: Int
        public let key: String
        public let reason: String

        public var errorDescription: String? { "\(ConfigLoader.settingsFileName):\(line): \(key): \(reason)" }
    }

    public static func load(from directory: URL) throws -> ResonantConfig {
        let settings = try readIfPresent(directory.appendingPathComponent(settingsFileName)).map(Settings.init(text:))
            ?? Settings()
        var launcherIDs: Set<LauncherID> = []
        for launcher in settings.launchers where !launcherIDs.insert(launcher.id).inserted {
            throw ValidationError.duplicateLauncherName(launcher.name)
        }
        return ResonantConfig(
            projects: try projects(in: directory),
            launchers: settings.launchers,
            themes: settings.themes ?? ThemeCatalog.defaults,
            shortcuts: settings.shortcuts,
            externalEditor: settings.externalEditor
        )
    }

    /// True when a core diagnostic is the core skipping a resonant key of the settings file at `path`. Resonant
    /// reads those keys itself; a `resonant-*` key in an included file keeps its diagnostic, since nothing reads it.
    /// The core's replay (after a reload, or for a conditional theme) re-reports file lines without their location,
    /// so a location-less `resonant-*` diagnostic is hidden too.
    public static func isResonantKeyDiagnostic(_ message: String, settingsFile path: String) -> Bool {
        if message.prefixMatch(of: #/resonant-[a-z-]+: /#) != nil { return true }
        return message.hasPrefix(path + ":")
            && message.dropFirst(path.count + 1).prefixMatch(of: /\d+:resonant-/) != nil
    }

    /// Writes the settings file on first launch: a header, every resonant key at its default commented out, then
    /// the settings an older resonant kept in `resonant.json`, as active lines. Never rewrites an existing file or
    /// `resonant.json`, so it runs once. Throws, and creates nothing, while `resonant.json` cannot be read.
    public static func createSettingsFileIfMissing(in directory: URL, defaultShortcuts: [String: String]) throws {
        let file = directory.appendingPathComponent(settingsFileName)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let moved = try movedSettings(from: directory.appendingPathComponent(projectsFileName))
        var lines = template(defaultShortcuts: defaultShortcuts)
        if !moved.isEmpty { lines += ["", "# Moved from resonant.json, which no longer holds settings."] + moved }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file, options: .withoutOverwriting)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            return
        }
    }

    static func slug(_ name: String) throws -> String {
        let slug = name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        guard !slug.isEmpty else { throw ValidationError.invalidName(name) }
        return slug
    }

    private static func readIfPresent(_ file: URL) throws -> String? {
        do {
            return try String(contentsOf: file, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private static func decodeIfPresent<File: Decodable>(_ type: File.Type, at file: URL) throws -> File? {
        guard let text = try readIfPresent(file) else { return nil }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(type, from: Data(text.utf8))
    }

    private static func projects(in directory: URL) throws -> [Project] {
        let entries = try decodeIfPresent(ProjectsFile.self, at: directory.appendingPathComponent(projectsFileName))?
            .projects ?? []
        var projectIDs: Set<ProjectID> = []
        return try entries.map { entry in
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
    }

    private static func template(defaultShortcuts: [String: String]) -> [String] {
        [
            "# Resonant settings, in Ghostty's syntax: one `key = value` per line, `#` starts a comment.",
            "# Ghostty keys work here and win over resonant's defaults. Resonant does not read",
            "# ~/.config/ghostty/config; to keep using it, add: config-file = ?~/.config/ghostty/config",
            "# Keys starting with resonant- are resonant's own. Lines below show their defaults.",
            "# A repeatable key adds one entry per line, and an empty value (resonant-launcher =) clears it.",
            "",
            "# Launch commands in the Workspace menu. mode is initial-input (typed into the shell, the default) or",
            "# exec; computer-use (default true) attaches the computer-use tools. {claude.flags} and {codex.flags}",
            "# expand to resonant's agent flags.",
            "# " + Settings.launcherLine(name: "Claude", run: "claude {claude.flags}", mode: .initialInput, computerUse: true),
            "",
            "# Themes the theme cycle steps through. The first resonant-theme line replaces this list.",
        ] + ThemeCatalog.defaults.map { "# " + Settings.themeLine($0) } + [
            "",
            "# Workspace menu shortcuts, command=keys. An empty binding (showChanges=) unbinds the command.",
        ] + defaultShortcuts.sorted { $0.key < $1.key }.map { "# " + Settings.shortcutLine(command: $0.key, keys: $0.value) } + [
            "",
            "# The editor Open in External Editor uses.",
            "# " + Settings.externalEditorLine("code"),
        ]
    }

    private static func movedSettings(from file: URL) throws -> [String] {
        guard let old = try decodeIfPresent(LegacySettings.self, at: file) else { return [] }
        let launchers = (old.launchers ?? []).map {
            Settings.launcherLine(name: $0.name, run: $0.run, mode: $0.mode ?? .initialInput, computerUse: $0.computerUse ?? true)
        }
        let themes = old.themes.map { $0.isEmpty ? ["resonant-theme ="] : $0.map(Settings.themeLine) } ?? []
        let shortcuts = (old.shortcuts ?? [:]).sorted { $0.key < $1.key }.map { Settings.shortcutLine(command: $0.key, keys: $0.value) }
        return launchers + themes + shortcuts + (old.externalEditor.map { [Settings.externalEditorLine($0)] } ?? [])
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

    private struct ProjectsFile: Decodable {
        struct Entry: Decodable {
            let name: String
            let cwd: String
            let color: String?
            let iconOverride: String?
        }

        let projects: [Entry]?
    }

    /// The settings resonant.json held before the settings file existed.
    private struct LegacySettings: Decodable {
        struct Launcher: Decodable {
            let name: String
            let run: String
            let mode: LauncherMode?
            let computerUse: Bool?
        }

        let launchers: [Launcher]?
        let themes: [ThemePair]?
        let shortcuts: [String: String]?
        let externalEditor: String?
    }
}
