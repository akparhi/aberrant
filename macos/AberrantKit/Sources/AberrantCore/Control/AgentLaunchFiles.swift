import Foundation

/// Static launch files that `LauncherTemplate` points Claude at. They hold no token:
/// the tab's credentials travel in the environment, so identical bytes serve every tab.
public enum AgentLaunchFiles {
    public struct Paths: Equatable, Sendable {
        public let claudeSettings: URL
        public let mcpConfig: URL
        public let computerUseMcpConfig: URL

        public func mcpConfig(computerUse: Bool) -> URL {
            computerUse ? computerUseMcpConfig : mcpConfig
        }
    }

    private static let hookEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification", "Stop",
        "SubagentStart", "SubagentStop", "SessionEnd",
    ]

    /// Writes the files into `directory`. Safe to repeat: output is deterministic and
    /// a file whose bytes already match is left untouched.
    @discardableResult
    public static func write(to directory: URL, aberrantExecutable: String = "aberrant") throws -> Paths {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let paths = Paths(
            claudeSettings: directory.appending(path: "claude-settings.json"),
            mcpConfig: directory.appending(path: "mcp.json"),
            computerUseMcpConfig: directory.appending(path: "mcp-computer-use.json")
        )
        try writeIfChanged(settingsJSON(aberrantExecutable: aberrantExecutable), to: paths.claudeSettings)
        try writeIfChanged(mcpJSON(aberrantExecutable: aberrantExecutable, computerUse: false), to: paths.mcpConfig)
        try writeIfChanged(
            mcpJSON(aberrantExecutable: aberrantExecutable, computerUse: true), to: paths.computerUseMcpConfig)
        return paths
    }

    static func settingsJSON(aberrantExecutable: String) throws -> Data {
        let command = "'" + aberrantExecutable.replacingOccurrences(of: "'", with: "'\\''") + "' hook claude"
        let hook: [String: Any] = ["type": "command", "command": command, "timeout": 5]
        let hooks = Dictionary(uniqueKeysWithValues: hookEvents.map { ($0, [["hooks": [hook]]]) })
        return try encode(["hooks": hooks])
    }

    static func mcpJSON(aberrantExecutable: String, computerUse: Bool) throws -> Data {
        var servers: [String: Any] = ["aberrant": ["command": aberrantExecutable, "args": ["mcp"]]]
        if let cua = CuaMcpServer.registration(computerUse: computerUse) {
            servers[cua.name] = ["command": aberrantExecutable, "args": cua.arguments]
        }
        return try encode(["mcpServers": servers])
    }

    private static func encode(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
    }

    private static func writeIfChanged(_ data: Data, to url: URL) throws {
        if let existing = try? Data(contentsOf: url), existing == data { return }
        try data.write(to: url, options: .atomic)
    }
}
