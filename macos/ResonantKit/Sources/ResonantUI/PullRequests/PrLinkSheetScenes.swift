import SwiftUI

extension GalleryScene {
    static let prLinkSheetScenes: [GalleryScene] = [
        GalleryScene("pr-link-sheet", size: CGSize(width: 500, height: 600)) { _ in
            PrLinkSheetGallery()
        },
    ]
}

private struct PrLinkSheetGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            example("Valid URL", url: "https://github.com/example/terminal-lab/pull/42")
            example("Issue URL", url: "https://github.com/example/terminal-lab/issues/42")
            example("Empty field", url: "")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }

    private func example(_ title: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .textStyle(.caption)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            LinkPullRequestSheet(url: url, onURLChange: { _ in }, onLink: { _ in }, onCancel: {})
                .clipShape(.rect(cornerRadius: 8))
        }
    }
}
