import ResonantCore
import ResonantUI
import Testing

struct PaletteTests {
    @Test func listsEveryCommandOnce() {
        let config = WorkspaceFixtures.config
        let entries = PaletteCommand.all(in: config)
        let commands = entries.map(\.command)
        #expect(Set(commands) == Set(ResonantCommand.all(in: config)))
        #expect(Set(commands).count == commands.count)
    }

    @Test func displaysLauncherNameAndConfiguredShortcut() throws {
        let id = LauncherID(rawValue: "agent")
        let launcher = Launcher(id: id, name: "Research Agent", run: "agent")
        let config = ResonantConfig(launchers: [launcher], shortcuts: ["launch.agent": "ctrl+shift+super+r"])
        let entries = PaletteCommand.all(in: config)
        let launch = try #require(entries.first { $0.command == .launch(id) })
        #expect(launch.title == "Launch Research Agent")
        #expect(launch.shortcutKeys == ["Ctrl", "Shift", "Cmd", "R"])
    }

    @Test func leavesUnboundCommandsDiscoverableWithoutInventingShortcuts() throws {
        let entries = PaletteCommand.all(in: ResonantConfig(shortcuts: ["selectTab.9": " "]))
        let tab = try #require(entries.first { $0.command == .selectTab(9) })
        let terminal = try #require(entries.first { $0.command == .newTerminal })
        #expect(tab.title == "Select Tab 9")
        #expect(tab.shortcutKeys == nil)
        #expect(terminal.shortcutKeys == nil)
    }
}
