import ResonantCore
import Testing

@Suite("PullRequestURL")
struct PullRequestURLTests {
    @Test(arguments: [
        ("https://github.com/example/terminal-lab/pull/42", "github.com", 42),
        ("https://github.com/example/terminal-lab/pull/42/files", "github.com", 42),
        ("https://github.com/example/terminal-lab/pull/42/files#diff-abc?x=1", "github.com", 42),
        ("https://github.com/example/terminal-lab/pull/42?diff=split", "github.com", 42),
        ("  https://git.corp.example.com/example/terminal-lab/pull/7/commits/abc\n", "git.corp.example.com", 7),
        ("https://GitHub.com/example/terminal-lab/pull/9", "github.com", 9),
        ("example/terminal-lab#42", "github.com", 42),
    ])
    func parses(text: String, host: String, number: Int) {
        let ref = PullRequestRef(parsing: text)
        #expect(ref == PullRequestRef(host: host, repo: "example/terminal-lab", number: number))
    }

    @Test func shorthandTakesTheGivenHost() {
        let ref = PullRequestRef(parsing: "example/terminal-lab#3", defaultHost: "git.corp.example.com")
        #expect(ref?.host == "git.corp.example.com")
    }

    @Test(arguments: [
        "https://github.com/example/terminal-lab/issues/42",
        "https://github.com/example/terminal-lab/pull/abc",
        "https://github.com/example/terminal-lab/pull/0",
        "https://github.com/example/terminal-lab/pulls",
        "https://github.com/example/terminal-lab",
        "https://github.com/example/pull/42",
        "example/terminal-lab#",
        "example#42",
        "example/terminal-lab/x#42",
        "#42",
        "not a url",
        "",
    ])
    func rejects(text: String) {
        #expect(PullRequestRef(parsing: text) == nil)
    }
}
