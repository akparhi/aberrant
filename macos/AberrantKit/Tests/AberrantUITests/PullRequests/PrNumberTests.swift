import AberrantCore
@testable import AberrantUI
import SwiftUI
import Testing

/// A pull request number is an identifier, so VoiceOver reads "15360", never "15,360".
@MainActor
struct PrNumberTests {
    @Test func changesRowLabelsCarryTheNumberUngrouped() throws {
        let summary = PullRequestSummary(
            ref: PullRequestRef(host: "github.com", repo: "example/terminal-lab", number: 15_360),
            title: "Clamp the selection", state: .open, headBranch: "notes/clamp", baseBranch: "main", author: "cass"
        )
        let request = PullRequest(
            summary: summary, body: "", headSHA: "ab18f40d3e7c91b473aee306d8aef4d2e9006bcf",
            changes: PullRequestChanges(additions: 1, deletions: 1, fileCount: 1), checks: [],
            mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: false)
        )
        let scene = GalleryScene("pr-number-probe", size: CGSize(width: 320, height: 80)) { _ in
            ChangesPRHeaderView(request: request, onSelect: {}, onOpenOnGitHub: {})
        }
        let labels = try GalleryLayoutDump.render(scene, theme: .oldestHouse).layout.elements.compactMap(\.label)

        #expect(labels.contains("Pull request 15360, Clamp the selection, open"))
        #expect(labels.contains("Open pull request 15360 on GitHub"))
        #expect(!labels.contains { $0.contains("15,360") })
    }
}
