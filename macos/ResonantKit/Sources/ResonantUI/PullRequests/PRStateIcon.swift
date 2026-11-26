import ResonantCore
import SwiftUI

public struct PRStateIcon: View {
    @Environment(\.chromeTheme) private var chrome
    private let state: PullRequestState
    private let size: CGFloat

    public init(state: PullRequestState) {
        self.init(state: state, size: 12)
    }

    public init(state: PullRequestState, size: CGFloat) {
        self.state = state
        self.size = size
    }

    public var body: some View {
        let (name, tint): (String, ThemeColor) = switch state {
        case .open: ("git-pull-request", chrome.success)
        case .draft: ("git-pull-request-draft", chrome.faintForeground)
        case .merged: ("git-merge", chrome.merged)
        case .closed: ("git-pull-request-closed", chrome.danger)
        }
        // Filling through a mask keeps the exact token colour; tinting the template NSImage shifts it.
        tint.swiftUIColor
            .frame(width: size, height: size)
            .mask { IconLoader.image(named: "PullRequest/\(name)")?.resizable() }
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(Text(state.rawValue.capitalized))
    }
}

/// The mock's "PR chip": state icon and number, without a background.
struct PRNumberLabel: View {
    @Environment(\.chromeTheme) private var chrome
    let state: PullRequestState
    let number: Int

    var body: some View {
        HStack(spacing: 2) {
            PRStateIcon(state: state)
            Text(verbatim: "#\(number)")
                .textStyle(.prNumber)
                .foregroundStyle(numberColor.swiftUIColor)
                .fixedSize()
        }
        // The mock's chip component is 1 pt wider than its icon, gap and number (#1287: 45, #418: 39).
        .padding(.trailing, 1)
    }

    private var numberColor: ThemeColor {
        switch state {
        case .open, .merged: chrome.foreground
        case .draft, .closed: chrome.mutedForeground
        }
    }
}
