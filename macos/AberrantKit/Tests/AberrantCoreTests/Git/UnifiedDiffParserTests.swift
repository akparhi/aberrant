import AberrantCore
import Testing

struct UnifiedDiffParserTests {
    @Test func readsBinaryFilesAndSkipsEmbeddedBinaryPayload() throws {
        let patch = """
        diff --git a/logo.png b/logo.png
        index 9cad20b..5d12255 100644
        Binary files a/logo.png and b/logo.png differ
        diff --git a/data.bin b/data.bin
        new file mode 100644
        index 0000000..89b9a9e
        GIT binary patch
        literal 2
        JcmZQz0ssI200IC2

        literal 0
        HcmV?d00001

        diff --git a/run b/run
        old mode 100644
        new mode 100755
        """
        #expect(try UnifiedDiffParser.parse(patch) == [
            GitDiff(oldPath: path("logo.png"), newPath: path("logo.png"), oldMode: "100644", newMode: "100644",
                    content: .binary),
            GitDiff(oldPath: nil, newPath: path("data.bin"), newMode: "100644", content: .binary),
            GitDiff(oldPath: path("run"), newPath: path("run"), oldMode: "100644", newMode: "100755", content: .text([])),
        ])
    }

    @Test func readsQuotedRenameAndModeOnlyPathWithSpaces() throws {
        let patch = #"""
        diff --git a/draft notes.md "b/notes/\303\251\"tat.md"
        similarity index 100%
        rename from draft notes.md
        rename to "notes/\303\251\"tat.md"
        diff --git a/dir b/run b/dir b/run
        old mode 100644
        new mode 100755
        """#
        #expect(try UnifiedDiffParser.parse(patch) == [
            GitDiff(oldPath: path("draft notes.md"), newPath: path("notes/é\"tat.md"), content: .text([])),
            GitDiff(oldPath: path("dir b/run"), newPath: path("dir b/run"), oldMode: "100644", newMode: "100755",
                    content: .text([])),
        ])
    }

    @Test func keepsNewlineMarkersOnTheirOwnLines() throws {
        let patch = #"""
        diff --git "a/old\tname" "b/new\tname"
        similarity index 50%
        rename from "old\tname"
        rename to "new\tname"
        index 28a6c77..679b77f 100644
        --- "a/old\tname"
        +++ "b/new\tname"
        @@ -1,2 +1,2 @@ function
         same
        -old
        \ No newline at end of file
        +new
        \ No newline at end of file
        """#
        let hunk = GitDiffHunk(oldLines: 1..<3, newLines: 1..<3, heading: "function", lines: [
            .init(.context, "same"), .init(.deletion, "old", hasNewline: false), .init(.addition, "new", hasNewline: false),
        ])
        #expect(try UnifiedDiffParser.parse(patch) == [
            GitDiff(oldPath: path("old\tname"), newPath: path("new\tname"), oldMode: "100644", newMode: "100644",
                    content: .text([hunk])),
        ])
    }

    @Test func readsGitHubFragmentWithoutGuessingPathsOrDroppingCarriageReturns() throws {
        let patch = "@@ -2 +2 @@\n--- old\r\n+++ new\r\n@@ -8,0 +9 @@\n+tail"
        let fragment = try UnifiedDiffParser.parseFragment(patch, oldPath: path("Before.swift"), newPath: path("After.swift"))
        #expect(fragment == GitDiff(oldPath: path("Before.swift"), newPath: path("After.swift"), content: .text([
            .init(oldLines: 2..<3, newLines: 2..<3, lines: [.init(.deletion, "-- old\r"), .init(.addition, "++ new\r")]),
            .init(oldLines: 8..<8, newLines: 9..<10, lines: [.init(.addition, "tail")]),
        ])))
    }

    @Test func readsAnAdditionWithNoOldPathAndADeletionWithNoNewPath() throws {
        let patch = """
        diff --git a/new file b/new file
        new file mode 100644
        index 0000000..ce01362
        --- /dev/null
        +++ b/new file\t
        @@ -0,0 +1 @@
        +hello
        diff --git a/empty b/empty
        deleted file mode 100755
        index e69de29..0000000

        """
        #expect(try UnifiedDiffParser.parse(patch) == [
            GitDiff(oldPath: nil, newPath: path("new file"), newMode: "100644", content: .text([
                .init(oldLines: 0..<0, newLines: 1..<2, lines: [.init(.addition, "hello")]),
            ])),
            GitDiff(oldPath: path("empty"), newPath: nil, oldMode: "100755", content: .text([])),
        ])
        #expect(try UnifiedDiffParser.parse("").isEmpty)
    }

    @Test(arguments: ["@@ -1 +1,2 @@\n-old\n+new", "@@ -1 +1 @@\n-old\n+new\n+extra", "@@ -1 +9223372036854775807 @@"])
    func rejectsInvalidHunkRanges(_ patch: String) {
        #expect(throws: UnifiedDiffParser.Failure.invalidHunk(String(patch.prefix(while: { $0 != "\n" })))) {
            try UnifiedDiffParser.parseFragment(patch, oldPath: path("file"), newPath: path("file"))
        }
    }

    private func path(_ value: String) -> RepoPath { RepoPath(rawValue: value) }
}
