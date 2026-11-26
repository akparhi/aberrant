import ResonantCore
import SwiftUI

public struct ChangesPRHeaderView: View {
    @Environment(\.chromeTheme) private var chrome
    private let request: PullRequest
    private let onSelect: () -> Void
    private let onOpenOnGitHub: () -> Void

    public init(
        request: PullRequest,
        onSelect: @escaping () -> Void,
        onOpenOnGitHub: @escaping () -> Void
    ) {
        self.request = request
        self.onSelect = onSelect
        self.onOpenOnGitHub = onOpenOnGitHub
    }

    public var body: some View {
        let summary = request.summary
        let checks = checksSummary

        HStack(spacing: 8) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        PRStateIcon(state: summary.state)
                            .accessibilityHidden(true)
                        Text("#\(summary.ref.number)")
                            .monospacedDigit()
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .fixedSize()
                        Text(summary.title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                    }
                    Text(checks)
                        .font(.caption)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                }
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pull request \(summary.ref.number), \(summary.title), \(summary.state.rawValue)")
            .accessibilityValue(checks)
            .accessibilityHint("Opens the pull request viewer")
            .help(summary.title)

            Button(action: onOpenOnGitHub) {
                Label("Open on GitHub", systemImage: "arrow.up.right.square")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open pull request \(summary.ref.number) on GitHub")
            .help("Open on GitHub")
        }
        .font(.callout)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(.horizontal, 12)
    }

    private var checksSummary: String {
        let counts = Dictionary(grouping: request.checks, by: \.state).mapValues(\.count)
        let states: [(PullRequestCheck.State, String)] = [
            (.failed, "failed"), (.pending, "pending"), (.passed, "passed"), (.skipped, "skipped"),
        ]
        let parts = states.compactMap { state, label in
            counts[state].map { "\($0) \(label)" }
        }
        return parts.isEmpty ? "No checks" : parts.joined(separator: " · ")
    }
}
