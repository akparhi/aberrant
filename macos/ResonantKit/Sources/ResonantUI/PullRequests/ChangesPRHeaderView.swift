import ResonantCore
import SwiftUI

/// The Changes list's pull request block: a row that opens the viewer, then a checks summary with a GitHub link.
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
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 0) {
                    HStack(spacing: 2) {
                        PRStateIcon(state: summary.state, size: 12)
                        Text(verbatim: "#\(summary.ref.number)")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.1)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    Text(summary.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(chrome.strongForeground.swiftUIColor)
                        .lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 6)
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 11))
                        .frame(width: 13, height: 13)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(chrome.hover.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pull request \(summary.ref.number), \(summary.title), \(summary.state.rawValue)")
            .accessibilityHint("Opens the pull request viewer")
            .help(summary.title)

            HStack(spacing: 6) {
                checks
                Spacer(minLength: 6)
                Button(action: onOpenOnGitHub) {
                    HStack(spacing: 4) {
                        Text("Open on GitHub").font(.system(size: 11, weight: .medium))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 12, height: 12)
                    }
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open pull request \(summary.ref.number) on GitHub")
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 17)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
    }

    @ViewBuilder
    private var checks: some View {
        let counts = Dictionary(grouping: request.checks, by: \.state).mapValues(\.count)
        let shown: [PullRequestCheck.State] = [.failed, .passed, .pending, .skipped].filter { counts[$0] != nil }
        if shown.isEmpty {
            Text("No checks").font(.system(size: 11)).foregroundStyle(chrome.mutedForeground.swiftUIColor)
        } else {
            HStack(spacing: 6) {
                ForEach(shown, id: \.self) { state in
                    let glyph = checkGlyph(state)
                    HStack(spacing: 6) {
                        Image(systemName: glyph.symbol)
                            .font(.system(size: 10))
                            .frame(width: 10, height: 10)
                            .foregroundStyle(glyph.tint.swiftUIColor)
                        Text(verbatim: "\(counts[state] ?? 0) \(glyph.label)")
                            .font(.system(size: 11))
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func checkGlyph(_ state: PullRequestCheck.State) -> (label: String, symbol: String, tint: ThemeColor) {
        switch state {
        case .failed: ("failed", "xmark.circle.fill", chrome.danger)
        case .passed: ("passed", "checkmark.circle.fill", chrome.success)
        case .pending: ("running", "circle.lefthalf.filled", chrome.attention)
        case .skipped: ("skipped", "minus.circle.fill", chrome.mutedForeground)
        }
    }
}
