import ResonantCore
import SwiftUI

public struct PRTabView: View {
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void
    private let panes: (files: AnyView, diff: AnyView)?
    @Environment(\.chromeTheme) private var chrome

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.panes = nil
    }

    public init<Files: View, Diff: View>(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        @ViewBuilder files: () -> Files,
        @ViewBuilder diff: () -> Diff
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.panes = (AnyView(files()), AnyView(diff()))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PRHeaderView(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(chrome.surface.swiftUIColor)

            if let panes {
                Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
                HStack(spacing: 0) {
                    panes.files
                        .frame(width: 230)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                        .background(chrome.surface.swiftUIColor)
                    Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1)
                    panes.diff
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }
}
