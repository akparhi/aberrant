import Foundation
import Testing
@testable import ResonantUI

struct PrLinkSheetTests {
    @Test(arguments: ["", " \n "])
    func blankInputHasNoErrorAndCannotLink(text: String) {
        let input = LinkPullRequestSheet.Input(text)
        #expect(input == .empty)
        #expect(input.link == nil)
    }

    @Test(arguments: ["https://github.com/example/terminal-lab/issues/42", "example/terminal-lab#42"])
    func nonPRURLsShowAnErrorAndCannotLink(text: String) {
        let input = LinkPullRequestSheet.Input(text)
        #expect(input == .invalid)
        #expect(input.link == nil)
    }

    @Test func pastedPRURLPreservesItsDestination() throws {
        let url = try #require(URL(string: "https://git.example.com/tools/terminal/pull/42/files#diff-abc"))
        let input = LinkPullRequestSheet.Input("  \(url.absoluteString)\n")
        #expect(input.link == url)
    }
}
