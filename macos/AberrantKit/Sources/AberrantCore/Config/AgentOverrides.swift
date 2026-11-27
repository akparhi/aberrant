import Foundation

/// The binary and extra arguments the settings file names for Claude and Codex. Nil means use `claude`/`codex` from PATH.
public struct AgentOverrides: Equatable, Sendable {
    public struct Agent: Equatable, Sendable {
        public var binary: String?
        public var arguments: String?
        public init(binary: String? = nil, arguments: String? = nil) {
            self.binary = binary
            self.arguments = arguments
        }
    }

    public enum Key: String, CaseIterable, Sendable {
        case claudeBinary = "aberrant-claude-binary"
        case claudeArgs = "aberrant-claude-args"
        case codexBinary = "aberrant-codex-binary"
        case codexArgs = "aberrant-codex-args"
    }

    public var claude = Agent()
    public var codex = Agent()

    public init(claude: Agent = Agent(), codex: Agent = Agent()) {
        self.claude = claude
        self.codex = codex
    }

    /// Swaps a leading bare `claude`/`codex` word for the configured binary, a command name or a path; any other run command is left alone.
    func applyBinary(to run: String) -> String {
        for (name, binary) in [("claude", claude.binary), ("codex", codex.binary)] {
            guard let binary, run == name || run.hasPrefix(name + " ") else { continue }
            return LauncherTemplate.shellWord((binary as NSString).expandingTildeInPath) + run.dropFirst(name.count)
        }
        return run
    }

    /// Sets `key` in the settings file text, keeping every other line. A blank value removes the key.
    public static func write(_ key: Key, value: String, in text: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        let matches: (String) -> Bool = { line in
            guard let equals = line.firstIndex(of: "=") else { return false }
            return line[..<equals].trimmingCharacters(in: .whitespaces) == key.rawValue
        }
        let replacement = "\(key.rawValue) = \(trimmed)"
        if let first = lines.firstIndex(where: matches) {
            lines[first] = replacement
            lines = lines.enumerated().filter { $0.offset == first || !matches($0.element) }.map(\.element)
            if trimmed.isEmpty { lines.remove(at: first) }
        } else if !trimmed.isEmpty {
            if lines.last == "" { lines.insert(replacement, at: lines.count - 1) } else { lines.append(replacement) }
        }
        return lines.joined(separator: "\n")
    }

    public static func write(_ key: Key, value: String, inDirectory directory: URL) throws {
        let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try write(key, value: value, in: text).write(to: file, atomically: true, encoding: .utf8)
    }
}
