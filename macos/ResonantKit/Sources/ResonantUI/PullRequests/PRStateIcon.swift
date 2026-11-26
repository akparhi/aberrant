import ResonantCore
import SwiftUI

public struct PRStateIcon: View {
    private let state: PullRequestState

    public init(
        state: PullRequestState
    ) {
        self.state = state
    }

    public var body: some View {
        Text(state.rawValue.capitalized)
    }
}
