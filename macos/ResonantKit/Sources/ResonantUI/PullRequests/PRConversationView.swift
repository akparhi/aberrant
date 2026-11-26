import Foundation
import ResonantCore
import ResonantMarkdown
import SwiftUI

public struct PRConversationView: View {
    @Environment(\.chromeTheme) private var chrome
    @State private var draft = PRCommentDraft()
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
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Conversation")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(comments.count) comments")
                    .font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            .padding(12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if comments.isEmpty {
                        Text("No comments yet.")
                            .font(.callout)
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    }
                    ForEach(comments) { comment in
                        commentRow(comment)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }

            VStack(alignment: .trailing, spacing: 8) {
                TextField("Write a comment…", text: $draft.text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(3...6)
                    .font(.callout)
                    .padding(8)
                    .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))

                Button("Comment") { draft.submit(to: onSubmit) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.canSubmit)
            }
            .padding(12)
            .overlay(alignment: .top) {
                Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
            }
        }
        .tint(chrome.accent.swiftUIColor)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func commentRow(_ comment: PullRequestComment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let author = comment.author {
                    Text(verbatim: author)
                        .fontWeight(.semibold)
                } else {
                    Text("Unknown author")
                }
                Spacer(minLength: 8)
                Text(comment.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            .font(.caption)

            MarkdownView(markdown: comment.body)
                .font(.callout)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }
}

struct PRCommentDraft {
    var text = ""

    var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func submit(to onSubmit: (String) -> Void) {
        guard canSubmit else { return }
        let body = text
        text = ""
        onSubmit(body)
    }
}
