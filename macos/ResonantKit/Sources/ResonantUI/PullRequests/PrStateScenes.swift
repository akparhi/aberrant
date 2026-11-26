import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prStateScenes = [GalleryScene("pr-state", size: CGSize(width: 320, height: 88)) { _ in
        PRStateGallery()
    }]
}

private struct PRStateGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 0) {
            ForEach([PullRequestState.open, .draft, .merged, .closed], id: \.self) { state in
                VStack(spacing: 8) {
                    PRStateIcon(state: state)
                        .accessibilityHidden(true)
                    Text(state.rawValue.capitalized)
                        .textStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }
}
