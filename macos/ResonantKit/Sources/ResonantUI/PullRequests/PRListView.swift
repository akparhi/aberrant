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
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let request {
                    PRNumberLabel(state: request.summary.state, number: link.ref.number)
                    Text(request.summary.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(chrome.strongForeground.swiftUIColor)
                } else {
                    Text(verbatim: "#\(link.ref.number)")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.1)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                }
            }
            .frame(height: 17)

            HStack(spacing: 5) {
                if let request {
                    Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                    Text(request.summary.headBranch)
                        .font(.system(size: 11, design: .monospaced))
                } else {
                    Text("Details unavailable").font(.system(size: 11))
                }
            }
            .frame(height: 15)
            .foregroundStyle(chrome.faintForeground.swiftUIColor)

            HStack(spacing: 0) {
                checks.fixedSize()
                Spacer(minLength: 5)
                sourceBadge
            }
            .frame(height: 16)
        }
        .lineLimit(1)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(chrome.selection.swiftUIColor.opacity(isHovered ? 1 : 0))
        .overlay(alignment: .bottom) {
            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
        }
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
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(chrome.wash.swiftUIColor, in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }

    @ViewBuilder
    private var checks: some View {
        if let request {
            if request.checks.isEmpty {
                Text("No checks").font(.system(size: 11))
            } else {
                let counts = Dictionary(grouping: request.checks, by: \.state).mapValues(\.count)
                let items = [
                    CheckCount(count: counts[.passed], status: "passed", icon: "checkmark.circle.fill", color: chrome.success),
                    CheckCount(count: counts[.failed], status: "failed", icon: "xmark.circle.fill", color: chrome.danger),
                    CheckCount(count: counts[.pending], status: "running", icon: "circle.lefthalf.filled", color: chrome.attention),
                    CheckCount(count: counts[.skipped], status: "skipped", icon: "minus.circle.fill", color: chrome.mutedForeground),
                ].filter { $0.count != nil }
                HStack(spacing: 5) {
                    ForEach(items, id: \.status) { item in
                        Image(systemName: item.icon)
                            .resizable()
                            .frame(width: 10, height: 10)
                            .foregroundStyle(item.color.swiftUIColor)
                            .accessibilityHidden(true)
                        Text(item.status == items.last?.status ? item.label : "\(item.label) ·")
                            .font(.system(size: 11))
                    }
                }
            }
        }
    }
}

private struct CheckCount {
    let count: Int?
    let status: String
    let icon: String
    let color: ThemeColor

    var label: String { "\(count ?? 0) \(status)" }
}
