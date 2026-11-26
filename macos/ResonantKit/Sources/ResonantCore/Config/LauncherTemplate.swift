import Foundation

public enum LauncherTemplate {
    public static func expand(
        _ launcher: Launcher,
        launchFiles: AgentLaunchFiles.Paths,
        resonantExecutable: String = "resonant"
    ) -> String {
        expand(
            launcher.run,
            claudeSettingsPath: launchFiles.claudeSettings.path,
            mcpConfigPath: launchFiles.mcpConfig(computerUse: launcher.computerUse).path,
            computerUse: launcher.computerUse,
            resonantExecutable: resonantExecutable
        )
    }

    /// `mcpConfigPath` must name the config that matches `computerUse`, so Claude and Codex attach the same servers.
    public static func expand(
        _ template: String,
        claudeSettingsPath: String,
        mcpConfigPath: String,
        computerUse: Bool = false,
        resonantExecutable: String = "resonant"
    ) -> String {
        let claudeFlags = [
            "--settings", shellWord(claudeSettingsPath), "--strict-mcp-config", "--mcp-config", shellWord(mcpConfigPath),
        ].joined(separator: " ")
        let codexFlags = codexFlags(executable: resonantExecutable, computerUse: computerUse)
        let usesClaude = template.contains("{claude.flags}")
        let command = template.replacing(/\{(?:claude|codex)\.flags\}/) { match in
            match.output == "{claude.flags}" ? claudeFlags : codexFlags
        }
        guard usesClaude else { return command }
        return "(export CLAUDE_CODE_ENABLE_TODO_TOOLS=1 || exit; \(command)\n)"
    }

    private static func codexFlags(executable: String, computerUse: Bool) -> String {
        let program = tomlString(executable)
        let hook = tomlString("\(shellWord(executable)) hook codex")
        var overrides = codexServer("resonant", program: program, arguments: ["mcp"]) + [
            #"notify=[\#(program),"hook","codex"]"#,
            #"hooks.SessionStart=[{ hooks = [{ type = "command", command = \#(hook) }] }]"#,
        ]
        if let cua = CuaMcpServer.registration(computerUse: computerUse) {
            overrides += codexServer(cua.name, program: program, arguments: cua.arguments)
        }
        return overrides.map { "-c \(shellWord($0))" }.joined(separator: " ")
    }

    /// Codex passes an MCP server only the variables its `env_vars` allowlist names.
    private static func codexServer(_ name: String, program: String, arguments: [String]) -> [String] {
        let args = arguments.map(tomlString).joined(separator: ",")
        return [
            "mcp_servers.\(name).command=\(program)",
            "mcp_servers.\(name).args=[\(args)]",
            #"mcp_servers.\#(name).env_vars=["RESONANT_TAB_ID","RESONANT_TAB_TOKEN","RESONANT_SOCKET"]"#,
        ]
    }

    private static func shellWord(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func tomlString(_ value: String) -> String {
        var quoted = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"", "\\": quoted += "\\\(scalar)"
            case "\u{0}"..."\u{1F}", "\u{7F}": quoted += String(format: "\\u%04X", scalar.value)
            default: quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }
}
