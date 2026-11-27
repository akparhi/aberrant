import Foundation

extension PullRequestRef {
    /// Parses a pull request URL (`https://host/owner/repo/pull/12[/files...]`) or the shorthand
    /// `owner/repo#12`, which has no host and so takes `defaultHost`. Returns nil for anything
    /// else, including issue URLs.
    public init?(parsing text: String, defaultHost: String = "github.com") {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            guard let host = url.host?.lowercased() else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 4, parts[2] == "pull", let number = Self.number(parts[3]) else { return nil }
            self.init(host: host, repo: "\(parts[0])/\(parts[1])", number: number)
            return
        }
        let halves = text.split(separator: "#", omittingEmptySubsequences: false)
        guard halves.count == 2, let number = Self.number(String(halves[1])) else { return nil }
        let repo = halves[0].split(separator: "/", omittingEmptySubsequences: false)
        guard repo.count == 2, repo.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isWhitespace) }) else { return nil }
        self.init(host: defaultHost, repo: String(halves[0]), number: number)
    }

    private static func number(_ text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy(\.isASCII), let n = Int(text), n > 0 else { return nil }
        return n
    }
}
