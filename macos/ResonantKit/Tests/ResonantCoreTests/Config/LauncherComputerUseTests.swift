import Foundation
import ResonantCore
import Testing

@Suite("Launcher.ComputerUse") struct Launcher_ComputerUse {
    private func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "LauncherComputerUse-\(UUID().uuidString)")
    }

    private func mcpServers(at url: URL) throws -> [String: [String: Any]] {
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(object["mcpServers"] as? [String: [String: Any]])
    }

    @Test func loaderReadsTheFlagAndDefaultsItOn() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "config.json")
        try Data("""
            {
              launchers: [
                { name: "Claude", run: "claude {claude.flags}" },
                { name: "Codex", run: "codex {codex.flags}", computerUse: false },
                { name: "Explicit", run: "claude {claude.flags}", computerUse: true },
              ],
            }
            """.utf8).write(to: url)

        let launchers = try ConfigLoader.load(from: url).launchers
        #expect(launchers.map(\.computerUse) == [true, false, true])
    }

    @Test func launchFilesRegisterTheCuaServerOnlyInTheComputerUseConfig() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory, resonantExecutable: "/bin/resonant")

        let plain = try mcpServers(at: paths.mcpConfig(computerUse: false))
        #expect(plain.keys.sorted() == ["resonant"])

        let withCua = try mcpServers(at: paths.mcpConfig(computerUse: true))
        #expect(withCua.keys.sorted() == ["resonant", "resonant-cua"])
        #expect(withCua["resonant-cua"]?["command"] as? String == "/bin/resonant")
        #expect(withCua["resonant-cua"]?["args"] as? [String] == ["cua", "mcp"])
    }

    @Test func launchFilesAreByteIdenticalAcrossTwoWrites() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try AgentLaunchFiles.write(to: directory, resonantExecutable: "/Apps/Resonant's/resonant")
        let files = [first.claudeSettings, first.mcpConfig(computerUse: false), first.mcpConfig(computerUse: true)]
        let before = try files.map { try Data(contentsOf: $0) }
        let second = try AgentLaunchFiles.write(to: directory, resonantExecutable: "/Apps/Resonant's/resonant")
        let after = try files.map { try Data(contentsOf: $0) }
        #expect(first == second)
        #expect(before == after)
    }

    @Test func claudeLauncherPointsAtTheConfigMatchingItsFlag() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory)
        let on = Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude {claude.flags}")
        var off = on
        off.computerUse = false

        #expect(LauncherTemplate.expand(on, launchFiles: paths).contains("--mcp-config '\(paths.computerUseMcpConfig.path)'"))
        #expect(LauncherTemplate.expand(off, launchFiles: paths).contains("--mcp-config '\(paths.mcpConfig.path)'"))
    }

    @Test func codexLauncherAddsTheCuaServerOnlyWithTheFlag() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory)
        let on = Launcher(id: LauncherID(rawValue: "codex"), name: "Codex", run: "codex {codex.flags}")
        var off = on
        off.computerUse = false

        let withCua = LauncherTemplate.expand(on, launchFiles: paths, resonantExecutable: "/bin/resonant")
        #expect(withCua.contains(#"-c 'mcp_servers.resonant-cua.command="/bin/resonant"'"#))
        #expect(withCua.contains(#"-c 'mcp_servers.resonant-cua.args=["cua","mcp"]'"#))
        #expect(withCua.contains(
            #"-c 'mcp_servers.resonant-cua.env_vars=["RESONANT_TAB_ID","RESONANT_TAB_TOKEN","RESONANT_SOCKET"]'"#))
        #expect(!LauncherTemplate.expand(off, launchFiles: paths).contains("resonant-cua"))
    }
}
