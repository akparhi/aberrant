import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prListScenes: [GalleryScene] = [
        // Mirrors the "PR list" node (dfa39) of mock frame meBzJ, so the render can be diffed against it; #1287's tab is active.
        GalleryScene("pr-list", size: CGSize(width: 320, height: 164)) { _ in
            prList(selected: 1287, [
                (mockRequest(1287, "Right panel: PR viewer with Summary…", "akp/resonant-panel-pr-viewer-summary…",
                             [.passed, .failed, .pending]), .agent),
                (mockRequest(418, "Right panel: file tree and diff", "akp/resonant-panel",
                             [.passed, .passed, .passed, .passed, .pending]), .branch),
            ])
        },
        GalleryScene("pr-list-states", size: CGSize(width: 320, height: 256)) { _ in
            prList([
                (PullRequestFixtures.open.pullRequest, .agent),
                (PullRequestFixtures.draft.pullRequest, .branch),
                (PullRequestFixtures.merged.pullRequest, .manual),
            ])
        },
    ]

    private static func prList(selected: Int? = nil, _ fixtures: [(PullRequest, LinkSource)]) -> PRListView {
        let links = fixtures.compactMap { request, source -> PullRequestLink? in
            let ref = request.summary.ref
            guard let url = URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)") else { return nil }
            return PullRequestLink(ref: ref, url: url, source: source)
        }
        let requests = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.0.summary.ref, $0.0) })
        let selectedRef = links.first { $0.ref.number == selected }?.ref
        return PRListView(links: links, requests: requests, selected: selectedRef, onSelect: { _ in }, onLink: {})
    }

    private static func mockRequest(
        _ number: Int, _ title: String, _ branch: String, _ checks: [PullRequestCheck.State]
    ) -> PullRequest {
        PullRequest(
            summary: PullRequestSummary(
                ref: PullRequestRef(host: "github.com", repo: "akp/resonant", number: number),
                title: title, state: .open, headBranch: branch, baseBranch: "dev", author: "akp"
            ),
            body: "", headSHA: "",
            changes: PullRequestChanges(additions: 0, deletions: 0, fileCount: 0),
            checks: checks.enumerated().map { PullRequestCheck(id: "\($0.offset)", name: "Check \($0.offset)", state: $0.element) },
            mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true)
        )
    }
}
