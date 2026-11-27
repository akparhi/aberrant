import AberrantCore
@testable import AberrantUI
import Testing

struct DiffSplitTests {
    @Test func replacementsAndGapsKeepContextAligned() {
        let hunk = GitDiffHunk(oldLines: 10..<15, newLines: 20..<24, heading: "example", lines: [
            GitDiffLine(.deletion, "old"),
            GitDiffLine(.addition, "new"),
            GitDiffLine(.addition, "inserted"),
            GitDiffLine(.context, "shared"),
            GitDiffLine(.deletion, "removed"),
            GitDiffLine(.deletion, "also removed"),
            GitDiffLine(.context, "end"),
        ])

        #expect(SplitDiffRow.rows(in: hunk) == [
            .hunk(before: "@@ -10,5 @@ example", after: "@@ +20,4 @@ example"),
            .lines(before: .init(number: 10, kind: .deletion, text: "old"),
                   after: .init(number: 20, kind: .addition, text: "new")),
            .lines(before: nil, after: .init(number: 21, kind: .addition, text: "inserted")),
            .lines(before: .init(number: 11, kind: .context, text: "shared"),
                   after: .init(number: 22, kind: .context, text: "shared")),
            .lines(before: .init(number: 12, kind: .deletion, text: "removed"), after: nil),
            .lines(before: .init(number: 13, kind: .deletion, text: "also removed"), after: nil),
            .lines(before: .init(number: 14, kind: .context, text: "end"),
                   after: .init(number: 23, kind: .context, text: "end")),
        ])
    }
}
