public enum TabContent: Equatable, Sendable {
    case terminal(TerminalSession)
    case file(RepoPath)
    case diff(RepoPath, staged: Bool)
    case pullRequest(PullRequestRef)
    /// The "New tab" chooser ⌘T opens; picking an option replaces it with that session. Never persisted.
    case chooser
}

public struct Tab: Equatable, Sendable {
    public let id: TabID
    public let project: ProjectID
    public var content: TabContent
    public var titleOverride: String?
    public var origin: TabID?
    public var isPreview: Bool
    public var hasUnsavedEdits: Bool

    public init(
        id: TabID,
        project: ProjectID,
        content: TabContent,
        titleOverride: String? = nil,
        origin: TabID? = nil,
        isPreview: Bool = false,
        hasUnsavedEdits: Bool = false
    ) {
        self.id = id
        self.project = project
        self.content = content
        self.titleOverride = titleOverride
        self.origin = origin
        self.isPreview = isPreview
        self.hasUnsavedEdits = hasUnsavedEdits
    }
}
