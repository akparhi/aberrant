import AppKit
import GhosttyKit
import os
import AberrantCore

/// The Workspace menu: one item per aberrant command, with key equivalents from `aberrant-shortcut` lines over built-in
/// defaults (D4). Each rebuild reports shortcuts that are unknown, unparsable, duplicated, or also claimed by a
/// Ghostty keybind, which wins while a terminal has focus.
@MainActor
final class AberrantMenu: NSObject {
    static let defaultShortcuts: [String: String] = {
        var shortcuts = [
            "newTerminal": "alt+super+t",
            "launch.claude": "alt+super+c",
            "launch.codex": "alt+super+x",
            "showFiles": "shift+super+e",
            "showChanges": "shift+super+d",
            "cycleTheme": "alt+super+k",
            "openInEditor": "super+o",
            "openProjectInEditor": "shift+super+o",
        ]
        for position in 1...9 {
            shortcuts["selectProject.\(position)"] = "super+\(position)"
            shortcuts["selectTab.\(position)"] = "alt+super+\(position)"
        }
        return shortcuts
    }()

    private static let logger = Logger(subsystem: "aberrant", category: "menu")

    private(set) var items: [AberrantCommand: NSMenuItem] = [:]
    private(set) var diagnostics: [String] = []

    private let configDirectory: URL
    private let perform: (AberrantCommand) -> Void
    private let menuItem = NSMenuItem(title: "Workspace", action: nil, keyEquivalent: "")
    private var commandsByID: [String: AberrantCommand] = [:]
    private var configObserver: NSObjectProtocol?

    init(ghosttyConfig: Ghostty.Config, configDirectory: URL, perform: @escaping (AberrantCommand) -> Void) {
        self.configDirectory = configDirectory
        self.perform = perform
        super.init()
        rebuild(ghosttyConfig: ghosttyConfig)
        if let mainMenu = NSApp.mainMenu {
            let windowIndex = mainMenu.items.firstIndex { $0.submenu != nil && $0.submenu === NSApp.windowsMenu }
            mainMenu.insertItem(menuItem, at: windowIndex ?? mainMenu.items.count)
        }
        // Ghostty posts app-level config changes with a nil object; surface-level ones carry the surface.
        configObserver = NotificationCenter.default.addObserver(
            forName: .ghosttyConfigDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            guard notification.object == nil,
                  let config = notification.userInfo?[Notification.Name.GhosttyConfigChangeKey] as? Ghostty.Config
            else { return }
            MainActor.assumeIsolated { self?.rebuild(ghosttyConfig: config) }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    /// Re-reads the aberrant config and replaces the menu's items and diagnostics.
    func rebuild(ghosttyConfig: Ghostty.Config) {
        var diagnostics: [String] = []
        let config: AberrantConfig
        do {
            config = try ConfigLoader.load(from: configDirectory)
        } catch {
            diagnostics.append("\(configDirectory.path): \(error.localizedDescription) Using default shortcuts and no launchers.")
            config = AberrantConfig()
        }

        let commands = AberrantCommand.all(in: config)
        commandsByID = Dictionary(uniqueKeysWithValues: commands.map { ($0.id, $0) })
        for id in config.shortcuts.keys.sorted() where commandsByID[id] == nil {
            diagnostics.append("Shortcut for unknown command \(id.debugDescription) is ignored.")
        }

        let bindings = Self.defaultShortcuts.merging(config.shortcuts) { _, user in user }
        var owners: [String: AberrantCommand] = [:]
        var chords: [AberrantCommand: KeyChord] = [:]
        var claimed: Set<AberrantCommand> = []
        for command in commands {
            guard let binding = bindings[command.id], !binding.isEmpty else { continue }
            guard let chord = KeyChord(binding) else {
                diagnostics.append("\(command.id): cannot read shortcut \(binding.debugDescription).")
                continue
            }
            if let owner = owners[chord.glyphs] {
                diagnostics.append("\(command.id): \(binding) (\(chord.glyphs)) is already the shortcut of \(owner.id); left unbound.")
                continue
            }
            owners[chord.glyphs] = command
            chords[command] = chord
            if chord.isGhosttyBinding(in: ghosttyConfig) {
                claimed.insert(command)
                diagnostics.append("\(command.id): \(binding) (\(chord.glyphs)) is also a Ghostty keybind, which wins while a terminal has focus.")
            }
        }

        let menu = NSMenu(title: menuItem.title)
        var items: [AberrantCommand: NSMenuItem] = [:]
        var submenus: [Group: NSMenu] = [:]
        var previous: Group?
        for command in commands {
            let group = Group(command)
            let item = NSMenuItem(title: Self.title(of: command, in: config), action: #selector(performCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.id
            if let chord = chords[command] {
                item.keyEquivalent = chord.keyEquivalent
                item.keyEquivalentModifierMask = chord.modifiers
                if claimed.contains(command) {
                    item.toolTip = "A Ghostty keybind also uses \(chord.glyphs) and takes it while a terminal has focus."
                }
            }
            items[command] = item

            if let title = group.submenuTitle {
                if submenus[group] == nil {
                    let submenu = NSMenu(title: title)
                    let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    parent.submenu = submenu
                    if previous != nil { menu.addItem(.separator()) }
                    menu.addItem(parent)
                    submenus[group] = submenu
                }
                submenus[group]?.addItem(item)
            } else {
                if let previous, previous != group { menu.addItem(.separator()) }
                menu.addItem(item)
            }
            previous = group
        }
        menuItem.submenu = menu
        self.items = items
        self.diagnostics = diagnostics
        for diagnostic in diagnostics {
            Self.logger.warning("Shortcut diagnostic: \(diagnostic, privacy: .public)")
        }
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let command = commandsByID[id] else { return }
        perform(command)
    }

    private static func title(of command: AberrantCommand, in config: AberrantConfig) -> String {
        switch command {
        case .newTab: "New Tab"
        case .newTerminal: "New Terminal"
        case .launch(let id): "Launch \(config.launchers.first { $0.id == id }?.name ?? id.rawValue)"
        case .closeTab: "Close Tab"
        case .closeOtherTabs: "Close Other Tabs"
        case .closeTabsToRight: "Close Tabs to the Right"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .selectTab(let position): "Tab \(position)"
        case .nextProject: "Next Project"
        case .previousProject: "Previous Project"
        case .selectProject(let position): "Project \(position)"
        case .toggleSidebar: "Toggle Sidebar"
        case .togglePanel: "Toggle Panel"
        case .showFiles: "Show Files"
        case .showChanges: "Show Changes"
        case .cycleTheme: "Cycle Theme"
        case .commandPalette: "Toggle Command Palette"
        case .openInEditor: "Open in Editor"
        case .openProjectInEditor: "Open Project in Editor"
        }
    }
}

private enum Group: Hashable {
    case create, close, tabs, projects, panels, appearance, editor, selectTab, selectProject

    init(_ command: AberrantCommand) {
        switch command {
        case .newTab, .newTerminal, .launch: self = .create
        case .closeTab, .closeOtherTabs, .closeTabsToRight: self = .close
        case .nextTab, .previousTab: self = .tabs
        case .nextProject, .previousProject: self = .projects
        case .toggleSidebar, .togglePanel, .showFiles, .showChanges: self = .panels
        case .cycleTheme, .commandPalette: self = .appearance
        case .openInEditor, .openProjectInEditor: self = .editor
        case .selectTab: self = .selectTab
        case .selectProject: self = .selectProject
        }
    }

    var submenuTitle: String? {
        switch self {
        case .selectTab: "Select Tab"
        case .selectProject: "Select Project"
        default: nil
        }
    }
}

/// A shortcut in Ghostty's trigger syntax, such as `shift+super+c`, resolved to a physical key and a menu key equivalent.
private struct KeyChord {
    let key: Ghostty.Input.Key
    let keyEquivalent: String
    let modifiers: NSEvent.ModifierFlags

    private static let characterKeys: [Character: Ghostty.Input.Key] = {
        var keys: [Character: Ghostty.Input.Key] = [
            ",": .comma, ".": .period, "/": .slash, ";": .semicolon, "'": .quote, "[": .bracketLeft,
            "]": .bracketRight, "\\": .backslash, "-": .minus, "=": .equal, "`": .backquote,
        ]
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let character = Character(UnicodeScalar(scalar)!)
            keys[character] = Ghostty.Input.Key(rawValue: String(character))
        }
        for digit in 0...9 {
            keys[Character(String(digit))] = Ghostty.Input.Key(rawValue: "digit\(digit)")
        }
        return keys
    }()

    init?(_ binding: String) {
        var parts = binding.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.popLast(), !name.isEmpty else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "super", "cmd", "command": modifiers.insert(.command)
            case "ctrl", "control": modifiers.insert(.control)
            case "alt", "opt", "option": modifiers.insert(.option)
            case "shift": modifiers.insert(.shift)
            default: return nil
            }
        }
        guard let (key, keyEquivalent) = Self.resolve(name) else { return nil }
        self.key = key
        self.keyEquivalent = keyEquivalent
        self.modifiers = modifiers
    }

    private static func resolve(_ name: String) -> (Ghostty.Input.Key, String)? {
        if name.count == 1, let character = name.first, let key = characterKeys[character] {
            return (key, name)
        }
        let normalized = name.replacingOccurrences(of: "_", with: "")
        guard let key = Ghostty.Input.Key.allCases.first(where: { $0.rawValue.lowercased() == normalized }) else { return nil }
        if let character = characterKeys.first(where: { $0.value == key })?.key {
            return (key, String(character))
        }
        if let equivalent = Ghostty.keyToEquivalent[key.cKey] {
            return (key, String(equivalent.character))
        }
        if let number = Int(normalized.dropFirst()), normalized.first == "f", (1...35).contains(number),
           let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            return (key, String(Character(scalar)))
        }
        return nil
    }

    var glyphs: String {
        let prefix = (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
        let printable = keyEquivalent.count == 1 && Self.characterKeys[Character(keyEquivalent)] != nil
        return prefix + (printable ? keyEquivalent.uppercased() : key.rawValue)
    }

    @MainActor func isGhosttyBinding(in config: Ghostty.Config) -> Bool {
        guard let handle = config.config else { return false }
        let mods = Ghostty.Input.Mods(nsFlags: modifiers)
        let event = Ghostty.Input.KeyEvent(synthesizing: key, action: .press, mods: mods, translationMods: mods.subtracting(.super))
        return event.withCValue { ghostty_config_key_is_binding(handle, $0) }
    }
}
