import Foundation
import ResonantCore
import Testing

struct GitStatusParserTests {
    private let head = String(repeating: "a", count: 40)
    private let index = String(repeating: "b", count: 40)

    @Test func splitsIndexAndWorktreeChanges() throws {
        let status = try parse([
            "# branch.head dev",
            "# future.header value",
            "1 MM N... 100644 100644 100644 \(head) \(index) Sources/Panel.swift",
            "1 A. N... 000000 100644 100644 \(String(repeating: "0", count: 40)) \(index) new.swift",
            "1 .D N... 100644 100644 000000 \(head) \(index) removed.swift",
            "1 .T N... 100644 100644 120000 \(head) \(index) symlink",
            "?  café\t draft\nnotes.md ",
            "! .cache/",
        ])
        #expect(status.staged == [change("Sources/Panel.swift", .modified), change("new.swift", .added)])
        #expect(status.unstaged == [
            change("Sources/Panel.swift", .modified),
            change("removed.swift", .deleted),
            change("symlink", .typeChanged),
            change(" café\t draft\nnotes.md ", .untracked),
        ])
    }

    @Test func consumesRenameAndCopySourcesAsPaths() throws {
        let metadata = "N... 100644 100644 100644 \(head) \(index)"
        let status = try parse([
            "2 RM \(metadata) R100 new\nname.swift", "? old\tname.swift",
            "2 C. \(metadata) C100 copy.swift", "source.swift",
            "? actual-untracked.swift",
        ])
        #expect(status.staged == [
            change("new\nname.swift", .renamed(from: RepoPath(rawValue: "? old\tname.swift"))),
            change("copy.swift", .copied(from: RepoPath(rawValue: "source.swift"))),
        ])
        #expect(status.unstaged == [change("new\nname.swift", .modified), change("actual-untracked.swift", .untracked)])
    }

    @Test func showsEachUnresolvedConflictOnce() throws {
        let missing = String(repeating: "0", count: 40)
        let status = try parse([
            "u UU N... 100644 100644 100644 100644 \(head) \(index) \(head) both modified.swift",
            "u DU N... 100644 000000 100644 100644 \(head) \(missing) \(index) deleted by us.swift",
        ])
        #expect(status == GitStatus(staged: [], unstaged: [
            change("both modified.swift", .unmerged(index: .updated, worktree: .updated)),
            change("deleted by us.swift", .unmerged(index: .deleted, worktree: .updated)),
        ]))
    }

    @Test func cleanWorktreeHasNoChanges() throws {
        #expect(try GitStatusParser.parse(Data()) == GitStatus(staged: [], unstaged: []))
    }

    @Test func rejectsTruncatedOutput() {
        #expect(throws: GitStatusParser.Failure.malformedRecord) {
            try GitStatusParser.parse(Data("? unterminated.swift".utf8))
        }
        #expect(throws: GitStatusParser.Failure.malformedRecord) {
            try parse(["2 R. N... 100644 100644 100644 \(head) \(index) R100 destination.swift"])
        }
    }

    @Test func rejectsPathsThatCannotBeRepresentedAsUTF8() {
        #expect(throws: GitStatusParser.Failure.invalidPathEncoding) {
            try GitStatusParser.parse(Data([0x3f, 0x20, 0xff, 0]))
        }
    }

    private func parse(_ records: [String]) throws -> GitStatus {
        try GitStatusParser.parse(Data((records.joined(separator: "\0") + "\0").utf8))
    }

    private func change(_ path: String, _ kind: GitChange.Kind) -> GitChange {
        GitChange(path: RepoPath(rawValue: path), kind: kind)
    }
}
