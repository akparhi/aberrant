import ResonantCore
import SwiftUI

extension GalleryScene {
    static let mergeButtonScenes = [
        GalleryScene("merge-button", size: CGSize(width: 320, height: 394)) { theme in
            let allowed = PullRequestMergeSettings(squashMergeAllowed: true, mergeCommitAllowed: true)
            let squashForbidden = PullRequestMergeSettings(squashMergeAllowed: false, mergeCommitAllowed: true)
            VStack(alignment: .leading, spacing: 16) {
                sample("Rest", theme: theme) {
                    MergeButton(settings: allowed, onConfirm: { _ in })
                }
                sample("Menu", theme: theme) {
                    MergeMethodMenu(settings: allowed, selected: .squash, onSelect: { _ in })
                }
                sample("Confirm", theme: theme) {
                    InlineConfirm(title: PullRequestMergeMethod.squash.confirmationTitle, onConfirm: {}, onCancel: {})
                }
                sample("Forbidden method", theme: theme) {
                    VStack(alignment: .leading, spacing: 6) {
                        MergeButton(settings: squashForbidden, onConfirm: { _ in })
                        MergeMethodMenu(settings: squashForbidden, selected: .squash, onSelect: { _ in })
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]

    private static func sample<Content: View>(
        _ title: String, theme: GalleryTheme, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(theme.chrome.mutedForeground.swiftUIColor)
            content()
        }
    }
}
