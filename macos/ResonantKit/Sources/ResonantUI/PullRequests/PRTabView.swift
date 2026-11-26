import ResonantCore
import SwiftUI

public struct PRTabView: View {
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
    }

    public var body: some View {
        PRHeaderView(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: nil)
    }
}
