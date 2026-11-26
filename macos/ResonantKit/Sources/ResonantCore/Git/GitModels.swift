import Foundation

public struct GitWorktree: Equatable, Sendable {
    public let root: URL
    public let branch: String?
    public let baseBranch: String?
    public let remoteURL: String?
    /// Holds this worktree's index and HEAD. A linked worktree's sits under the common directory, outside `root`.
    public let gitDirectory: URL?
    /// Holds the refs and objects every worktree of the repository shares.
    public let commonDirectory: URL?
    /// HEAD's abbreviated SHA, or nil before the first commit.
    public let headCommit: String?

    public init(
        root: URL, branch: String?, baseBranch: String? = nil, remoteURL: String? = nil,
        gitDirectory: URL? = nil, commonDirectory: URL? = nil, headCommit: String? = nil
    ) {
        self.root = root
        self.branch = branch
        self.baseBranch = baseBranch
        self.remoteURL = remoteURL
        self.gitDirectory = gitDirectory
        self.commonDirectory = commonDirectory
        self.headCommit = headCommit
    }
}

public struct GitLineCounts: Equatable, Sendable {
    public let additions: Int
    public let deletions: Int

    public init(additions: Int, deletions: Int) {
        self.additions = additions
        self.deletions = deletions
    }
}

public struct GitChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case added, modified, deleted, typeChanged, untracked
        case renamed(from: RepoPath)
        case copied(from: RepoPath)
        case unmerged(index: ConflictStatus, worktree: ConflictStatus)
    }

    public enum ConflictStatus: String, Sendable {
        case added = "A"
        case deleted = "D"
        case updated = "U"
    }

    public let path: RepoPath
    public let kind: Kind
    public let lineCounts: GitLineCounts?

    public init(path: RepoPath, kind: Kind, lineCounts: GitLineCounts? = nil) {
        self.path = path
        self.kind = kind
        self.lineCounts = lineCounts
    }

    /// Every path the change touches in the index: a rename removes its source as well as adding its path.
    public var indexPaths: [RepoPath] {
        if case .renamed(let source) = kind { return [source, path] }
        return [path]
    }
}

public struct GitStatus: Equatable, Sendable {
    public let staged: [GitChange]
    public let unstaged: [GitChange]

    public init(staged: [GitChange], unstaged: [GitChange]) {
        self.staged = staged
        self.unstaged = unstaged
    }
}

public struct GitDiff: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case binary
        case text([GitDiffHunk])
    }

    public let oldPath: RepoPath?
    public let newPath: RepoPath?
    public let oldMode: String?
    public let newMode: String?
    public let content: Content

    public init(oldPath: RepoPath?, newPath: RepoPath?, oldMode: String? = nil, newMode: String? = nil, content: Content) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.oldMode = oldMode
        self.newMode = newMode
        self.content = content
    }
}

public struct GitDiffHunk: Equatable, Sendable {
    public let oldLines: Range<Int>
    public let newLines: Range<Int>
    public let heading: String?
    public let lines: [GitDiffLine]

    public init(oldLines: Range<Int>, newLines: Range<Int>, heading: String? = nil, lines: [GitDiffLine]) {
        self.oldLines = oldLines
        self.newLines = newLines
        self.heading = heading
        self.lines = lines
    }
}

public struct GitDiffLine: Equatable, Sendable {
    public enum Kind: Sendable {
        case context, addition, deletion
    }

    public let kind: Kind
    public let text: String
    public let hasNewline: Bool

    public init(_ kind: Kind, _ text: String, hasNewline: Bool = true) {
        self.kind = kind
        self.text = text
        self.hasNewline = hasNewline
    }
}
