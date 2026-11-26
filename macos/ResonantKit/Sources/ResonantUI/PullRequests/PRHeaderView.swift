import ResonantCore
import SwiftUI

public struct PRHeaderView: View {
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void
    private let onPopOut: (() -> Void)?

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        onPopOut: (() -> Void)?
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.onPopOut = onPopOut
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text("#\(request.summary.ref.number) \(request.summary.title)")
            Text("\(request.summary.headBranch) → \(request.summary.baseBranch)")
        }
    }
}
