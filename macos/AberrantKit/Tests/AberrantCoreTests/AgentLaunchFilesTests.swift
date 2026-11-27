import Foundation
import AberrantCore
import Testing

struct AgentLaunchFilesTests {
    private func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "AgentLaunchFilesTests-\(UUID().uuidString)")
    }

    @Test func writingTwiceProducesIdenticalBytes() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/Apps/Aberrant's/aberrant")
        let before = try [first.claudeSettings, first.mcpConfig].map { try Data(contentsOf: $0) }
        let second = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/Apps/Aberrant's/aberrant")
        let after = try [second.claudeSettings, second.mcpConfig].map { try Data(contentsOf: $0) }
        #expect(first == second)
        #expect(before == after)
    }

    @Test func settingsRegisterSessionStartAndMcpNamesTheServer() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory, aberrantExecutable: "/bin/aberrant")
        let settings = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: paths.claudeSettings)) as? [String: Any])
        let hooks = try #require(settings["hooks"] as? [String: [[String: Any]]])
        let sessionStart = try #require(hooks["SessionStart"]?.first?["hooks"] as? [[String: Any]])
        #expect(sessionStart.first?["command"] as? String == "'/bin/aberrant' hook claude")
        let mcp = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: paths.mcpConfig)) as? [String: Any])
        let server = try #require((mcp["mcpServers"] as? [String: [String: Any]])?["aberrant"])
        #expect(server["command"] as? String == "/bin/aberrant")
        #expect(server["args"] as? [String] == ["mcp"])
    }

    @Test func filesHoldNoTabCredential() throws {
        let directory = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AgentLaunchFiles.write(to: directory)
        for url in [paths.claudeSettings, paths.mcpConfig] {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.contains("ABERRANT_TAB") && !text.localizedCaseInsensitiveContains("token"))
        }
    }
}
