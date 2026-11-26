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
            HStack(spacing: 8) {
                Text("New commits available")
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                Spacer(minLength: 0)
                Button("Load new commits", action: onReload)
                    .buttonStyle(.bordered)
                    .tint(chrome.accent.swiftUIColor)
                    .fixedSize()
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
