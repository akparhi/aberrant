import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prChipScenes: [GalleryScene] = [
        GalleryScene("pr-chip", size: CGSize(width: 280, height: 148)) { _ in PrChipGallery() },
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
