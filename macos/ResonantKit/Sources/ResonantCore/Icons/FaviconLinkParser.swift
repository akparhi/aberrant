import Foundation

// Ported from t3code's ProjectFaviconResolver (https://github.com/pingdotgg/t3code, MIT License).
// Copyright (c) 2025 T3 Tools Inc. Permission notice: https://github.com/pingdotgg/t3code/blob/main/LICENSE

/// Finds the icon a project declares in its source: `<link rel="icon">` tags in HTML and JSX, and
/// `{ rel: "icon", href: "..." }` object literals in route files. Pure text parsing; no file access.
public enum FaviconLinkParser {
    /// Files that may declare an icon, in the order they are tried.
    public static let sourceFiles = [
        "index.html", "public/index.html",
        "app/routes/__root.tsx", "src/routes/__root.tsx",
        "app/root.tsx", "src/root.tsx",
        "src/index.html",
    ]

    /// Callers read at most this many bytes of a source file before parsing.
    public static let scanByteLimit = 128 * 1024

    /// Project-relative paths to try for the declared icons in `source`, best first. Each href yields
    /// `public/<path>` then `<path>`. Remote, `data:` and NUL-bearing hrefs yield nothing. The caller
    /// still has to confine each path to the project root.
    public static func candidatePaths(in source: String) -> [String] {
        iconHrefs(in: source).flatMap(candidatePaths(forHref:))
    }

    /// Icon hrefs in document order, with query and fragment removed.
    public static func iconHrefs(in source: String) -> [String] {
        linkTagHrefs(in: source) + objectLiteralHrefs(in: source)
    }

    static func candidatePaths(forHref href: String) -> [String] {
        let trimmed = href.trimmingCharacters(in: htmlSpace)
        if hasScheme.matches(trimmed) { return [] }
        let stripped = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        let clean = stripped.removingPercentEncoding ?? stripped
        if clean.isEmpty || clean.utf8.contains(0) { return [] }
        return ["public/" + clean, clean]
    }

    // MARK: Parsing

    private static let htmlSpace = CharacterSet(charactersIn: "\t\n\u{0C}\r ")
    private static let space = #"[\t\n\f\r ]"#

    private static let linkTag = regex(#"<link\b[^<>]*>"#)
    private static let attribute = regex(
        #"([^\t\n\f\r "'<>/=]+)(?:\#(space)*=\#(space)*(?:"([^"]*)"|'([^']*)'|([^\t\n\f\r >]+)))?"#
    )
    private static let hasScheme = regex(#"^(?:[a-z][a-z\d+.-]*:|//)"#)
    // `rel` is a whitespace-separated token list; any `icon` token marks an icon.
    private static let iconRel = regex(
        #"\brel\s*:\s*(?:"(?:[^"]*\#(space))?icon(?=[\t\n\f\r "])|'(?:[^']*\#(space))?icon(?=[\t\n\f\r ']))"#
    )
    private static let iconHref = regex(#"\bhref\s*:\s*["']([^"'?#]+)"#)

    private static func linkTagHrefs(in source: String) -> [String] {
        linkTag.allMatches(in: source).compactMap { tag in
            var attributes: [String: (value: String, quoted: Bool)] = [:]
            for match in attribute.allMatches(in: String(tag.dropFirst("<link".count)), groups: 1...4) {
                let name = match[0]!.lowercased()
                guard attributes[name] == nil else { continue }
                let quoted = match[1] ?? match[2]
                attributes[name] = (quoted ?? match[3] ?? "", quoted != nil)
            }
            let rel = attributes["rel"]?.value.lowercased().split(whereSeparator: { " \t\n\u{0C}\r".contains($0) })
            guard rel?.contains("icon") == true, let href = attributes["href"] else { return nil }
            // An unquoted `{...}` is a JSX expression, not a path.
            if !href.quoted && href.value.hasPrefix("{") { return nil }
            let path = href.value.prefix { $0 != "?" && $0 != "#" }
            return path.isEmpty ? nil : String(path)
        }
    }

    private static func objectLiteralHrefs(in source: String) -> [String] {
        source.split(separator: "}", omittingEmptySubsequences: false).compactMap { run in
            let text = String(run)
            guard iconRel.matches(text) else { return nil }
            return iconHref.allMatches(in: text, groups: 1...1).first?[0]
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are literals above; a failure is a programmer error.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Whole matches.
    func allMatches(in text: String) -> [String] {
        matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    /// Per match, the text of the given capture groups; nil where a group did not take part.
    func allMatches(in text: String, groups: ClosedRange<Int>) -> [[String?]] {
        matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            groups.map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}
