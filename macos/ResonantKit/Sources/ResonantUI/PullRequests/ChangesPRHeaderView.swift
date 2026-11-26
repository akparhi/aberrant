import ResonantCore
import SwiftUI

public struct ChangesPRHeaderView: View {
    private let request: PullRequest
    private let onSelect: () -> Void
    private let onOpenOnGitHub: () -> Void

    public init(
        request: PullRequest,
        onSelect: @escaping () -> Void,
        onOpenOnGitHub: @escaping () -> Void
    ) {
        self.request = request
        self.onSelect = onSelect
        self.onOpenOnGitHub = onOpenOnGitHub
    }

    public var body: some View {
        Text(request.summary.title)
    }
}
