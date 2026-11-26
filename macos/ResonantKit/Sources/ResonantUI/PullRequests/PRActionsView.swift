import ResonantCore
import SwiftUI

public struct PRActionsView: View {
    @Environment(\.chromeTheme) private var chrome
    private let request: PullRequest
    private let onApprove: (String) -> Void
    private let onMerge: (PullRequestMergeMethod, String) -> Void
    private let onReadyForReview: () -> Void

    public init(
        request: PullRequest,
        onApprove: @escaping (String) -> Void,
        onMerge: @escaping (PullRequestMergeMethod, String) -> Void,
        onReadyForReview: @escaping () -> Void
    ) {
        self.request = request
        self.onApprove = onApprove
        self.onMerge = onMerge
        self.onReadyForReview = onReadyForReview
    }

    public var body: some View {
        switch request.summary.state {
        case .open, .draft:
            HStack(spacing: 8) {
                Button("Approve") { onApprove(request.headSHA) }
                    .buttonStyle(.bordered)
                Spacer(minLength: 0)
                if request.summary.state == .draft {
                    Button("Ready for review", action: onReadyForReview)
                        .buttonStyle(.borderedProminent)
                        .tint(chrome.accent.swiftUIColor)
                } else {
                    MergeButton(settings: request.mergeSettings) { method in
                        onMerge(method, request.headSHA)
                    }
                    .id(request.headSHA)
                }
            }
            .id(request.summary.ref)
            .padding(12)
            .overlay(alignment: .top) {
                Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
            }
        case .merged, .closed:
            EmptyView()
        }
    }
}
