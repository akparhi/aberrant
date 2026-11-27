import Foundation

/// Aberrant's own keys in the settings file. The core skips every `aberrant-*` key; aberrant reads only these.
/// Repeatable keys follow Ghostty: each line appends, and an empty value clears the list.
struct Settings {
    static let keyPrefix = "aberrant-"

    /// Nil until a `aberrant-launcher` line appears, which replaces the defaults.
    var launchers: [Launcher]?
    /// Nil until a `aberrant-theme` line appears, which replaces the catalog.
    var themes: [ThemePair]?
    var shortcuts: [String: String] = [:]
    var externalEditor: String?
    var agents = AgentOverrides()

    init() {}

    init(text: String) throws {
        for entry in ConfigLine.parse(text) where entry.key.hasPrefix(Self.keyPrefix) {
            func failure(_ reason: String) -> ConfigLoader.SettingsError {
                ConfigLoader.SettingsError(line: entry.line, key: entry.key, reason: reason)
            }
            guard let apply = Self.keys[entry.key] else { throw failure("unknown aberrant key") }
            guard let value = entry.value else { throw failure("expected key = value") }
            do {
                try apply(&self, value)
            } catch {
                throw failure(error.localizedDescription)
            }
        }
    }

    private static let keys: [String: @Sendable (inout Settings, String) throws -> Void] = [
        "aberrant-launcher": { settings, value in
            settings.launchers = value.isEmpty ? [] : (settings.launchers ?? []) + [try launcher(value)]
        },
        "aberrant-theme": { settings, value in
            settings.themes = value.isEmpty ? [] : (settings.themes ?? []) + [try theme(value)]
        },
        "aberrant-shortcut": { settings, value in
            guard !value.isEmpty else { return settings.shortcuts = [:] }
            guard let equals = value.firstIndex(of: "=") else { throw Malformed("expected command=keys") }
            let command = value[..<equals].trimmingCharacters(in: .whitespaces)
            settings.shortcuts[command] = value[value.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        },
        "aberrant-external-editor": { settings, value in
            settings.externalEditor = value.isEmpty ? nil : value
        },
        AgentOverrides.Key.claudeBinary.rawValue: { $0.agents.claude.binary = $1.isEmpty ? nil : $1 },
        AgentOverrides.Key.claudeArgs.rawValue: { $0.agents.claude.arguments = $1.isEmpty ? nil : $1 },
        AgentOverrides.Key.codexBinary.rawValue: { $0.agents.codex.binary = $1.isEmpty ? nil : $1 },
        AgentOverrides.Key.codexArgs.rawValue: { $0.agents.codex.arguments = $1.isEmpty ? nil : $1 },
    ]

    static let defaultLaunchers: [Launcher] = [
        Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude {claude.flags}"),
        Launcher(id: LauncherID(rawValue: "codex"), name: "Codex", run: "codex {codex.flags}"),
    ]

    private static let launcherModes: [String: LauncherMode] = ["initial-input": .initialInput, "exec": .exec]
    private static let booleans = ["true": true, "false": false]

    private static func launcher(_ value: String) throws -> Launcher {
        var name: String?
        var run: String?
        var mode = LauncherMode.initialInput
        var computerUse = true
        for field in try StructValue.fields(value) {
            switch field.name {
            case "name": name = field.value
            case "run": run = field.value
            case "mode":
                guard let parsed = launcherModes[field.value] else { throw Malformed("mode is initial-input or exec") }
                mode = parsed
            case "computer-use":
                guard let parsed = booleans[field.value] else { throw Malformed("computer-use is true or false") }
                computerUse = parsed
            default: throw Malformed("unknown launcher field \(field.name.debugDescription)")
            }
        }
        guard let name, let run else { throw Malformed("a launcher needs name and run") }
        let id = LauncherID(rawValue: try ConfigLoader.slug(name))
        return Launcher(id: id, name: name, run: run, mode: mode, computerUse: computerUse)
    }

    private static func theme(_ value: String) throws -> ThemePair {
        let fields = Dictionary(try StructValue.fields(value).map { ($0.name, $0.value) }) { _, last in last }
        guard let ghostty = fields["ghostty"], let claude = fields["claude"], fields.count == 2 else {
            throw Malformed("a theme is ghostty:<name>,claude:<name>")
        }
        return ThemePair(ghostty: ghostty, claude: claude)
    }

    static func launcherLine(name: String, run: String, mode: LauncherMode, computerUse: Bool) -> String {
        var fields = ["name:\(StructValue.quote(name))", "run:\(StructValue.quote(run))"]
        if mode != .initialInput, let label = launcherModes.first(where: { $0.value == mode })?.key { fields.append("mode:\(label)") }
        if !computerUse { fields.append("computer-use:false") }
        return "aberrant-launcher = " + fields.joined(separator: ",")
    }

    static func themeLine(_ theme: ThemePair) -> String {
        "aberrant-theme = ghostty:\(StructValue.quote(theme.ghostty)),claude:\(StructValue.quote(theme.claude))"
    }

    static func shortcutLine(command: String, keys: String) -> String {
        "aberrant-shortcut = \(command)=\(keys)"
    }

    static func externalEditorLine(_ editor: String) -> String {
        "aberrant-external-editor = \(editor)"
    }
}

struct Malformed: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}
