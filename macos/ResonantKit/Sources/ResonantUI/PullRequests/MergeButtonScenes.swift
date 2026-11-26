import ResonantCore
import SwiftUI

extension GalleryScene {
    static let mergeButtonScenes = [
        GalleryScene("merge-button", size: CGSize(width: 320, height: 603)) { theme in
            VStack(alignment: .leading, spacing: 24) {
                sample("Merge · default", theme: theme) {
                    footer(.ready(.squash))
                }
                sample("Merge · second click, squash", theme: theme) {
                    footer(.confirming(.squash))
                }
                sample("Merge · method menu open", theme: theme) {
                    footer(.choosing(.squash)).padding(.top, 76)
                }
                sample("Merge · merge commit, confirm", theme: theme) {
                    footer(.confirming(.merge))
                }
                sample("Merge · squash not allowed, menu open", theme: theme) {
                    footer(.choosing(.squash), settings: .init(squashMergeAllowed: false, mergeCommitAllowed: true))
                        .padding(.top, 76)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]

    private static func footer(
        _ phase: MergePhase,
        settings: PullRequestMergeSettings = .init(squashMergeAllowed: true, mergeCommitAllowed: true)
    ) -> some View {
        let open = PrViewerMock.request
        let request = PullRequest(
            summary: open.summary, body: open.body, headSHA: open.headSHA, changes: open.changes,
            checks: open.checks, mergeSettings: settings
        )
        return PRActionsView(request: request, mergePhase: phase, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
    }

    private static func sample<Content: View>(
        _ title: String, theme: GalleryTheme, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(theme.chrome.faintForeground.swiftUIColor)
                .frame(height: 15)
            content()
        }
    }
}
