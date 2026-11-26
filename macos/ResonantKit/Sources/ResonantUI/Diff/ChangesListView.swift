import ResonantCore
import SwiftUI

public struct ChangesListView: View {
    private let worktree: GitWorktree
    private let status: GitStatus
    @Environment(\.chromeTheme) private var chrome

    public init(worktree: GitWorktree, status: GitStatus) {
        self.worktree = worktree
        self.status = status
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let branch = worktree.branch {
                Text([branch, worktree.baseBranch].compactMap { $0 }.joined(separator: " → "))
                    .font(.system(.caption, design: .monospaced))
            }
            section("Staged", changes: status.staged)
            section("Unstaged", changes: status.unstaged)
        }
        .font(.callout)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(10)
    }

    private func section(_ title: String, changes: [GitChange]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) \(changes.count)").foregroundStyle(chrome.mutedForeground.swiftUIColor)
            ForEach(changes, id: \.path) { change in
                HStack {
                    Text(change.path.rawValue)
                    Spacer(minLength: 4)
                    if let counts = change.lineCounts {
                        Text("+\(counts.additions)").foregroundStyle(chrome.success.swiftUIColor)
                        Text("−\(counts.deletions)").foregroundStyle(chrome.danger.swiftUIColor)
                    }
                }
            }
        }
    }
}
