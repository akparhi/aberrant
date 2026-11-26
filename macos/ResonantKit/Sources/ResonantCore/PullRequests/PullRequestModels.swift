import Foundation

public enum PullRequestState: String, Codable, Sendable {
    case open, draft, merged, closed
}

public struct PullRequestSummary: Equatable, Sendable {
    public let ref: PullRequestRef
    public let title: String
    public let state: PullRequestState
    public let headBranch: String
    public let baseBranch: String
    public let author: String?

    public init(ref: PullRequestRef, title: String, state: PullRequestState, headBranch: String, baseBranch: String, author: String?) {
        self.ref = ref
        self.title = title
        self.state = state
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.author = author
    }
}

public struct PullRequest: Equatable, Sendable {
    public let summary: PullRequestSummary
    public let body: String
    public let headSHA: String
    public let changes: PullRequestChanges
    public let checks: [PullRequestCheck]
    public let mergeSettings: PullRequestMergeSettings

    public init(
        summary: PullRequestSummary, body: String, headSHA: String, changes: PullRequestChanges,
        checks: [PullRequestCheck], mergeSettings: PullRequestMergeSettings
    ) {
        self.summary = summary
        self.body = body
        self.headSHA = headSHA
        self.changes = changes
        self.checks = checks
        self.mergeSettings = mergeSettings
    }
}

public struct PullRequestChanges: Equatable, Sendable {
    public let additions: Int
    public let deletions: Int
    public let fileCount: Int

    public init(additions: Int, deletions: Int, fileCount: Int) {
        self.additions = additions
        self.deletions = deletions
        self.fileCount = fileCount
    }
}

public struct PullRequestMergeSettings: Equatable, Sendable {
    public let squashMergeAllowed: Bool
    public let mergeCommitAllowed: Bool

    public init(squashMergeAllowed: Bool, mergeCommitAllowed: Bool) {
        self.squashMergeAllowed = squashMergeAllowed
        self.mergeCommitAllowed = mergeCommitAllowed
    }
}

public enum PullRequestMergeMethod: String, Codable, Sendable {
    case squash, merge
}

public struct PullRequestCheck: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case pending, passed, failed, skipped
    }

    public let id: String
    public let name: String
    public let state: State
    public let url: URL?

    public init(id: String, name: String, state: State, url: URL? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.url = url
    }
}

public struct PullRequestComment: Equatable, Identifiable, Sendable {
    public let id: String
    public let author: String?
    public let body: String
    public let createdAt: Date

    public init(id: String, author: String?, body: String, createdAt: Date) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
    }
}

public struct PullRequestFile: Equatable, Identifiable, Sendable {
    public enum Status: Equatable, Sendable {
        case added, modified, deleted, renamed(from: RepoPath)
    }

    public let path: RepoPath
    public let status: Status
    public let additions: Int
    public let deletions: Int
    public let isViewed: Bool

    public var id: RepoPath { path }

    public init(path: RepoPath, status: Status, additions: Int, deletions: Int, isViewed: Bool = false) {
        self.path = path
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.isViewed = isViewed
    }
}

public struct PullRequestFilePage: Equatable, Sendable {
    public let files: [PullRequestFile]
    public let nextPage: Int?

    public init(files: [PullRequestFile], nextPage: Int?) {
        self.files = files
        self.nextPage = nextPage
    }
}

public enum PullRequestPatch: Equatable, Sendable {
    public enum UnavailableReason: Equatable, Sendable {
        case binary, truncated, oversize
    }

    case text(String)
    case unavailable(UnavailableReason)
}
