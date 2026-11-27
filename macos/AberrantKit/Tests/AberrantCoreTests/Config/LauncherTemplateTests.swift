import Foundation
import AberrantCore
import Testing

struct LauncherTemplateTests {
    @Test func claudeReceivesFlagsAndTodoToolsKeepingTheTaskList() throws {
        let settings = "/Library/Application Support/Aberrant's settings.json"
        let mcp = "/Library/Application Support/{codex.flags}/mcp.json"
        let command = LauncherTemplate.expand(
            "switchboard --model haiku {claude.flags}; # custom launcher",
            claudeSettingsPath: settings,
            mcpConfigPath: mcp
        )
        let words = try runShell("""
            switchboard() {
                printf '%s\\0' "$CLAUDE_CODE_ENABLE_TODO_TOOLS" "${CLAUDE_CODE_TASK_LIST_ID-unset}" "$@"
            }
            \(command)
            printf '%s\\0' "$CLAUDE_CODE_ENABLE_TODO_TOOLS" "$CLAUDE_CODE_TASK_LIST_ID"
            """)
        #expect(words == [
            "1", "inherited-list", "--model", "haiku", "--settings", settings, "--strict-mcp-config", "--mcp-config", mcp,
            "0", "inherited-list",
        ])
    }

    @Test func codexReceivesConfigurationOverridesAsSingleArguments() throws {
        let executable = "/Library/Application Support/Aberrant's CLI"
        let command = LauncherTemplate.expand(
            "codex {codex.flags} --no-daemon",
            claudeSettingsPath: "/settings.json",
            mcpConfigPath: "/mcp.json",
            aberrantExecutable: executable
        )
        let words = try runShell("""
            codex() { printf '%s\\0' "$@"; }
            \(command)
            """)
        #expect(words == [
            "-c", #"mcp_servers.aberrant.command="/Library/Application Support/Aberrant's CLI""#,
            "-c", #"mcp_servers.aberrant.args=["mcp"]"#,
            "-c", #"mcp_servers.aberrant.env_vars=["ABERRANT_TAB_ID","ABERRANT_TAB_TOKEN","ABERRANT_SOCKET"]"#,
            "-c", #"notify=["/Library/Application Support/Aberrant's CLI","hook","codex"]"#,
            "-c", #"hooks.SessionStart=[{ hooks = [{ type = "command", command = "'/Library/Application Support/Aberrant'\\''s CLI' hook codex" }] }]"#,
            "--no-daemon",
        ])
    }

    @Test func leavesTemplateWithoutKnownPlaceholdersUnchanged() {
        let command = "  git status; printf '%s\\n' '{other.flags}'  "
        #expect(LauncherTemplate.expand(command, claudeSettingsPath: "/settings.json", mcpConfigPath: "/mcp.json") == command)
    }

    private func runShell(_ script: String) throws -> [String] {
        let shell = Process()
        let output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-f", "-c", script]
        shell.environment = ["CLAUDE_CODE_ENABLE_TODO_TOOLS": "0", "CLAUDE_CODE_TASK_LIST_ID": "inherited-list"]
        shell.standardOutput = output
        try shell.run()
        let stdout = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        try #require(shell.terminationStatus == 0)
        return try stdout.split(separator: 0).map { word in
            try #require(String(data: word, encoding: .utf8))
        }
    }
}
