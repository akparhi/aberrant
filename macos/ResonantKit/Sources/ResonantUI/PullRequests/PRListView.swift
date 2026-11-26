import ResonantCore
import SwiftUI

public struct PRListView: View {
    private let links: [PullRequestLink]
    private let requests: [PullRequestRef: PullRequest]
    private let onSelect: (PullRequestRef) -> Void
    private let onLink: () -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(
        links: [PullRequestLink],
        requests: [PullRequestRef: PullRequest],
        onSelect: @escaping (PullRequestRef) -> Void,
        onLink: @escaping () -> Void
    ) {
        self.links = links
        self.requests = requests
        self.onSelect = onSelect
        self.onLink = onLink
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(links, id: \.ref) { link in
                    Button {
                        onSelect(link.ref)
                    } label: {
                        PRListRow(link: link, request: requests[link.ref])
                    }
                    .buttonStyle(.plain)
                    Rectangle()
                        .fill(chrome.border.swiftUIColor)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                if links.isEmpty {
                    Button("Link pull request…", action: onLink)
                        .buttonStyle(.plain)
                        .foregroundStyle(chrome.accent.swiftUIColor)
                        .padding(12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(chrome.surface.swiftUIColor)
        .contextMenu {
            Button("Link pull request…", action: onLink)
        }
    }
}

private struct PRListRow: View {
    let link: PullRequestLink
    let request: PullRequest?
    @Environment(\.chromeTheme) private var chrome
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let request {
                    PRStateIcon(state: request.summary.state)
                }
                Text("#\(link.ref.number)")
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                if let request {
                    Text(request.summary.title).font(.callout)
                }
            }
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .lineLimit(1)

            if let request {
                Label(request.summary.headBranch, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.caption.monospaced())
                    .lineLimit(1)
            } else {
                Text("Details unavailable").font(.caption)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    checks
                    Spacer(minLength: 0)
                    sourceBadge
                }
                VStack(alignment: .leading, spacing: 5) {
                    checks
                    sourceBadge.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .font(.caption2)
        }
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(chrome.selection.swiftUIColor.opacity(isHovered ? 1 : 0))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
    }

    private var sourceBadge: some View {
        let title = switch link.source {
        case .agent: "Linked by agent"
        case .branch: "From branch"
        case .manual: "Linked manually"
        case .created: "Created in session"
        }
        return Text(title)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }

    @ViewBuilder
    private var checks: some View {
        if let request {
            if request.checks.isEmpty {
                Text("No checks")
            } else {
                let counts = Dictionary(grouping: request.checks, by: \.state).mapValues(\.count)
                HStack(spacing: 6) {
                    checkCount(counts[.passed], "passed", icon: "checkmark.circle.fill", color: chrome.success)
                    checkCount(counts[.failed], "failed", icon: "xmark.circle.fill", color: chrome.danger)
                    checkCount(counts[.pending], "running", icon: "circle.lefthalf.filled", color: chrome.attention)
                    checkCount(counts[.skipped], "skipped", icon: "minus.circle.fill", color: chrome.mutedForeground)
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func checkCount(_ count: Int?, _ status: String, icon: String, color: ThemeColor) -> some View {
        if let count {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .foregroundStyle(color.swiftUIColor)
                    .accessibilityHidden(true)
                Text("\(count) \(status)").monospacedDigit()
            }
        }
    }
}
