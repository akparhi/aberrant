import ResonantCore
import SwiftUI

/// The panel's Changes list: branch, an optional pull request block, then staged and unstaged files.
public struct ChangesListView<PullRequestRow: View>: View {
    private let worktree: GitWorktree
    private let status: GitStatus
    private let selection: ResonantCore.TabContent?
    private let onOpenDiff: ((RepoPath, Bool) -> Void)?
    private let pullRequest: PullRequestRow
    @State private var collapsedTitles: Set<String> = []
    @Environment(\.chromeTheme) private var chrome

    public init(worktree: GitWorktree, status: GitStatus) where PullRequestRow == EmptyView {
        self.worktree = worktree
        self.status = status
        self.selection = nil
        self.onOpenDiff = nil
        self.pullRequest = EmptyView()
    }

    public init(
        worktree: GitWorktree, status: GitStatus, selection: ResonantCore.TabContent? = nil,
        onOpenDiff: @escaping (RepoPath, Bool) -> Void
    ) where PullRequestRow == EmptyView {
        self.init(worktree: worktree, status: status, selection: selection, onOpenDiff: onOpenDiff) { EmptyView() }
    }

    public init(
        worktree: GitWorktree, status: GitStatus, selection: ResonantCore.TabContent? = nil,
        onOpenDiff: @escaping (RepoPath, Bool) -> Void, @ViewBuilder pullRequest: () -> PullRequestRow
    ) {
        self.worktree = worktree
        self.status = status
        self.selection = selection
        self.onOpenDiff = onOpenDiff
        self.pullRequest = pullRequest()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                branchRow
                pullRequest
            }
            .padding(.horizontal, 6)
            .padding(.top, 8)
            .padding(.bottom, 9)
            Rectangle()
                .fill(chrome.border.swiftUIColor)
                .frame(height: 1)
                .accessibilityHidden(true)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section("Staged", changes: status.staged, staged: true)
                    section("Unstaged", changes: status.unstaged, staged: false)
                }
                .padding(6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private var branchRow: some View {
        let branch = worktree.branch ?? "Detached HEAD"
        return HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11))
                .frame(width: 13, height: 13)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
            Text(branch)
                .textStyle(.monoSecondary)
                .truncationMode(.middle)
            if let base = worktree.baseBranch {
                Text("→ \(base)")
                    .textStyle(.detail)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .truncationMode(.middle)
            }
        }
        .lineLimit(1)
        .padding(.leading, 8)
        .frame(height: 19)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(worktree.baseBranch.map { "Branch \(branch), base \($0)" } ?? "Branch \(branch)")
    }

    private func section(_ title: String, changes: [GitChange], staged: Bool) -> some View {
        let isCollapsed = collapsedTitles.contains(title)
        return Section {
            if !isCollapsed {
                ForEach(changes, id: \.path) { change in
                    row(change, staged: staged)
                }
            }
        } header: {
            Button {
                if isCollapsed { collapsedTitles.remove(title) } else { collapsedTitles.insert(title) }
            } label: {
                HStack(spacing: 5) {
                    Caret()
                        .frame(width: 8, height: 4.4)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .frame(width: 12, height: 12)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    Text(title)
                        .textStyle(.groupLabel)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    Text(changes.count, format: .number)
                        .textStyle(.detail)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(changes.count) files")
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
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
                rowLabel(change, isSelected: isSelected)
                    .background(chrome.selection.swiftUIColor.opacity(isSelected ? 1 : 0),
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(staged ? "Opens the staged diff" : "Opens the unstaged diff")
            .help(change.path.rawValue)
        } else {
            rowLabel(change, isSelected: false)
        }
    }

    private func rowLabel(_ change: GitChange, isSelected: Bool) -> some View {
        let path = change.path.rawValue
        let split = path.lastIndex(of: "/")
        let name = split.map { String(path[path.index(after: $0)...]) } ?? path
        let (badge, kind, color) = statusLabel(change.kind)
        return HStack(spacing: 0) {
            Text(badge)
                .textStyle(.monoStatus)
                .foregroundStyle(color.swiftUIColor)
                .frame(width: 14, alignment: .leading)
            Text(name)
                .textStyle(.tab)
                .foregroundStyle(nameColor(change, isSelected: isSelected).swiftUIColor)
                .truncationMode(.middle)
                .layoutPriority(1)
            if let split {
                Text(path[..<split])
                    .textStyle(.secondary)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .truncationMode(.head)
                    .padding(.leading, 6)
            }
            Spacer(minLength: 6)
            lineCounts(change.lineCounts)
                .textStyle(.monoDetail)
                .fixedSize()
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(path), \(kind)")
        .accessibilityValue(change.lineCounts.map { "\($0.additions) additions, \($0.deletions) deletions" } ?? "Binary")
    }

    private func nameColor(_ change: GitChange, isSelected: Bool) -> ThemeColor {
        if change.kind == .deleted { return chrome.faintForeground }
        return isSelected ? chrome.strongForeground : chrome.foreground
    }

    /// Nil counts mean git could not count lines, which is almost always a binary file.
    @ViewBuilder
    private func lineCounts(_ counts: GitLineCounts?) -> some View {
        if let counts {
            HStack(spacing: 7) {
                Text(verbatim: "+\(counts.additions)")
                    .foregroundStyle((counts.additions > 0 ? chrome.success : chrome.faintForeground).swiftUIColor)
                Text(verbatim: "−\(counts.deletions)")
                    .foregroundStyle((counts.deletions > 0 ? chrome.danger : chrome.faintForeground).swiftUIColor)
            }
        } else {
            Text("binary").foregroundStyle(chrome.faintForeground.swiftUIColor)
        }
    }

    private func statusLabel(_ kind: GitChange.Kind) -> (String, String, ThemeColor) {
        switch kind {
        case .added: ("A", "Added", chrome.success)
        case .modified: ("M", "Modified", chrome.attention)
        case .deleted: ("D", "Deleted", chrome.danger)
        case .typeChanged: ("T", "Type changed", chrome.attention)
        case .untracked: ("?", "Untracked", chrome.untracked)
        case .renamed: ("R", "Renamed", chrome.accent)
        case .copied: ("C", "Copied", chrome.accent)
        case .unmerged: ("U", "Unmerged", chrome.danger)
        }
    }
}

/// Phosphor's caret-down-fill as the mock draws it: an 8 x 4.4 pt downward triangle.
private struct Caret: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
