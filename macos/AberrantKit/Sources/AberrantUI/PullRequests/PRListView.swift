import AberrantCore
import SwiftUI

public struct PRListView: View {
    private let links: [PullRequestLink]
    private let requests: [PullRequestRef: PullRequest]
    private let selected: PullRequestRef?
    private let onSelect: (PullRequestRef) -> Void
    private let onLink: () -> Void
    @Environment(\.chromeTheme) private var chrome

    /// `selected` is the pull request whose tab is the active tab in the project; its row keeps the selection fill.
    public init(
        links: [PullRequestLink],
        requests: [PullRequestRef: PullRequest],
        selected: PullRequestRef? = nil,
        onSelect: @escaping (PullRequestRef) -> Void,
        onLink: @escaping () -> Void
    ) {
        self.links = links
        self.requests = requests
        self.selected = selected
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
                        PRListRow(link: link, request: requests[link.ref], isSelected: link.ref == selected)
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
    let isSelected: Bool
    @Environment(\.chromeTheme) private var chrome
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let request {
                    PRNumberLabel(state: request.summary.state, number: link.ref.number)
                    Text(request.summary.title)
                        .textStyle(.tabActive)
                        .foregroundStyle(chrome.strongForeground.swiftUIColor)
                } else {
                    Text(verbatim: "#\(link.ref.number)")
                        .textStyle(.prNumber)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                }
            }
            .frame(height: 20)

            HStack(spacing: 5) {
                Group {
                    if let request {
                        Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 12, height: 12)
                            .accessibilityHidden(true)
                        Text(request.summary.headBranch)
                            .textStyle(.monoDetail)
                            .truncationMode(.tail)
                    } else {
                        Text("Details unavailable").textStyle(.detail)
                    }
                }
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                Spacer(minLength: 0)
                sourceBadge
            }
            .frame(height: 20)

            checks
                .frame(height: 16)
        }
        .lineLimit(1)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(chrome.selection.swiftUIColor.opacity(isSelected || isHovered ? 1 : 0))
        .overlay(alignment: .bottom) {
            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sourceBadge: some View {
        let title = switch link.source {
        case .agent: "Linked by agent"
        case .branch: "From branch"
        case .manual: "Linked manually"
        case .created: "Created in session"
        }
        return Text(title)
            .textStyle(.linkSource)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(chrome.wash.swiftUIColor, in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }

    @ViewBuilder
    private var checks: some View {
        if let request {
            if request.checks.isEmpty {
                Text("No checks").textStyle(.detail)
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
                            .textStyle(.detail)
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
