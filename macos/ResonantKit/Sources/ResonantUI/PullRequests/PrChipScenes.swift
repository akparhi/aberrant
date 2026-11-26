import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prChipScenes: [GalleryScene] = [
        GalleryScene("pr-chip", size: CGSize(width: 280, height: 148)) { _ in PrChipGallery() },
        GalleryScene("pr-chip-sheet", size: CGSize(width: 280, height: 40)) { _ in PrChipSheet() },
    ]
}

private struct PrChipGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let passing = PullRequestFixtures.large.pullRequest
        let pending = PullRequestFixtures.draft.pullRequest
        let failing = PullRequestFixtures.open.pullRequest
        let merged = PullRequestFixtures.merged.pullRequest
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            row("One pull request", requests: [passing])
            row("Several pull requests", requests: [merged, passing, pending])
            row("Failing checks", requests: [passing, pending, failing])
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(chrome.surface.swiftUIColor)
    }

    private func row(_ title: String, requests: [PullRequest]) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(chrome.foreground.swiftUIColor)
            PRChipView(requests: requests, onSelect: { _ in })
        }
    }
}

/// Mirrors the "PR chip" variants (xhCjr) on the component sheet fbqYM: open, draft, merged, closed.
private struct PrChipSheet: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        ZStack(alignment: .topLeading) {
            chip(.open, checks: [.passed], x: 12)
            chip(.draft, checks: [.passed], x: 86)
            chip(.merged, checks: [], x: 160)
            chip(.closed, checks: [], x: 222)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }

    private func chip(_ state: PullRequestState, checks: [PullRequestCheck.State], x: CGFloat) -> some View {
        let request = PullRequest(
            summary: PullRequestSummary(
                ref: PullRequestRef(host: "github.com", repo: "akp/resonant", number: 1234),
                title: "", state: state, headBranch: "", baseBranch: "", author: nil
            ),
            body: "", headSHA: "",
            changes: PullRequestChanges(additions: 0, deletions: 0, fileCount: 0),
            checks: checks.map { PullRequestCheck(id: "\($0)", name: "", state: $0) },
            mergeSettings: PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true)
        )
        return PRChipView(requests: [request], onSelect: { _ in }).offset(x: x, y: 12)
    }
}
