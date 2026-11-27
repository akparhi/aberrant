import Foundation
import AberrantCore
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
        let url = directory.appending(path: ConfigLoader.settingsFileName)
        try Data("""
            aberrant-launcher = name:Claude,run:"claude {claude.flags}"
            aberrant-launcher = name:Codex,run:"codex {codex.flags}",computer-use:false
            aberrant-launcher = name:Explicit,run:"claude {claude.flags}",computer-use:true
            """.utf8).write(to: url)

        let launchers = try ConfigLoader.load(from: directory).launchers
        #expect(launchers.map(\.computerUse) == [true, false, true])
    }

    @Test func launchFilesRegisterTheCuaServerOnlyInTheComputerUseConfig() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/bin/aberrant")

        let plain = try mcpServers(at: paths.mcpConfig(computerUse: false))
        #expect(plain.keys.sorted() == ["aberrant"])

        let withCua = try mcpServers(at: paths.mcpConfig(computerUse: true))
        #expect(withCua.keys.sorted() == ["aberrant", "aberrant-cua"])
        #expect(withCua["aberrant-cua"]?["command"] as? String == "/bin/aberrant")
        #expect(withCua["aberrant-cua"]?["args"] as? [String] == ["cua", "mcp"])
    }

    @Test func launchFilesAreByteIdenticalAcrossTwoWrites() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/Apps/Aberrant's/aberrant")
        let files = [first.claudeSettings, first.mcpConfig(computerUse: false), first.mcpConfig(computerUse: true)]
        let before = try files.map { try Data(contentsOf: $0) }
        let second = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/Apps/Aberrant's/aberrant")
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

        let withCua = LauncherTemplate.expand(on, launchFiles: paths, aberrantExecutable: "/bin/aberrant")
        #expect(withCua.contains(#"-c 'mcp_servers.aberrant-cua.command="/bin/aberrant"'"#))
        #expect(withCua.contains(#"-c 'mcp_servers.aberrant-cua.args=["cua","mcp"]'"#))
        #expect(withCua.contains(
            #"-c 'mcp_servers.aberrant-cua.env_vars=["ABERRANT_TAB_ID","ABERRANT_TAB_TOKEN","ABERRANT_SOCKET"]'"#))
        #expect(!LauncherTemplate.expand(off, launchFiles: paths).contains("aberrant-cua"))
    }
}
