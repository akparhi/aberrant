import ResonantCore
import SwiftUI

public struct PRViewerView: View {
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void
    private let onPopOut: () -> Void

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        onPopOut: @escaping () -> Void
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.onPopOut = onPopOut
    }

    public var body: some View {
        VStack(alignment: .leading) {
            PRHeaderView(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: onPopOut)
            Text("Summary / Code")
        }
    }
}
