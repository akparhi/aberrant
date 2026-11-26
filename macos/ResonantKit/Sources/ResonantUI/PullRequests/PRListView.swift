import ResonantCore
import SwiftUI

public struct PRListView: View {
    private let links: [PullRequestLink]
    private let requests: [PullRequestRef: PullRequest]
    private let onSelect: (PullRequestRef) -> Void
    private let onLink: () -> Void

    public init(
        links: [PullRequestLink],
        requests: [PullRequestRef: PullRequest],
        onSelect: @escaping (PullRequestRef) -> Void,
        onLink: @escaping () -> Void
    ) {
        self.links = links
        self.requests = requests
        self.onSelect = onSelect
        self.onLink = onLink
    }

    public var body: some View {
        VStack(alignment: .leading) {
            ForEach(links, id: \.ref) { link in
                Text(requests[link.ref]?.summary.title ?? "#\(link.ref.number)")
            }
        }
    }
}
