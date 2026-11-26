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
                PRNumberLabel(state: request.summary.state, number: request.summary.ref.number)
                stateBadge
                Spacer(minLength: 4)
                action("Open on GitHub", symbol: "arrow.up.right.square.fill", perform: onOpenOnGitHub)
                if let onPopOut {
                    action("Pop out to a tab", symbol: "arrow.up.left.and.arrow.down.right", perform: onPopOut)
                }
            }
            .frame(height: 24)
            Text(verbatim: request.summary.title)
                .textStyle(.prTitle)
                .contentShape(Rectangle())
                .foregroundStyle(chrome.strongForeground.swiftUIColor)
                .lineLimit(2)
                .help(request.summary.title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            branches
            changes
        }
        .textStyle(.detail)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stateTint: ThemeColor {
        switch request.summary.state {
        case .open: chrome.success
        case .draft: chrome.mutedForeground
        case .merged: chrome.merged
        case .closed: chrome.danger
        }
    }

    private var stateBadge: some View {
        Text(request.summary.state.rawValue.capitalized)
            .textStyle(.countBadge)
            .foregroundStyle(stateTint.swiftUIColor)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(stateTint.swiftUIColor.opacity(PRStateTint.washOpacity), in: .rect(cornerRadius: 4))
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
        .textStyle(.monoDetail)
        .lineLimit(1)
        .frame(height: 15)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(head) into \(base)")
        .help("\(head) → \(base)")
    }

    private var changes: some View {
        let size = request.changes
        return HStack(spacing: 6) {
            if let author = request.summary.author {
                Circle()
                    .fill(chrome.avatarPlaceholder.swiftUIColor)
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                Text(verbatim: author)
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .accessibilityHidden(true)
            }
            Text("+\(size.additions)")
                .textStyle(.monoDetail)
                .foregroundStyle(chrome.success.swiftUIColor)
                .accessibilityLabel("\(size.additions) lines added")
            Text("−\(size.deletions)")
                .textStyle(.monoDetail)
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

enum PRStateTint {
    /// The mock's state washes, such as `#a8c2661f`: a state colour at alpha 0x1F.
    static let washOpacity = 31.0 / 255
}
