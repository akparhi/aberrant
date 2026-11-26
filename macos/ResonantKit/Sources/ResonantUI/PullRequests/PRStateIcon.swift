import ResonantCore
import SwiftUI

public struct PRStateIcon: View {
    @Environment(\.chromeTheme) private var chrome
    private let state: PullRequestState

    public init(
        state: PullRequestState
    ) {
        self.state = state
    }

    public var body: some View {
        let (name, tint): (String, ThemeColor) = switch state {
        case .open: ("git-pull-request", chrome.success)
        case .draft: ("git-pull-request-draft", chrome.mutedForeground)
        case .merged: ("git-merge", chrome.merged)
        case .closed: ("git-pull-request-closed", chrome.danger)
        }
        IconLoader.image(named: "PullRequest/\(name)")?
            .resizable()
            .frame(width: 16, height: 16)
            .foregroundStyle(tint.swiftUIColor)
            .accessibilityLabel(Text(state.rawValue.capitalized))
    }
}
