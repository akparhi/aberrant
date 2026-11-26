import ResonantCore
import SwiftUI

public struct PRActionsView: View {
    @Environment(\.chromeTheme) private var chrome
    private let request: PullRequest
    private let onApprove: (String) -> Void
    private let onMerge: (PullRequestMergeMethod, String) -> Void
    private let onReadyForReview: () -> Void
    private let mergePhase: MergePhase

    public init(
        request: PullRequest,
        onApprove: @escaping (String) -> Void,
        onMerge: @escaping (PullRequestMergeMethod, String) -> Void,
        onReadyForReview: @escaping () -> Void
    ) {
        self.init(request: request, mergePhase: .ready(.squash), onApprove: onApprove, onMerge: onMerge, onReadyForReview: onReadyForReview)
    }

    init(
        request: PullRequest,
        mergePhase: MergePhase,
        onApprove: @escaping (String) -> Void,
        onMerge: @escaping (PullRequestMergeMethod, String) -> Void,
        onReadyForReview: @escaping () -> Void
    ) {
        self.mergePhase = mergePhase
        self.request = request
        self.onApprove = onApprove
        self.onMerge = onMerge
        self.onReadyForReview = onReadyForReview
    }

    public var body: some View {
        switch request.summary.state {
        case .open, .draft:
            Group {
                if request.summary.state == .draft {
                    HStack(spacing: 0) {
                        approveButton
                        Spacer(minLength: 8)
                        Button(action: onReadyForReview) {
                            Text("Ready for review")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(chrome.background.swiftUIColor)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(chrome.accent.swiftUIColor, in: .rect(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    MergeButton(settings: request.mergeSettings, phase: mergePhase) { method in
                        onMerge(method, request.headSHA)
                    } leading: {
                        approveButton
                        Spacer(minLength: 8)
                    }
                    .id(request.headSHA)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .id(request.summary.ref)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(chrome.surface.swiftUIColor)
            .overlay(alignment: .top) {
                Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
            }
        case .merged, .closed:
            EmptyView()
        }
    }

    private var approveButton: some View {
        Button { onApprove(request.headSHA) } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .frame(width: 13, height: 13)
                    .foregroundStyle(chrome.success.swiftUIColor)
                    .accessibilityHidden(true)
                Text("Approve")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(chrome.prViewerSecondary.swiftUIColor)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
