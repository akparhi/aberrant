import Foundation

/// Static launch files that `LauncherTemplate` points Claude at. They hold no token:
/// the tab's credentials travel in the environment, so identical bytes serve every tab.
public enum AgentLaunchFiles {
    public struct Paths: Equatable, Sendable {
        public let claudeSettings: URL
        public let mcpConfig: URL
    }

    private static let hookEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "Notification", "Stop", "SessionEnd",
    ]

    /// Writes both files into `directory`. Safe to repeat: output is deterministic and
    /// a file whose bytes already match is left untouched.
    @discardableResult
    public static func write(to directory: URL, resonantExecutable: String = "resonant") throws -> Paths {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let paths = Paths(
            claudeSettings: directory.appending(path: "claude-settings.json"),
            mcpConfig: directory.appending(path: "mcp.json")
        )
        try writeIfChanged(settingsJSON(resonantExecutable: resonantExecutable), to: paths.claudeSettings)
        try writeIfChanged(mcpJSON(resonantExecutable: resonantExecutable), to: paths.mcpConfig)
        return paths
    }

    static func settingsJSON(resonantExecutable: String) throws -> Data {
        let command = "'" + resonantExecutable.replacingOccurrences(of: "'", with: "'\\''") + "' hook claude"
        let hook: [String: Any] = ["type": "command", "command": command, "timeout": 5]
        let hooks = Dictionary(uniqueKeysWithValues: hookEvents.map { ($0, [["hooks": [hook]]]) })
        return try encode(["hooks": hooks])
    }

    static func mcpJSON(resonantExecutable: String) throws -> Data {
        try encode(["mcpServers": ["resonant": ["command": resonantExecutable, "args": ["mcp"]]]])
    }

    private static func encode(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
    }

    private static func writeIfChanged(_ data: Data, to url: URL) throws {
        if let existing = try? Data(contentsOf: url), existing == data { return }
        try data.write(to: url, options: .atomic)
    }
}
