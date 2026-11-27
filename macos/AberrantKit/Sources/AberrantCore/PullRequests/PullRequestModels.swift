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
    public let startedAt: Date?
    public let completedAt: Date?

    public init(
        id: String, name: String, state: State, url: URL? = nil, startedAt: Date? = nil, completedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.url = url
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    /// Wall time of a finished run. Nil while it runs, and for status contexts, which report no start.
    public var duration: TimeInterval? {
        guard let startedAt, let completedAt, completedAt >= startedAt else { return nil }
        return completedAt.timeIntervalSince(startedAt)
    }

    /// What Fix hands a new Claude session in the project.
    public func fixPrompt(for ref: PullRequestRef) -> String {
        let log = url.map { "The log is at \($0.absoluteString)." } ?? "GitHub reports no log URL for it."
        return "The check \"\(name)\" failed on pull request \(ref.repo)#\(ref.number). \(log) Find the cause and fix it."
    }
}

/// One entry of a pull request's conversation: an issue comment, or a submitted review when `verdict` is set.
public struct PullRequestComment: Equatable, Identifiable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case approved, changesRequested, dismissed
    }

    public let id: String
    public let author: String?
    public let body: String
    public let createdAt: Date
    public let verdict: Verdict?

    public init(id: String, author: String?, body: String, createdAt: Date, verdict: Verdict? = nil) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.verdict = verdict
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
