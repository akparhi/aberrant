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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PRStateIcon(state: request.summary.state)
                    .accessibilityHidden(true)
                Text("#\(request.summary.ref.number.formatted(.number.grouping(.never)))")
                    .monospacedDigit()
                Text(request.summary.state.rawValue.capitalized)
                    .fontWeight(.medium)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(stateColor.opacity(0.12), in: .rect(cornerRadius: 4))
                    .foregroundStyle(stateColor)
                Spacer(minLength: 4)
                action("Open on GitHub", symbol: "arrow.up.right.square.fill", perform: onOpenOnGitHub)
                if let onPopOut {
                    action("Pop out to a tab", symbol: "arrow.up.left.and.arrow.down.right", perform: onPopOut)
                }
            }
            Text(verbatim: request.summary.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .help(request.summary.title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            branches
            changes
        }
        .font(.system(size: 11))
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stateColor: Color {
        switch request.summary.state {
        case .open: chrome.success.swiftUIColor
        case .draft: chrome.mutedForeground.swiftUIColor
        case .merged: chrome.merged.swiftUIColor
        case .closed: chrome.danger.swiftUIColor
        }
    }

    private var branches: some View {
        let head = request.summary.headBranch
        let base = request.summary.baseBranch
        return HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
            Text(verbatim: head)
            Spacer(minLength: 2)
            Image(systemName: "arrow.right")
            Text(verbatim: base)
        }
        .fontDesign(.monospaced)
        .lineLimit(1)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(head) into \(base)")
        .help("\(head) → \(base)")
    }

    private var changes: some View {
        let size = request.changes
        return HStack(spacing: 6) {
            if let author = request.summary.author {
                Label {
                    Text(verbatim: author)
                } icon: {
                    Image(systemName: "person.crop.circle.fill")
                }
                .lineLimit(1)
                Text("·").accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                Text("+\(size.additions)")
                    .foregroundStyle(chrome.success.swiftUIColor)
                    .accessibilityLabel("\(size.additions) lines added")
                Text("−\(size.deletions)")
                    .foregroundStyle(chrome.danger.swiftUIColor)
                    .accessibilityLabel("\(size.deletions) lines removed")
            }
            .monospacedDigit()
            Text("·").accessibilityHidden(true)
            Text(size.fileCount == 1 ? "1 file" : "\(size.fileCount) files")
                .lineLimit(1)
        }
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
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
