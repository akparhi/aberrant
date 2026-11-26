import Foundation
import ResonantCore

public struct PaletteCommand: Identifiable {
    public let command: ResonantCommand
    public let title: String
    public let shortcutKeys: [String]?

    public var id: ResonantCommand { command }

    public static func all(in config: ResonantConfig) -> [Self] {
        ResonantCommand.all(in: config).map { command in
            Self(command: command, title: title(for: command, in: config),
                 shortcutKeys: config.shortcuts[command.id].flatMap(shortcutKeys(for:)))
        }
    }

    private static func title(for command: ResonantCommand, in config: ResonantConfig) -> String {
        switch command {
        case .newTerminal: "New Terminal"
        case .launch(let id): "Launch \(config.launchers.first { $0.id == id }?.name ?? id.rawValue)"
        case .closeTab: "Close Tab"
        case .closeOtherTabs: "Close Other Tabs"
        case .closeTabsToRight: "Close Tabs to the Right"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .selectTab(let position): "Select Tab \(position)"
        case .nextProject: "Next Project"
        case .previousProject: "Previous Project"
        case .selectProject(let position): "Select Project \(position)"
        case .toggleSidebar: "Toggle Sidebar"
        case .togglePanel: "Toggle Panel"
        case .showFiles: "Show Files"
        case .showChanges: "Show Changes"
        case .cycleTheme: "Cycle Theme"
        case .commandPalette: "Toggle Command Palette"
        }
    }

    private static func shortcutKeys(for binding: String) -> [String]? {
        let keys = binding.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !keys.isEmpty, keys.allSatisfy({ !$0.isEmpty }) else { return nil }
        return keys.map { key in
            switch key.lowercased() {
            case "super", "cmd", "command": "Cmd"
            case "ctrl", "control": "Ctrl"
            case "alt", "opt", "option": "Option"
            case "shift": "Shift"
            default: key.count == 1 ? key.uppercased() : key.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }
    }
}
