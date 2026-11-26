import ResonantCore
import SwiftUI

public struct ChangesListView: View {
    private let worktree: GitWorktree
    private let status: GitStatus
    private let selection: ResonantCore.TabContent?
    private let onOpenDiff: ((RepoPath, Bool) -> Void)?
    @Environment(\.chromeTheme) private var chrome

    public init(worktree: GitWorktree, status: GitStatus) {
        self.worktree = worktree
        self.status = status
        self.selection = nil
        self.onOpenDiff = nil
    }

    public init(
        worktree: GitWorktree, status: GitStatus, selection: ResonantCore.TabContent? = nil,
        onOpenDiff: @escaping (RepoPath, Bool) -> Void
    ) {
        self.worktree = worktree
        self.status = status
        self.selection = selection
        self.onOpenDiff = onOpenDiff
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            branchHeader
            Rectangle()
                .fill(chrome.border.swiftUIColor)
                .frame(height: 1)
                .accessibilityHidden(true)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section("Staged", changes: status.staged, staged: true)
                    section("Unstaged", changes: status.unstaged, staged: false)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private var branchHeader: some View {
        let branch = worktree.branch ?? "Detached HEAD"
        return HStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .accessibilityHidden(true)
            Text(branch).truncationMode(.middle)
            if let base = worktree.baseBranch {
                Text("→").accessibilityHidden(true)
                Text(base).truncationMode(.middle)
            }
        }
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(worktree.baseBranch.map { "Branch \(branch), base \($0)" } ?? "Branch \(branch)")
    }

    private func section(_ title: String, changes: [GitChange], staged: Bool) -> some View {
        Section {
            ForEach(changes, id: \.path) { change in
                row(change, staged: staged)
            }
        } header: {
            HStack(spacing: 6) {
                Text(title).fontWeight(.medium)
                Text(changes.count, format: .number).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.horizontal, 6)
            .frame(minHeight: 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(changes.count) files")
            .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func row(_ change: GitChange, staged: Bool) -> some View {
        if let onOpenDiff {
            let isSelected = selection == .diff(change.path, staged: staged)
            Button {
                onOpenDiff(change.path, staged)
            } label: {
                rowLabel(change)
                    .background(chrome.selection.swiftUIColor.opacity(isSelected ? 1 : 0),
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(staged ? "Opens the staged diff" : "Opens the unstaged diff")
            .help(change.path.rawValue)
        } else {
            rowLabel(change)
        }
    }

    private func rowLabel(_ change: GitChange) -> some View {
        let path = change.path.rawValue
        let split = path.lastIndex(of: "/")
        let name = split.map { String(path[path.index(after: $0)...]) } ?? path
        let (badge, kind, color) = statusLabel(change.kind)
        return HStack(spacing: 6) {
            Text(badge)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(color.swiftUIColor)
                .frame(width: 12)
            Text(name).truncationMode(.middle).layoutPriority(1)
            if let split {
                Text(path[..<split])
                    .font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            if let counts = change.lineCounts {
                HStack(spacing: 5) {
                    Text("+\(counts.additions)").foregroundStyle(chrome.success.swiftUIColor)
                    Text("−\(counts.deletions)").foregroundStyle(chrome.danger.swiftUIColor)
                }
                .font(.system(.caption, design: .monospaced))
                .fixedSize()
            }
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(path), \(kind)")
        .accessibilityValue(change.lineCounts.map { "\($0.additions) additions, \($0.deletions) deletions" } ?? "")
    }

    private func statusLabel(_ kind: GitChange.Kind) -> (String, String, ThemeColor) {
        switch kind {
        case .added: ("A", "Added", chrome.success)
        case .modified: ("M", "Modified", chrome.attention)
        case .deleted: ("D", "Deleted", chrome.danger)
        case .typeChanged: ("T", "Type changed", chrome.attention)
        case .untracked: ("?", "Untracked", chrome.accent)
        case .renamed: ("R", "Renamed", chrome.accent)
        case .copied: ("C", "Copied", chrome.accent)
        case .unmerged: ("U", "Unmerged", chrome.danger)
        }
    }
}
