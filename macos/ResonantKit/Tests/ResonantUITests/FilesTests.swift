import ResonantCore
@testable import ResonantUI
import Testing

struct FilesTests {
    @Test(arguments: [
        (GitChange.Kind.added, "A"), (.modified, "M"), (.deleted, "D"), (.typeChanged, "T"),
        (.untracked, "?"), (.renamed(from: RepoPath(rawValue: "before")), "R"),
        (.copied(from: RepoPath(rawValue: "original")), "C"), (.unmerged(index: .updated, worktree: .updated), "U"),
    ])
    func displaysDistinctGitStatusLetters(kind: GitChange.Kind, letter: String) {
        #expect(FileStatusBadge(kind).letter == letter)
    }
}
