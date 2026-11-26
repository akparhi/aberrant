import Foundation

public struct ThemeFiles: Sendable {
    private enum WriteError: Error {
        case invalidGhosttyTheme
    }

    private static let ghosttyPrefix = "theme = "
    private let ghosttyURL: URL
    private let claudeSettingsURL: URL

    public init(ghosttyURL: URL, claudeSettingsURL: URL) {
        self.ghosttyURL = ghosttyURL
        self.claudeSettingsURL = claudeSettingsURL
    }

    public func readGhostty() throws -> String? {
        let text: String
        do {
            text = try String(contentsOf: ghosttyURL, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard text.hasPrefix(Self.ghosttyPrefix) else { return nil }
        let name = text.dropFirst(Self.ghosttyPrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.rangeOfCharacter(from: .newlines) != nil ? nil : name
    }

    public func writeGhostty(_ theme: ThemePair) throws {
        let name = theme.ghostty.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.rangeOfCharacter(from: .newlines) == nil else {
            throw WriteError.invalidGhosttyTheme
        }
        guard try readGhostty() != name else { return }
        try FileManager.default.createDirectory(at: ghosttyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = Self.ghosttyPrefix + name + "\n"
        try Data(text.utf8).write(to: ghosttyURL, options: .atomic)
    }

    public func writeClaude(_ theme: ThemePair) throws {
        // Atomic replacement must update the settings target, not replace the user's symlink.
        let target = claudeSettingsURL.resolvingSymlinksInPath()
        let settings = try String(contentsOf: target, encoding: .utf8)
        let object = try JSONSerialization.jsonObject(with: Data(settings.utf8))
        guard object is [String: Any], let range = try Self.claudeThemeValue(in: settings) else { return }
        let encoded = try JSONEncoder().encode("custom:aberrant:\(theme.claude)")
        guard let value = String(bytes: encoded, encoding: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        guard settings[range] != value else { return }
        let updated = settings.replacingCharacters(in: range, with: value)
        try Data(updated.utf8).write(to: target, options: .atomic)
    }

    private static func claudeThemeValue(in settings: String) throws -> Range<String.Index>? {
        let pattern = #""theme"\s*:\s*("(?:\\.|[^"\\])*")|"(?:\\.|[^"\\])*"|[{}\[\]]"#
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: settings, range: NSRange(settings.startIndex..., in: settings))
        var depth = 0
        for match in matches {
            if depth == 1, let range = Range(match.range(at: 1), in: settings) {
                return range
            }
            guard let token = Range(match.range, in: settings) else { continue }
            switch settings[token] {
            case "{", "[": depth += 1
            case "}", "]": depth -= 1
            default: break
            }
        }
        return nil
    }
}
