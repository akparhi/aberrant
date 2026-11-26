import ResonantCore
import SwiftUI

public struct PRChipView: View {
    private let requests: [PullRequest]
    private let onSelect: (PullRequestRef) -> Void

    public init(
        requests: [PullRequest],
        onSelect: @escaping (PullRequestRef) -> Void
    ) {
        self.requests = requests
        self.onSelect = onSelect
    }

    public var body: some View {
        if let request = requests.first {
            Text("#\(request.summary.ref.number) · \(requests.count) linked")
        }
    }
}
