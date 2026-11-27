import Foundation
import AberrantCore
import AberrantMarkdown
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
                if let verdict = comment.verdict {
                    reviewRow(comment, verdict: verdict)
                    if !comment.body.isEmpty {
                        commentRow(comment)
                    }
                } else {
                    commentRow(comment)
                }
            }
            composer
                .padding(.top, 15)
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
                .fill(chrome.avatarPlaceholder.swiftUIColor)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    author(of: comment)
                    age(of: comment)
                }
                .lineLimit(1)
                MarkdownView(markdown: comment.body, chrome: chrome, paragraphLine: TextStyle.comment.lineBox)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Gives the accessibility element the full row width instead of its text bounds.
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    /// The mock's "mara Approved" row: verdict tint at the state badge's wash, then name, verdict word and age.
    private func reviewRow(_ review: PullRequestComment, verdict: PullRequestComment.Verdict) -> some View {
        let style = presentation(of: verdict)
        return HStack(spacing: 8) {
            Image(systemName: style.symbol)
                .font(.system(size: 14))
                .frame(width: 14, height: 14)
                .foregroundStyle(style.tint.swiftUIColor)
                .accessibilityHidden(true)
            author(of: review)
            Text(style.label)
                .textStyle(.sectionHeader)
                .foregroundStyle(style.tint.swiftUIColor)
                .lineLimit(1)
            Spacer(minLength: 0)
            age(of: review)
        }
        .padding(.horizontal, 8)
        .frame(height: 29)
        .background(style.tint.swiftUIColor.opacity(PRStateTint.washOpacity), in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }

    private func presentation(of verdict: PullRequestComment.Verdict)
        -> (label: LocalizedStringKey, symbol: String, tint: ThemeColor) {
        switch verdict {
        case .approved: ("Approved", "checkmark.circle.fill", chrome.success)
        case .changesRequested: ("Changes requested", "xmark.circle.fill", chrome.danger)
        case .dismissed: ("Review dismissed", "minus.circle.fill", chrome.faintForeground)
        }
    }

    private func author(of comment: PullRequestComment) -> some View {
        Group {
            if let author = comment.author {
                Text(verbatim: author)
            } else {
                Text("Unknown author")
            }
        }
        .textStyle(.groupLabel)
        .foregroundStyle(chrome.strongForeground.swiftUIColor)
        .lineLimit(1)
    }

    private func age(of comment: PullRequestComment) -> some View {
        TimelineView(.everyMinute) { _ in
            Text(verbatim: Self.age(of: comment.createdAt, now: .now))
        }
        .textStyle(.caption)
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .help(comment.createdAt.formatted(date: .abbreviated, time: .shortened))
        .fixedSize()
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
