import Foundation
import ResonantCore

public struct PaletteCommand: Identifiable {
    public let command: ResonantCommand
    public let title: String
    public let shortcut: String?

    public var id: ResonantCommand { command }

    public static func all(in config: ResonantConfig) -> [Self] {
        ResonantCommand.all(in: config).map { command in
            Self(command: command, title: title(for: command, in: config),
                 shortcut: config.shortcuts[command.id].flatMap(shortcut(for:)))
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

    /// A Ghostty trigger such as `shift+super+e`, drawn the way macOS menus draw it: `⇧⌘E`.
    private static func shortcut(for binding: String) -> String? {
        let keys = binding.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let key = keys.last, keys.allSatisfy({ !$0.isEmpty }) else { return nil }
        let modifiers = Set(keys.dropLast())
        let glyphs = [(["ctrl", "control"], "⌃"), (["alt", "opt", "option"], "⌥"), (["shift"], "⇧"),
                      (["super", "cmd", "command"], "⌘")]
            .filter { names, _ in !modifiers.isDisjoint(with: names) }
            .map { _, glyph in glyph }
        return glyphs.joined() + keyGlyph(key)
    }

    private static func keyGlyph(_ key: String) -> String {
        switch key {
        case "enter", "return": "↩"
        case "escape": "⎋"
        case "backspace": "⌫"
        case "delete": "⌦"
        case "tab": "⇥"
        case "space": "Space"
        case "arrow_up": "↑"
        case "arrow_down": "↓"
        case "arrow_left": "←"
        case "arrow_right": "→"
        default:
            if key.hasPrefix("digit_") { String(key.dropFirst("digit_".count)) }
            else if key.count == 1 { key.uppercased() }
            else { key.replacingOccurrences(of: "_", with: " ").capitalized }
        }
    }
}
