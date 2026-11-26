import ResonantCore
import SwiftUI

struct FileTreeRow: View {
    let entry: FileTreeView.Entry
    let depth: Int
    let searching: Bool
    let isExpanded: Bool
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 6) {
            if !searching {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 7))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)
                    .opacity(entry.kind == .directory ? 1 : 0)
                    .accessibilityHidden(true)
            }
            Image(systemName: icon)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                    .truncationMode(.middle)
                if searching, let slash = entry.path.rawValue.lastIndex(of: "/") {
                    Text(verbatim: String(entry.path.rawValue[..<slash]))
                        .font(.caption2)
                        .truncationMode(.head)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if let staged = entry.staged { badge(staged, side: "Staged") }
            if let unstaged = entry.unstaged { badge(unstaged, side: "Unstaged") }
        }
        .font(.caption)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.leading, CGFloat(depth) * 14 + 6)
        .padding(.trailing, 7)
        .padding(.vertical, 3)
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch entry.kind {
        case .directory: "folder.fill"
        case .file, .symbolicLink: SymbolAllowlist.file
        }
    }

    private func badge(_ kind: GitChange.Kind, side: String) -> some View {
        let badge = FileStatusBadge(kind)
        return Text(verbatim: badge.letter)
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(chrome[keyPath: badge.color].swiftUIColor)
            .frame(width: 13)
            .accessibilityLabel("\(side): \(badge.label)")
            .help("\(side): \(badge.label)")
    }
}

struct FileStatusBadge {
    let letter: String
    let label: String
    let color: KeyPath<ChromeTheme, ThemeColor>

    init(_ kind: GitChange.Kind) {
        (letter, label, color) = switch kind {
        case .added: ("A", "Added", \.success)
        case .modified: ("M", "Modified", \.attention)
        case .deleted: ("D", "Deleted", \.danger)
        case .typeChanged: ("T", "Type changed", \.attention)
        case .untracked: ("?", "Untracked", \.success)
        case .renamed: ("R", "Renamed", \.accent)
        case .copied: ("C", "Copied", \.accent)
        case .unmerged: ("U", "Unmerged", \.danger)
        }
    }
}
