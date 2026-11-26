import ResonantCore
import ResonantMarkdown
import SwiftUI

public struct PRConversationView: View {
    private let comments: [PullRequestComment]
    private let onSubmit: (String) -> Void

    public init(
        comments: [PullRequestComment],
        onSubmit: @escaping (String) -> Void
    ) {
        self.comments = comments
        self.onSubmit = onSubmit
    }

    public var body: some View {
        VStack(alignment: .leading) {
            ForEach(comments) { comment in
                ResonantMarkdown.MarkdownView(markdown: comment.body)
            }
        }
    }
}
