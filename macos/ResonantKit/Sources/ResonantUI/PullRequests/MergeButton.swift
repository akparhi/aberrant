import ResonantCore
import SwiftUI

public struct MergeButton: View {
    private let settings: PullRequestMergeSettings
    private let onConfirm: (PullRequestMergeMethod) -> Void

    public init(
        settings: PullRequestMergeSettings,
        onConfirm: @escaping (PullRequestMergeMethod) -> Void
    ) {
        self.settings = settings
        self.onConfirm = onConfirm
    }

    public var body: some View {
        Text("Squash and merge")
    }
}
