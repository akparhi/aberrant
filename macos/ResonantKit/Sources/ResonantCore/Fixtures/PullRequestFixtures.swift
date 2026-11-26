import Foundation

public enum PullRequestFixtures {
    public static let open = makeFixture(
        number: 42, title: "Preserve cursor position when reloading notes", state: .open,
        headBranch: "notes/preserve-cursor", headSHA: "ab18f40d3e7c91b473aee306d8aef4d2e9006bcf",
        content: Content(
            body: "## Summary\nPreserve the selection when a clean notes document reloads.\n\n- Clamp the selection if the file shrank.\n- Leave unsaved edits alone.",
            checks: [
                PullRequestCheck(
                    id: "101", name: "Build", state: .passed, url: URL(string: "https://github.com/example/terminal-lab/actions/runs/101"),
                    startedAt: Date(timeIntervalSince1970: 1_798_480_000), completedAt: Date(timeIntervalSince1970: 1_798_480_134)
                ),
                PullRequestCheck(
                    id: "102", name: "Kit tests", state: .failed, url: URL(string: "https://github.com/example/terminal-lab/actions/runs/102"),
                    startedAt: Date(timeIntervalSince1970: 1_798_480_000), completedAt: Date(timeIntervalSince1970: 1_798_480_062)
                ),
                PullRequestCheck(
                    id: "103", name: "macOS smoke test", state: .pending,
                    startedAt: Date(timeIntervalSince1970: 1_798_480_000)
                ),
            ],
            comments: [
                PullRequestComment(
                    id: "201", author: "riley", body: "Can we cover a selection past the end of the new file?",
                    createdAt: Date(timeIntervalSince1970: 1_798_473_600)
                ),
                PullRequestComment(
                    id: "202", author: "cass", body: "Added that case in `NotesSelectionTests`.",
                    createdAt: Date(timeIntervalSince1970: 1_798_477_200)
                ),
                PullRequestComment(
                    id: "review-203", author: "riley", body: "",
                    createdAt: Date(timeIntervalSince1970: 1_798_478_000), verdict: .approved
                ),
            ],
            changes: [
                Change("Sources/Notes/Selection.swift", status: .modified, additions: 1, deletions: 1, viewed: true, patch: .text("@@ -16 +16 @@\n-return selection\n+return selection.clamped(to: length)\n")),
                Change("Tests/NotesTests/NotesSelectionTests.swift", status: .added, additions: 3, deletions: 0, patch: .text("@@ -0,0 +1,3 @@\n+@Test func clampsSelection() {\n+    #expect(clamp(9, to: 4) == 4)\n+}\n")),
            ]
        )
    )

    public static let draft = makeFixture(
        number: 43, title: "Sketch a compact status row", state: .draft,
        headBranch: "sidebar/compact-status", headSHA: "c19303288899c6825bb885f7ae7e50591831ef9e",
        content: Content(checks: [PullRequestCheck(id: "104", name: "Build", state: .pending)])
    )

    public static let merged = makeFixture(
        number: 38, title: "Load project icons on demand", state: .merged,
        headBranch: "sidebar/lazy-icons", headSHA: "723932ff3073caf1f5bc1485793581fd52f641f1",
        content: Content(
            body: "Defer reading icon files until a project row appears.",
            checks: [PullRequestCheck(id: "105", name: "Build", state: .passed)],
            changes: [
                Change("Sources/Sidebar/ProjectIcon.swift", status: .modified, additions: 1, deletions: 1, patch: .text("@@ -11 +11 @@\n-let icon = loadIcon()\n+lazy var icon = loadIcon()\n")),
            ]
        )
    )

    public static let closed = makeFixture(
        number: 39, title: "Move the notes editor into a separate window", state: .closed,
        headBranch: "notes/separate-window", headSHA: "7cec22ec90b152a3bccd03d8d5f9977598c20841",
        content: Content(body: "Explores a separate notes window. The panel editor covers this use case.")
    )

    public static let large = makeFixture(
        number: 44, title: "Refresh the terminal theme catalogue", state: .open,
        headBranch: "themes/catalogue-refresh", headSHA: "2a5448e2ed55e2dd6b636a95cd965be7a5712f3c",
        content: Content(
            body: "Refresh the bundled palettes and their previews. The first page includes examples of each unavailable diff state.",
            checks: [PullRequestCheck(id: "106", name: "Validate palettes", state: .passed)],
            changes: [
                Change("Assets/Themes/Preview.png", status: .modified, additions: 0, deletions: 0, patch: .unavailable(.binary)),
                Change("Assets/Themes/catalogue.json", status: .modified, additions: 7_135, deletions: 3_002, patch: .unavailable(.truncated)),
                Change("Assets/Themes/swatches.svg", status: .added, additions: 56_820, deletions: 0, patch: .unavailable(.oversize)),
            ] + (1...297).map { index in
                Change("Assets/Themes/Palettes/palette-\(index).conf", status: .modified, additions: 1, deletions: 1,
                       viewed: index == 1, patch: .text("@@ -8 +8 @@\n-foreground = #eeeeee\n+foreground = #f2f2f2\n"))
            }
        )
    )

    public static let all = [open, draft, merged, closed, large]

    private struct Content {
        var body = ""
        var checks: [PullRequestCheck] = []
        var comments: [PullRequestComment] = []
        var changes: [Change] = []
    }

    private struct Change {
        let file: PullRequestFile
        let patch: PullRequestPatch

        init(
            _ path: String, status: PullRequestFile.Status, additions: Int, deletions: Int,
            viewed: Bool = false, patch: PullRequestPatch
        ) {
            self.file = PullRequestFile(
                path: RepoPath(rawValue: path), status: status, additions: additions, deletions: deletions, isViewed: viewed
            )
            self.patch = patch
        }
    }

    private static func makeFixture(
        number: Int, title: String, state: PullRequestState, headBranch: String, headSHA: String, content: Content
    ) -> FakePullRequestService.Fixture {
        let files = content.changes.map(\.file)
        let ref = PullRequestRef(host: "github.com", repo: "example/terminal-lab", number: number)
        let request = PullRequest(
            summary: PullRequestSummary(ref: ref, title: title, state: state, headBranch: headBranch, baseBranch: "main", author: "cass"),
            body: content.body, headSHA: headSHA,
            changes: PullRequestChanges(
                additions: files.reduce(0) { $0 + $1.additions },
                deletions: files.reduce(0) { $0 + $1.deletions },
                fileCount: files.count
            ),
            checks: content.checks,
            mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: false)
        )
        return FakePullRequestService.Fixture(
            pullRequest: request, comments: content.comments, files: files,
            patches: Dictionary(uniqueKeysWithValues: content.changes.map { ($0.file.path, $0.patch) })
        )
    }
}
