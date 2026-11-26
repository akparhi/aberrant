import ResonantCore
import SwiftUI

public struct ProjectRowView: View {
    public struct Details {
        let tabCount: Int
        let status: AgentStatus
        let icon: Image?
        let pullRequests: [PullRequest]

        public init(tabCount: Int, status: AgentStatus = .idle, icon: Image? = nil, pullRequests: [PullRequest] = []) {
            self.tabCount = tabCount
            self.status = status
            self.icon = icon
            self.pullRequests = pullRequests
        }
    }

    private let project: Project
    private let isSelected: Bool
    private let details: Details?
    private let onSelect: () -> Void
    private let onSelectPullRequest: (PullRequestRef) -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(project: Project, isSelected: Bool, onSelect: @escaping () -> Void) {
        self.init(project: project, isSelected: isSelected, details: nil,
                  onSelect: onSelect, onSelectPullRequest: { _ in })
    }

    init(
        project: Project, isSelected: Bool, details: Details?,
        onSelect: @escaping () -> Void, onSelectPullRequest: @escaping (PullRequestRef) -> Void
    ) {
        self.project = project
        self.isSelected = isSelected
        self.details = details
        self.onSelect = onSelect
        self.onSelectPullRequest = onSelectPullRequest
    }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 10) {
                    ProjectIconView(project: project, image: details?.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(chrome.foreground.swiftUIColor)
                            .lineLimit(1)
                        if let details {
                            HStack(spacing: 5) {
                                StatusIndicatorView(status: details.tabCount == 0 ? .idle : details.status)
                                    .accessibilityHidden(true)
                                Text(activityLabel(for: details))
                                    .font(.system(size: 11))
                                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(project.name)
            .accessibilityValue(details.map(activityLabel(for:)) ?? "")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(project.name)

            if let details, details.tabCount > 0, !details.pullRequests.isEmpty {
                PRChipView(requests: details.pullRequests, onSelect: onSelectPullRequest)
                    .font(.system(size: 11))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .padding(.trailing, 8)
            }
        }
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 7).fill(chrome.selection.swiftUIColor)
            }
        }
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(chrome.accent.swiftUIColor)
                    .frame(width: 3)
                    .padding(.vertical, 9)
                    .padding(.leading, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func activityLabel(for details: Details) -> String {
        guard details.tabCount > 0 else { return "No tabs" }
        let activity = switch details.status {
        case .idle: "Idle"
        case .working: "Working"
        case .needsInput: "Needs input"
        }
        let count = details.tabCount == 1 ? "1 tab" : "\(details.tabCount) tabs"
        return "\(activity) · \(count)"
    }
}
