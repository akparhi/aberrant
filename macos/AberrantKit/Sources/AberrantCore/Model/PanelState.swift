public enum UpperMode: String, Codable, Sendable {
    case files, changes, pullRequests
}

public struct PanelState: Equatable, Codable, Sendable {
    public var isOpen: Bool
    public var upper: UpperMode
    public var split: Double
    public var width: Double
    public var selectedPullRequest: PullRequestRef?

    public init(
        isOpen: Bool = false,
        upper: UpperMode = .files,
        split: Double = 490.0 / 893,
        width: Double = 320,
        selectedPullRequest: PullRequestRef? = nil
    ) {
        self.isOpen = isOpen
        self.upper = upper
        self.split = split
        self.width = width
        self.selectedPullRequest = selectedPullRequest
    }
}
