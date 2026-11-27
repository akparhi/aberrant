import AberrantCore
@testable import AberrantUI
import Testing

struct PrChipTests {
    @Test func noLinkedRequestsHaveNoChip() {
        #expect(PRChipPresentation(requests: []) == nil)
    }

    @Test func oneRequestHasNoAggregateCountInItsLabel() throws {
        let chip = try #require(PRChipPresentation(requests: [PullRequestFixtures.large.pullRequest]))
        #expect(chip.description == "Pull request #44, open, checks passing")
    }

    @Test func failingChecksChooseTheDisplayedAndSelectableRequest() throws {
        let chip = try #require(PRChipPresentation(requests: [
            PullRequestFixtures.large.pullRequest,
            PullRequestFixtures.draft.pullRequest,
            PullRequestFixtures.open.pullRequest,
        ]))
        #expect(chip.summary.ref == PullRequestFixtures.open.pullRequest.summary.ref)
        #expect(chip.description == "Pull request #42, open, checks failing, 3 linked pull requests")
    }

    @Test func pendingChecksTakePrecedenceOverPassingChecks() throws {
        let chip = try #require(PRChipPresentation(requests: [
            PullRequestFixtures.large.pullRequest,
            PullRequestFixtures.draft.pullRequest,
        ]))
        #expect(chip.description == "Pull request #43, draft, checks pending, 2 linked pull requests")
    }

    @Test func openRequestTakesPrecedenceOverAMergedRequestWhenChecksPass() throws {
        let chip = try #require(PRChipPresentation(requests: [
            PullRequestFixtures.merged.pullRequest,
            PullRequestFixtures.large.pullRequest,
        ]))
        #expect(chip.summary.ref == PullRequestFixtures.large.pullRequest.summary.ref)
    }
}
