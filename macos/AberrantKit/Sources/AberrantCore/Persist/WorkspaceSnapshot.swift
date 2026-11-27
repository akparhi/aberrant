import Foundation

public struct WorkspaceSnapshot: Sendable {
    private static let version = 1
    private let document: Document

    public init(_ state: WorkspaceState) {
        var projects: [String: SavedProject] = [:]
        for project in state.projects {
            let id = project.id
            projects[id.rawValue] = SavedProject(
                tabs: (state.tabs[id] ?? []).map(SavedTab.init),
                selectedTab: state.selectedTab[id],
                panel: state.panels[id]
            )
        }
        document = Document(
            version: Self.version,
            projects: projects,
            selectedProject: state.selectedProject,
            sidebarCollapsed: state.sidebarCollapsed
        )
    }

    private init(document: Document) {
        self.document = document
    }

    /// Returns nil for a missing, malformed, or unsupported snapshot. Other read errors propagate.
    public static func load(from url: URL) throws -> WorkspaceSnapshot? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        let decoder = JSONDecoder()
        guard (try? decoder.decode(Header.self, from: data))?.version == version,
              let document = try? decoder.decode(Document.self, from: data) else { return nil }
        return WorkspaceSnapshot(document: document)
    }

    /// Replaces the snapshot after encoding succeeds. The workspace owner sequences writes.
    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Overlays persisted state on the current configuration. The caller validates files and materializes tabs.
    public func restore(into configured: WorkspaceState) -> WorkspaceState {
        var state = configured
        state.sidebarCollapsed = document.sidebarCollapsed
        if let selected = document.selectedProject, state.projects.contains(where: { $0.id == selected }) {
            state.selectedProject = selected
        }
        for project in state.projects {
            let id = project.id
            guard let saved = document.projects[id.rawValue] else { continue }
            let tabs = saved.tabs.compactMap { $0.restore(in: id) }
            state.tabs[id] = tabs
            state.selectedTab[id] = tabs.first(where: { $0.id == saved.selectedTab })?.id ?? tabs.first?.id
            state.panels[id] = saved.panel
        }
        return state
    }
}

private extension WorkspaceSnapshot {
    struct Header: Decodable {
        let version: Int
    }

    struct Document: Codable, Sendable {
        let version: Int
        let projects: [String: SavedProject]
        let selectedProject: ProjectID?
        let sidebarCollapsed: Bool
    }

    struct SavedProject: Codable, Sendable {
        let tabs: [SavedTab]
        let selectedTab: TabID?
        let panel: PanelState?
    }

    struct SavedTab: Codable, Sendable {
        let id: TabID
        let content: Content
        let titleOverride: String?
        let origin: TabID?
        let isPreview: Bool

        init(_ tab: Tab) {
            id = tab.id
            content = Content(tab.content)
            titleOverride = tab.titleOverride
            origin = tab.origin
            isPreview = tab.isPreview
        }

        func restore(in project: ProjectID) -> Tab? {
            guard let restored = content.restored else { return nil }
            return Tab(id: id, project: project, content: restored, titleOverride: titleOverride, origin: origin, isPreview: isPreview)
        }
    }

    struct SavedTerminal: Codable, Sendable {
        let launcher: LauncherID?
        let pullRequests: [PullRequestLink]
        let dismissedPullRequests: Set<PullRequestRef>

        init(_ session: TerminalSession) {
            launcher = session.launcher
            pullRequests = session.pullRequests
            dismissedPullRequests = session.dismissedPullRequests
        }

        var restored: TerminalSession {
            TerminalSession(launcher: launcher, pullRequests: pullRequests, dismissedPullRequests: dismissedPullRequests)
        }
    }

    enum Content: Codable, Sendable {
        case terminal(SavedTerminal)
        case file(RepoPath)
        case diff(RepoPath, staged: Bool)
        case pullRequest(PullRequestRef)
        case unknown(String)

        private enum Kind: String {
            case terminal, file, diff, pullRequest
        }

        private enum CodingKeys: String, CodingKey {
            case kind, session, path, staged, ref
        }

        init(_ content: TabContent) {
            switch content {
            case .terminal(let session): self = .terminal(SavedTerminal(session))
            case .file(let path): self = .file(path)
            case .diff(let path, let staged): self = .diff(path, staged: staged)
            case .pullRequest(let ref): self = .pullRequest(ref)
            case .chooser: self = .unknown("chooser")
            }
        }

        var restored: TabContent? {
            switch self {
            case .terminal(let session): .terminal(session.restored)
            case .file(let path): .file(path)
            case .diff(let path, let staged): .diff(path, staged: staged)
            case .pullRequest(let ref): .pullRequest(ref)
            case .unknown: nil
            }
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try fields.decode(String.self, forKey: .kind)
            switch Kind(rawValue: kind) {
            case .terminal: self = .terminal(try fields.decode(SavedTerminal.self, forKey: .session))
            case .file: self = .file(try fields.decode(RepoPath.self, forKey: .path))
            case .diff: self = .diff(try fields.decode(RepoPath.self, forKey: .path), staged: try fields.decode(Bool.self, forKey: .staged))
            case .pullRequest: self = .pullRequest(try fields.decode(PullRequestRef.self, forKey: .ref))
            case nil: self = .unknown(kind)
            }
        }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .terminal(let session):
                try fields.encode(Kind.terminal.rawValue, forKey: .kind)
                try fields.encode(session, forKey: .session)
            case .file(let path):
                try fields.encode(Kind.file.rawValue, forKey: .kind)
                try fields.encode(path, forKey: .path)
            case .diff(let path, let staged):
                try fields.encode(Kind.diff.rawValue, forKey: .kind)
                try fields.encode(path, forKey: .path)
                try fields.encode(staged, forKey: .staged)
            case .pullRequest(let ref):
                try fields.encode(Kind.pullRequest.rawValue, forKey: .kind)
                try fields.encode(ref, forKey: .ref)
            case .unknown(let kind):
                try fields.encode(kind, forKey: .kind)
            }
        }
    }
}
