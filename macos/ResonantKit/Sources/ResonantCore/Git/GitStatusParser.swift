import Foundation

public enum GitStatusParser {
    public enum Failure: Error, Equatable {
        case malformedRecord
        case invalidPathEncoding
    }

    /// Parses `git status --porcelain=v2 -z` output. Unresolved conflicts appear once, in `unstaged`.
    public static func parse(_ output: Data) throws -> GitStatus {
        guard output.isEmpty || output.last == 0 else { throw Failure.malformedRecord }
        var records = output.split(separator: 0, omittingEmptySubsequences: false).dropLast().makeIterator()
        var staged: [GitChange] = []
        var unstaged: [GitChange] = []

        while let record = records.next() {
            switch record.first {
            case UInt8(ascii: "#"), UInt8(ascii: "!"):
                continue
            case UInt8(ascii: "?"):
                let fields = try splitFields(in: record, through: 1)
                unstaged.append(GitChange(path: try path(fields[1]), kind: .untracked))
            case UInt8(ascii: "u"):
                let fields = try splitFields(in: record, through: 10)
                guard fields[1].count == 2, let xy = String(bytes: fields[1], encoding: .utf8),
                      let index = GitChange.ConflictStatus(rawValue: String(xy.prefix(1))),
                      let worktree = GitChange.ConflictStatus(rawValue: String(xy.suffix(1)))
                else { throw Failure.malformedRecord }
                let kind = GitChange.Kind.unmerged(index: index, worktree: worktree)
                unstaged.append(GitChange(path: try path(fields[10]), kind: kind))
            case UInt8(ascii: "1"), UInt8(ascii: "2"):
                let hasSource = record.first == UInt8(ascii: "2")
                let pathIndex = hasSource ? 9 : 8
                let fields = try splitFields(in: record, through: pathIndex)
                guard fields[1].count == 2 else { throw Failure.malformedRecord }
                let destination = try path(fields[pathIndex])
                var source: RepoPath?
                if hasSource {
                    guard let original = records.next() else { throw Failure.malformedRecord }
                    source = try path(original)
                }
                if let kind = try changeKind(for: fields[1].first, source: source) {
                    staged.append(GitChange(path: destination, kind: kind))
                }
                if let kind = try changeKind(for: fields[1].last, source: source) {
                    unstaged.append(GitChange(path: destination, kind: kind))
                }
            default:
                throw Failure.malformedRecord
            }
        }
        return GitStatus(staged: staged, unstaged: unstaged)
    }

    private static func splitFields(in record: Data, through pathIndex: Int) throws -> [Data] {
        // Only metadata is space-delimited. The remainder is the literal path.
        let fields = record.split(separator: UInt8(ascii: " "), maxSplits: pathIndex, omittingEmptySubsequences: false)
        guard fields.count == pathIndex + 1, fields[0].count == 1,
              fields.allSatisfy({ !$0.isEmpty }) else { throw Failure.malformedRecord }
        return fields
    }

    private static func path(_ bytes: Data) throws -> RepoPath {
        guard !bytes.isEmpty else { throw Failure.malformedRecord }
        guard let value = String(bytes: bytes, encoding: .utf8) else { throw Failure.invalidPathEncoding }
        return RepoPath(rawValue: value)
    }

    private static func changeKind(for status: UInt8?, source: RepoPath?) throws -> GitChange.Kind? {
        switch status {
        case UInt8(ascii: "."): nil
        case UInt8(ascii: "A"): .added
        case UInt8(ascii: "M"): .modified
        case UInt8(ascii: "D"): .deleted
        case UInt8(ascii: "T"): .typeChanged
        case UInt8(ascii: "R") where source != nil: source.map { .renamed(from: $0) }
        case UInt8(ascii: "C") where source != nil: source.map { .copied(from: $0) }
        default: throw Failure.malformedRecord
        }
    }
}
