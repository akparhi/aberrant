import Foundation

public enum LinkSource: String, Codable, Sendable {
    case manual, created, agent, branch
}

public struct PullRequestLink: Equatable, Codable, Sendable {
    public let ref: PullRequestRef
    public let url: URL
    public var source: LinkSource

    public init(ref: PullRequestRef, url: URL, source: LinkSource) {
        self.ref = ref
        self.url = url
        self.source = source
    }
}
