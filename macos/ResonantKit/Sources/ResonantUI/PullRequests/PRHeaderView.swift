import ResonantCore
import SwiftUI

public struct PRHeaderView: View {
    @Environment(\.chromeTheme) private var chrome
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void
    private let onPopOut: (() -> Void)?

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        onPopOut: (() -> Void)?
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.onPopOut = onPopOut
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                stateChip
                stateBadge
                Spacer(minLength: 4)
                action("Open on GitHub", symbol: "arrow.up.right.square.fill", perform: onOpenOnGitHub)
                if let onPopOut {
                    action("Pop out to a tab", symbol: "arrow.up.left.and.arrow.down.right", perform: onPopOut)
                }
            }
            .frame(height: 24)
            Text(verbatim: request.summary.title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineSpacing(2)
                .padding(.vertical, 1)
                .foregroundStyle(chrome.strongForeground.swiftUIColor)
                .lineLimit(2)
                .help(request.summary.title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            branches
            changes
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var state: (icon: String, tint: ThemeColor) {
        switch request.summary.state {
        case .open: ("git-pull-request", chrome.success)
        case .draft: ("git-pull-request-draft", chrome.mutedForeground)
        case .merged: ("git-merge", chrome.merged)
        case .closed: ("git-pull-request-closed", chrome.danger)
        }
    }

    private var stateChip: some View {
        HStack(spacing: 2) {
            IconLoader.image(named: "PullRequest/\(state.icon)")?
                .resizable()
                .frame(width: 12, height: 12)
                .foregroundStyle(state.tint.swiftUIColor)
                .accessibilityHidden(true)
            Text("#\(request.summary.ref.number.formatted(.number.grouping(.never)))")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.1)
                .monospacedDigit()
                .foregroundStyle(chrome.foreground.swiftUIColor)
        }
    }

    private var stateBadge: some View {
        Text(request.summary.state.rawValue.capitalized)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(state.tint.swiftUIColor)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(state.tint.swiftUIColor.opacity(0.12), in: .rect(cornerRadius: 4))
    }

    private var branches: some View {
        let head = request.summary.headBranch
        let base = request.summary.baseBranch
        return HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10))
                .frame(width: 12, height: 12)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
            Text(verbatim: head)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: "→")
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
            Text(verbatim: base)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .frame(height: 15)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(head) into \(base)")
        .help("\(head) → \(base)")
    }

    private var changes: some View {
        let size = request.changes
        return HStack(spacing: 6) {
            if let author = request.summary.author {
                Circle()
                    // yagni: closest token to the mock avatar #c08ae0 until MP-01 adds avatarPlaceholder or avatars load.
                    .fill(chrome.untracked.swiftUIColor)
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                Text(verbatim: author)
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .accessibilityHidden(true)
            }
            Text("+\(size.additions)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(chrome.success.swiftUIColor)
                .accessibilityLabel("\(size.additions) lines added")
            Text("−\(size.deletions)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(chrome.danger.swiftUIColor)
                .accessibilityLabel("\(size.deletions) lines removed")
            Text(size.fileCount == 1 ? "· 1 file" : "· \(size.fileCount) files")
                .lineLimit(1)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
        }
        .frame(height: 15)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 24, height: 24)
                .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .accessibilityLabel(title)
        .help(title)
    }
}
