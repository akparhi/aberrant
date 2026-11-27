public enum UpperMode: String, Codable, Sendable {
    case files, changes, pullRequests
}

public enum LowerMode: String, Codable, Sendable {
    case todos, notes
}

public enum PanelArea: String, Codable, Sendable {
    case upper, lower
}

public struct PanelState: Equatable, Codable, Sendable {
    public var isOpen: Bool
    public var upper: UpperMode
    public var lower: LowerMode
    public var collapsed: Set<PanelArea>
    public var split: Double
    public var width: Double
    public var selectedPullRequest: PullRequestRef?

    public init(
        isOpen: Bool = false,
        upper: UpperMode = .files,
        lower: LowerMode = .todos,
        collapsed: Set<PanelArea> = [],
        split: Double = 490.0 / 893,
        width: Double = 320,
        selectedPullRequest: PullRequestRef? = nil
    ) {
        self.isOpen = isOpen
        self.upper = upper
        self.lower = lower
        self.collapsed = collapsed
        self.split = split
        self.width = width
        self.selectedPullRequest = selectedPullRequest
    }
}
