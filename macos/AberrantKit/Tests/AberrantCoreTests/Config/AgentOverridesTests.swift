import Foundation
import Testing
@testable import AberrantCore

struct AgentOverridesTests {
    @Test func parsesKeysAndBlankClears() throws {
        let settings = try Settings(text: """
        aberrant-claude-binary = /opt/claude
        aberrant-claude-args = --verbose
        aberrant-codex-binary = /opt/codex
        aberrant-codex-binary =
        """)
        #expect(settings.agents.claude == .init(binary: "/opt/claude", arguments: "--verbose"))
        #expect(settings.agents.codex == .init())
    }

    @Test func writeReplacesAddsAndRemovesKeepingOtherLines() {
        let text = "# comment\nfont-size = 12\naberrant-claude-binary = /old\n"
        let replaced = AgentOverrides.write(.claudeBinary, value: "/new", in: text)
        #expect(replaced == "# comment\nfont-size = 12\naberrant-claude-binary = /new\n")
        let added = AgentOverrides.write(.codexArgs, value: "--x", in: replaced)
        #expect(added == "# comment\nfont-size = 12\naberrant-claude-binary = /new\naberrant-codex-args = --x\n")
        let removed = AgentOverrides.write(.claudeBinary, value: " ", in: added)
        #expect(removed == "# comment\nfont-size = 12\naberrant-codex-args = --x\n")
    }

    @Test func writeRoundTripsThroughTempDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try AgentOverrides.write(.codexBinary, value: "/opt/codex", inDirectory: dir)
        #expect(try ConfigLoader.load(from: dir).agents.codex.binary == "/opt/codex")
    }

    @Test func launcherUsesConfiguredBinaryOnlyForBareAgentCommands() {
        let agents = AgentOverrides(claude: .init(binary: "/opt/my claude", arguments: "--verbose"), codex: .init(binary: "/opt/codex"))
        let claude = LauncherTemplate.expand("claude {claude.flags}", claudeSettingsPath: "/s", mcpConfigPath: "/m", agents: agents)
        #expect(claude.contains("'/opt/my claude' --settings '/s' --strict-mcp-config --mcp-config '/m' --verbose"))
        let expandedLauncher = LauncherTemplate.expand(
            Launcher(id: LauncherID(rawValue: "codex"), name: "Codex", run: "codex {codex.flags}"),
            launchFiles: .init(claudeSettings: URL(fileURLWithPath: "/s"), mcpConfig: URL(fileURLWithPath: "/m"), computerUseMcpConfig: URL(fileURLWithPath: "/c")),
            agents: agents
        )
        #expect(expandedLauncher.hasPrefix("'/opt/codex' -c "))
        let other = AgentOverrides(claude: .init(binary: "/opt/claude")).applyBinary(to: "switchboard claude")
        #expect(other == "switchboard claude")
        #expect(agents.applyBinary(to: "claudex") == "claudex")
    }

    @Test func launcherAcceptsACommandNameOrAHomeRelativePath() {
        #expect(AgentOverrides(claude: .init(binary: "switchboard")).applyBinary(to: "claude --x") == "'switchboard' --x")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(AgentOverrides(codex: .init(binary: "~/bin/codex")).applyBinary(to: "codex") == "'\(home)/bin/codex'")
    }
}
