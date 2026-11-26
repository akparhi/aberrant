import ResonantCore
import SwiftUI

public struct PRActionsView: View {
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
        if request.summary.state == .draft {
            Text("Ready for review")
        } else if request.summary.state == .open {
            Text("Approve / Merge")
        }
    }
}
