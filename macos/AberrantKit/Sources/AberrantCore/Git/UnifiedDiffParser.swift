import Foundation

public enum UnifiedDiffParser {
    public enum Failure: Error, Equatable, Sendable {
        case invalidFileHeader(String)
        case invalidPath(String)
        case invalidHunk(String)
    }

    /// Parses `git diff` output with the default `a/` and `b/` prefixes.
    public static func parse(_ patch: String) throws -> [GitDiff] {
        var lines = patchLines(patch)
        var diffs: [GitDiff] = []
        while let header = lines.popFirst() {
            guard header.hasPrefix("diff --git ") else { throw Failure.invalidFileHeader(header) }
            var file = try FileHeader(header)
            while let line = lines.first, !line.hasPrefix("diff --git "), !line.hasPrefix("@@") {
                lines.removeFirst()
                try file.read(line)
                if file.isBinary {
                    while let payload = lines.first, !payload.hasPrefix("diff --git ") {
                        lines.removeFirst()
                    }
                    break
                }
            }
            var hunks: [GitDiffHunk] = []
            while let line = lines.first, !line.hasPrefix("diff --git ") {
                hunks.append(try readHunk(from: &lines))
            }
            diffs.append(file.diff(hunks: hunks))
        }
        return diffs
    }

    /// Parses a GitHub REST `patch` field. The file metadata supplies both paths.
    public static func parseFragment(_ patch: String, oldPath: RepoPath?, newPath: RepoPath?) throws -> GitDiff {
        var lines = patchLines(patch)
        var hunks: [GitDiffHunk] = []
        repeat {
            hunks.append(try readHunk(from: &lines))
        } while !lines.isEmpty
        return GitDiff(oldPath: oldPath, newPath: newPath, content: .text(hunks))
    }

    private static func patchLines(_ patch: String) -> ArraySlice<String> {
        // Split on LF alone: a CR in a hunk belongs to the source file.
        var lines = patch.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)[...]
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.map(String.init)[...]
    }

    private static func readHunk(from input: inout ArraySlice<String>) throws -> GitDiffHunk {
        let header = input.popFirst() ?? ""
        guard let match = header.wholeMatch(of: #/@@ -([0-9]+)(?:,([0-9]+))? \+([0-9]+)(?:,([0-9]+))? @@(?: (.*))?/#),
              let oldLines = lineRange(start: match.1, count: match.2),
              let newLines = lineRange(start: match.3, count: match.4) else {
            throw Failure.invalidHunk(header)
        }
        var oldRemaining = oldLines.count
        var newRemaining = newLines.count
        var lines: [GitDiffLine] = []
        while let line = input.first {
            if line == #"\ No newline at end of file"# {
                guard let last = lines.last, last.hasNewline else { throw Failure.invalidHunk(header) }
                lines[lines.count - 1] = GitDiffLine(last.kind, last.text, hasNewline: false)
                input.removeFirst()
                continue
            }
            if line.hasPrefix("@@") || line.hasPrefix("diff --git ") { break }
            let kind: GitDiffLine.Kind
            switch line.unicodeScalars.first {
            case " ":
                kind = .context
                oldRemaining -= 1
                newRemaining -= 1
            case "+":
                kind = .addition
                newRemaining -= 1
            case "-":
                kind = .deletion
                oldRemaining -= 1
            default:
                throw Failure.invalidHunk(header)
            }
            guard oldRemaining >= 0, newRemaining >= 0 else { throw Failure.invalidHunk(header) }
            lines.append(GitDiffLine(kind, String(line.unicodeScalars.dropFirst())))
            input.removeFirst()
        }
        guard oldRemaining == 0, newRemaining == 0 else { throw Failure.invalidHunk(header) }
        return GitDiffHunk(oldLines: oldLines, newLines: newLines, heading: match.5.map(String.init), lines: lines)
    }

    private static func lineRange(start: Substring, count: Substring?) -> Range<Int>? {
        guard let start = Int(start), let count = Int(count ?? "1"),
              start > 0 || count == 0, count <= Int.max - start else { return nil }
        return start..<(start + count)
    }

    private struct FileHeader {
        var oldPath: RepoPath?
        var newPath: RepoPath?
        var oldMode: String?
        var newMode: String?
        var isBinary = false

        init(_ header: String) throws {
            let paths = header.dropFirst("diff --git ".count)
            guard let separator = UnifiedDiffParser.pathSeparator(in: paths) else {
                throw Failure.invalidFileHeader(header)
            }
            oldPath = try UnifiedDiffParser.path(paths[..<separator], prefix: "a/")
            newPath = try UnifiedDiffParser.path(paths[paths.index(after: separator)...], prefix: "b/")
        }

        mutating func read(_ line: String) throws {
            switch line {
            case let line where line.hasPrefix("--- "):
                oldPath = try UnifiedDiffParser.path(line.dropFirst(4), prefix: "a/")
            case let line where line.hasPrefix("+++ "):
                newPath = try UnifiedDiffParser.path(line.dropFirst(4), prefix: "b/")
            case let line where line.hasPrefix("rename from "), let line where line.hasPrefix("copy from "):
                oldPath = try UnifiedDiffParser.path(line.dropFirst(line.hasPrefix("rename") ? 12 : 10))
            case let line where line.hasPrefix("rename to "), let line where line.hasPrefix("copy to "):
                newPath = try UnifiedDiffParser.path(line.dropFirst(line.hasPrefix("rename") ? 10 : 8))
            case let line where line.hasPrefix("old mode "):
                oldMode = String(line.dropFirst(9))
            case let line where line.hasPrefix("new mode "):
                newMode = String(line.dropFirst(9))
            case let line where line.hasPrefix("deleted file mode "):
                oldMode = String(line.dropFirst(18))
                newPath = nil
            case let line where line.hasPrefix("new file mode "):
                newMode = String(line.dropFirst(14))
                oldPath = nil
            case let line where line.hasPrefix("index "):
                if let mode = line.split(separator: " ").dropFirst(2).first {
                    oldMode = String(mode)
                    newMode = String(mode)
                }
            case let line where line == "GIT binary patch" || (line.hasPrefix("Binary files ") && line.hasSuffix(" differ")):
                isBinary = true
            case let line where line.hasPrefix("similarity index "), let line where line.hasPrefix("dissimilarity index "):
                break
            default:
                throw Failure.invalidFileHeader(line)
            }
        }

        func diff(hunks: [GitDiffHunk]) -> GitDiff {
            GitDiff(oldPath: oldPath, newPath: newPath, oldMode: oldMode, newMode: newMode,
                    content: isBinary ? .binary : .text(hunks))
        }
    }

    private static func pathSeparator(in paths: Substring) -> String.Index? {
        if paths.first == "\"" {
            return paths.prefixMatch(of: #/"(?:[^"\\]|\\.)*" /#).map { paths.index(before: $0.range.upperBound) }
        }
        if let quoted = paths.range(of: " \"b/") { return quoted.lowerBound }
        // Git leaves spaces unquoted. For a same-path change, only the middle separator can match both sides.
        let middle = paths.index(paths.startIndex, offsetBy: paths.count / 2)
        if paths.indices.contains(middle), paths[middle] == " ",
           paths[..<middle].dropFirst(2) == paths[paths.index(after: middle)...].dropFirst(2) {
            return middle
        }
        return paths.range(of: " b/")?.lowerBound
    }

    private static func path(_ field: Substring, prefix: String? = nil) throws -> RepoPath? {
        // Git appends a tab to unquoted file markers when the path contains spaces.
        let token = field.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).first ?? field
        if token == "/dev/null" { return nil }
        let decoded = try token.first == "\"" ? unquote(token) : String(token)
        var relative = decoded[...]
        if let prefix {
            guard relative.hasPrefix(prefix) else { throw Failure.invalidPath(String(field)) }
            relative = relative.dropFirst(prefix.count)
        }
        guard !relative.isEmpty, !relative.hasPrefix("/"), !relative.utf8.contains(0) else {
            throw Failure.invalidPath(String(field))
        }
        return RepoPath(rawValue: String(relative))
    }

    private static func unquote(_ token: Substring) throws -> String {
        let failure = Failure.invalidPath(String(token))
        guard token.count >= 2, token.last == "\"" else { throw failure }
        var encoded = token.utf8.dropFirst().dropLast()
        var decoded: [UInt8] = []
        while let byte = encoded.popFirst() {
            guard byte == 92 else {
                decoded.append(byte)
                continue
            }
            switch encoded.popFirst() {
            case UInt8(ascii: "\""): decoded.append(UInt8(ascii: "\""))
            case UInt8(ascii: "\\"): decoded.append(UInt8(ascii: "\\"))
            case UInt8(ascii: "a"): decoded.append(7)
            case UInt8(ascii: "b"): decoded.append(8)
            case UInt8(ascii: "f"): decoded.append(12)
            case UInt8(ascii: "n"): decoded.append(10)
            case UInt8(ascii: "r"): decoded.append(13)
            case UInt8(ascii: "t"): decoded.append(9)
            case UInt8(ascii: "v"): decoded.append(11)
            case let first? where (48...51).contains(first):
                guard let second = encoded.popFirst(), (48...55).contains(second),
                      let third = encoded.popFirst(), (48...55).contains(third) else { throw failure }
                decoded.append((first - 48) * 64 + (second - 48) * 8 + (third - 48))
            default: throw failure
            }
        }
        guard let path = String(bytes: decoded, encoding: .utf8) else { throw failure }
        return path
    }
}
