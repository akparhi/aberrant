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
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                ProjectIconView(project: project, image: details?.icon)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name)
                        .textStyle(isSelected ? .projectNameSelected : .projectName)
                        .foregroundStyle(nameInk.swiftUIColor)
                        .lineLimit(1)
                        .frame(height: 16)
                    if let details {
                        HStack(spacing: 0) {
                            activity(details)
                            Spacer(minLength: 4)
                            // Reserves the chip's width so the activity truncates before it; the live chip is an overlay.
                            pullRequestChip(details).hidden()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(project.name)
        .accessibilityValue(details.map(activityLabel(for:)) ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(project.name)
        .overlay(alignment: .bottomTrailing) {
            if let details {
                pullRequestChip(details)
                    .padding(.trailing, 6)
                    .padding(.bottom, 6.5)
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

    /// lL43O brightens a project that waits on the user, as the tab strip brightens a needs-input tab.
    private var nameInk: ThemeColor {
        let needsInput = details.map { $0.tabCount > 0 && $0.status == .needsInput } ?? false
        return isSelected || needsInput ? chrome.strongForeground : chrome.foreground
    }

    private func activity(_ details: Details) -> some View {
        HStack(spacing: 5) {
            StatusIndicatorView(status: details.tabCount == 0 ? .idle : details.status, size: 12)
                .accessibilityHidden(true)
            if details.tabCount == 0 {
                Text("No tabs")
            } else {
                Text(statusLabel(details.status)).layoutPriority(1)
                    .foregroundStyle(statusInk(details.status).swiftUIColor)
                Text("·").foregroundStyle(chrome.faintForeground.swiftUIColor)
                Text(details.tabCount == 1 ? "1 tab" : "\(details.tabCount) tabs")
            }
        }
        .textStyle(.secondary)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .lineLimit(1)
        .frame(height: 14)
    }

    @ViewBuilder private func pullRequestChip(_ details: Details) -> some View {
        if details.tabCount > 0, !details.pullRequests.isEmpty {
            PRChipView(requests: details.pullRequests, onSelect: onSelectPullRequest)
                .frame(height: 16)
        }
    }

    private func statusInk(_ status: AgentStatus) -> ThemeColor {
        switch status {
        case .idle: chrome.mutedForeground
        case .working: chrome.accent
        case .needsInput: chrome.attention
        }
    }

    private func activityLabel(for details: Details) -> String {
        guard details.tabCount > 0 else { return "No tabs" }
        let count = details.tabCount == 1 ? "1 tab" : "\(details.tabCount) tabs"
        return "\(statusLabel(details.status)) · \(count)"
    }

    private func statusLabel(_ status: AgentStatus) -> String {
        switch status {
        case .idle: "Idle"
        case .working: "Working"
        case .needsInput: "Needs input"
        }
    }
}
