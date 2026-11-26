import Foundation

public enum LauncherTemplate {
    public static func expand(
        _ template: String,
        claudeSettingsPath: String,
        mcpConfigPath: String,
        resonantExecutable: String = "resonant"
    ) -> String {
        let claudeFlags = [
            "--settings", shellWord(claudeSettingsPath), "--strict-mcp-config", "--mcp-config", shellWord(mcpConfigPath),
        ].joined(separator: " ")
        let codexFlags = codexFlags(executable: resonantExecutable)
        let usesClaude = template.contains("{claude.flags}")
        let command = template.replacing(/\{(?:claude|codex)\.flags\}/) { match in
            match.output == "{claude.flags}" ? claudeFlags : codexFlags
        }
        guard usesClaude else { return command }
        return "(unset CLAUDE_CODE_TASK_LIST_ID && export CLAUDE_CODE_ENABLE_TODO_TOOLS=1 || exit; \(command)\n)"
    }

    private static func codexFlags(executable: String) -> String {
        let program = tomlString(executable)
        let hook = tomlString("\(shellWord(executable)) hook codex")
        let overrides = [
            "mcp_servers.resonant.command=\(program)",
            #"mcp_servers.resonant.args=["mcp"]"#,
            #"mcp_servers.resonant.env_vars=["RESONANT_TAB_ID","RESONANT_TAB_TOKEN","RESONANT_SOCKET"]"#,
            #"notify=[\#(program),"hook","codex"]"#,
            #"hooks.SessionStart=[{ hooks = [{ type = "command", command = \#(hook) }] }]"#,
        ]
        return overrides.map { "-c \(shellWord($0))" }.joined(separator: " ")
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
