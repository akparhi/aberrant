public struct PullRequestRef: Hashable, Codable, Sendable {
    public let host: String
    public let repo: String
    public let number: Int

    public init(host: String, repo: String, number: Int) {
        self.host = host
        self.repo = repo
        self.number = number
    }
}
