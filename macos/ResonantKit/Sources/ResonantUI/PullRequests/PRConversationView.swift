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
        VStack(alignment: .leading, spacing: 6) {
            PRSectionHeading(title: "Conversation", count: comments.count)
            if comments.isEmpty {
                Text("No comments yet.")
                    .textStyle(.body)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
            }
            ForEach(comments) { comment in
                commentRow(comment)
            }
            composer
                .padding(.top, 23)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $draft.text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .foregroundStyle(chrome.foreground.swiftUIColor)
                .accessibilityLabel("Comment")
                .background(alignment: .topLeading) {
                    if draft.text.isEmpty {
                        Text("Leave a comment")
                            .foregroundStyle(chrome.faintForeground.swiftUIColor)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            HStack {
                Spacer(minLength: 0)
                Button { draft.submit(to: onSubmit) } label: {
                    Text("Comment")
                        .textStyle(.detailMedium)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .textStyle(.body)
        .padding(10)
        .background(chrome.background.swiftUIColor, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chrome.border.swiftUIColor))
    }

    private func commentRow(_ comment: PullRequestComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                // yagni: closest token to the mock avatar #c08ae0 until MP-01 adds avatarPlaceholder or avatars load.
                .fill(chrome.untracked.swiftUIColor)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Group {
                        if let author = comment.author {
                            Text(verbatim: author)
                        } else {
                            Text("Unknown author")
                        }
                    }
                    .textStyle(.groupLabel)
                    .foregroundStyle(chrome.strongForeground.swiftUIColor)
                    TimelineView(.everyMinute) { _ in
                        Text(verbatim: Self.age(of: comment.createdAt, now: .now))
                    }
                    .textStyle(.caption)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .help(comment.createdAt.formatted(date: .abbreviated, time: .shortened))
                }
                .lineLimit(1)
                MarkdownView(markdown: comment.body, chrome: chrome)
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Gives the accessibility element the full row width instead of its text bounds.
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    static func age(of date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<60: return String(localized: "now")
        case ..<3_600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3_600))h"
        case ..<604_800: return "\(Int(seconds / 86_400))d"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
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
