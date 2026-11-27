/// The title a terminal sets with OSC 0 or 2, which Claude Code and Codex set to the thread's topic.
public enum TerminalTitle {
    /// The title with controls folded to spaces, bidi overrides dropped and each status glyph that stands
    /// alone dropped, as cmux does; nil when nothing readable is left.
    public static func clean(_ raw: String) -> String? {
        let words = String(String.UnicodeScalarView(raw.unicodeScalars.compactMap(visible)))
            .split(whereSeparator: \.isWhitespace)
            .filter { $0.unicodeScalars.count > 1 || !$0.unicodeScalars.allSatisfy(isStatusGlyph) }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static func visible(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        if (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value) { return nil }
        guard scalar.properties.generalCategory == .control else { return scalar }
        return scalar == "\t" || scalar == "\n" || scalar == "\r" ? " " : nil
    }

    // yagni: Claude only; Codex sets no status glyph we can tell apart, so add its marker once one is known.
    /// `claude` when the raw title leads with a Claude Code status glyph, else nil: a shell has taken the title back.
    public static func agent(_ raw: String) -> LauncherID? {
        guard let first = raw.unicodeScalars.first(where: { !$0.properties.isWhitespace }) else { return nil }
        return (0x2800...0x28FF).contains(first.value) || (0x2731...0x273D).contains(first.value)
            ? LauncherID(rawValue: "claude") : nil
    }

    /// Claude Code's `✳` and braille spinner, and the asterisk and circle frames other agents use.
    private static func isStatusGlyph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2800...0x28FF, 0x2731...0x273D, 0x25D0...0x25D3, 0x25F4...0x25F7: true
        default: false
        }
    }
}

extension Tab {
    /// The tab strip's label. A terminal shows a manual rename, then its terminal title after the launcher's
    /// name, then the launcher or shell.
    public var displayTitle: String {
        switch content {
        case .terminal(let session):
            if let titleOverride { return titleOverride }
            // A shell's title is its cwd, which the project already shows; only agents' thread titles are worth a label.
            guard let launcher = session.agentLauncher else { return "zsh" }
            guard let title = session.terminalTitle else { return launcher.rawValue }
            return "\(launcher.displayName) · \(title)"
        case .file(let path), .diff(let path, _):
            return titleOverride ?? String(path.rawValue.split(separator: "/").last ?? "")
        case .pullRequest(let ref):
            return titleOverride.map { "#\(ref.number) · \($0)" } ?? "#\(ref.number)"
        case .chooser:
            return "New tab"
        }
    }
}

extension LauncherID {
    // yagni: rebuilt from the slug; carry the configured name on the session if a launcher's casing matters.
    /// The id's words with their first letters raised: `claude` reads `Claude`, as in the mock's `Claude · plan`.
    var displayName: String {
        rawValue.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
