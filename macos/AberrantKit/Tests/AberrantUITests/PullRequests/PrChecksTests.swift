import Foundation
import AberrantCore
@testable import AberrantUI
import Testing

struct PrChecksTests {
    private static let start = Date(timeIntervalSince1970: 1_798_480_000)

    private static func check(_ state: PullRequestCheck.State, seconds: TimeInterval?) -> PullRequestCheck {
        PullRequestCheck(
            id: "1", name: "swift-test", state: state, url: URL(string: "https://github.com/o/r/actions/runs/9"),
            startedAt: start, completedAt: seconds.map { start + $0 }
        )
    }

    @Test func finishedRunsShowTheirRunTime() {
        #expect(PRChecksView.outcome(of: Self.check(.passed, seconds: 134)) == "2m 14s")
        #expect(PRChecksView.outcome(of: Self.check(.failed, seconds: 62)) == "failed after 1m 02s")
        #expect(PRChecksView.outcome(of: Self.check(.passed, seconds: 9)) == "9s")
        #expect(PRChecksView.outcome(of: Self.check(.passed, seconds: 3_725)) == "1h 02m")
    }

    @Test func checksWithoutBothEndsFallBackToTheStateWord() {
        #expect(PRChecksView.outcome(of: Self.check(.pending, seconds: nil)) == "running")
        #expect(PRChecksView.outcome(of: Self.check(.failed, seconds: nil)) == "failed")
        #expect(PRChecksView.outcome(of: PullRequestCheck(id: "2", name: "ci/legacy", state: .passed)) == "passed")
    }

    @Test func fixPromptNamesTheCheckAndItsLog() {
        let ref = PullRequestRef(host: "github.com", repo: "akparhi/resonant", number: 1287)
        let prompt = Self.check(.failed, seconds: 62).fixPrompt(for: ref)
        #expect(prompt.contains("\"swift-test\""))
        #expect(prompt.contains("akparhi/resonant#1287"))
        #expect(prompt.contains("https://github.com/o/r/actions/runs/9"))
    }
}
