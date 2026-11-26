import ResonantCore
import SwiftUI

public struct PRHeadBanner: View {
    @Environment(\.chromeTheme) private var chrome
    private let hasNewCommits: Bool
    private let onReload: () -> Void

    public init(
        hasNewCommits: Bool,
        onReload: @escaping () -> Void
    ) {
        self.hasNewCommits = hasNewCommits
        self.onReload = onReload
    }

    public var body: some View {
        if hasNewCommits {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10, weight: .medium))
                    .frame(width: 12, height: 12)
                    .foregroundStyle(chrome.attention.swiftUIColor)
                    .accessibilityHidden(true)
                Text("New commits pushed")
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                Spacer(minLength: 6)
                Button(action: onReload) {
                    Text("Load new commits")
                        .fontWeight(.semibold)
                        .foregroundStyle(chrome.accent.swiftUIColor)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }
            .font(.system(size: 11))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(chrome.prViewerSubtleFill.swiftUIColor)
        }
    }
}
