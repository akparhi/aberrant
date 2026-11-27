import AberrantCore
@testable import AberrantUI
import Testing

struct PrConversationTests {
    @Test func submittingTwicePostsTheDraftOnce() async throws {
        let fixture = PullRequestFixtures.open
        let ref = fixture.pullRequest.summary.ref
        let service = FakePullRequestService(fixtures: [fixture])
        let markdown = "    indented code\n\nThanks!"
        var draft = PRCommentDraft(text: markdown)
        var posts: [Task<PullRequestComment, Error>] = []
        let post: (String) -> Void = { body in
            posts.append(Task { try await service.comment(on: ref, body: body) })
        }

        draft.submit(to: post)
        draft.submit(to: post)
        for task in posts {
            _ = try await task.value
        }

        let comments = try await service.conversation(for: ref)
        #expect(comments.count == fixture.comments.count + 1)
        #expect(comments.last?.body == markdown)
        #expect(draft.text.isEmpty)
    }

    @Test func whitespaceCannotBePosted() {
        var draft = PRCommentDraft(text: " \n\t ")
        #expect(!draft.canSubmit)
        draft.submit { _ in Issue.record("Blank draft reached the submit handler") }
    }
}
