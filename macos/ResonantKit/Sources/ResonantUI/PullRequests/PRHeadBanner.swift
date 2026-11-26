import SwiftUI

public struct PRHeadBanner: View {
    private let hasNewCommits: Bool
    private let onReload: () -> Void

    public init(
        hasNewCommits: Bool,
        onReload: @escaping () -> Void
    ) {
        self.hasNewCommits = hasNewCommits
        self.onReload = onReload
    }

    public var body: some View {
        if hasNewCommits {
            Text("Load new commits")
        }
    }
}
