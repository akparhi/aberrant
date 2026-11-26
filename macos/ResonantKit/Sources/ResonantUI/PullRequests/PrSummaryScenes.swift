import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prSummaryScenes: [GalleryScene] = [
        GalleryScene("pr-summary", size: CGSize(width: 644, height: 320)) { _ in
            PrSummaryGallery()
        },
    ]
}

private struct PrSummaryGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 4) {
            ScrollView {
                PRSummaryView(markdown: """
                    Adds a pull request viewer to the right panel. Each session shows its own linked pull requests.

                    - Read the description and check results without leaving the terminal.
                    - Open the Code tab to see the changed files.
                    - Load new commits when you're ready to review them.

                    Verified in a worktree with two linked pull requests and one unlinked terminal tab.
                    """)
                    .padding(12)
            }
            .background(chrome.surface.swiftUIColor)

            PRSummaryView(markdown: "")
                .padding(12)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(chrome.surface.swiftUIColor)
        }
        .background(chrome.raised.swiftUIColor)
    }
}
