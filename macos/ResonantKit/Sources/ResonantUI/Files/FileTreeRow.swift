import ResonantCore
import SwiftUI

/// One 24 pt row of the Files tree, laid out to the s0vi9 "Tree row" component.
struct FileTreeRow: View {
    static let height: CGFloat = 24
    static let indent: CGFloat = 14

    let entry: FileTreeView.Entry
    let depth: Int
    let searching: Bool
    let isExpanded: Bool
    let isSelected: Bool
    @Environment(\.chromeTheme) private var chrome
    @State private var isHovered = false

    var body: some View {
        let status = entry.unstaged ?? entry.staged
        HStack(spacing: 5) {
            Image(systemName: "arrowtriangle.right.fill")
                .resizable()
                .frame(width: 4.5, height: 8)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12, height: 12)
                .opacity(entry.kind == .directory && !searching ? 1 : 0)
                .accessibilityHidden(true)
            Image(systemName: icon)
                .font(.system(size: 11))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            name
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: status.map { FileStatusBadge($0).letter } ?? "")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(status.map { chrome[keyPath: FileStatusBadge($0).color] }.map(\.swiftUIColor) ?? .clear)
                .accessibilityHidden(true)
        }
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .padding(.leading, 6 + CGFloat(depth) * Self.indent)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .background(rowFill.map(\.swiftUIColor) ?? .clear, in: .rect(cornerRadius: 5))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityValue(statusDescription)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(statusDescription)
    }

    private var name: some View {
        let nameColor = if entry.unstaged == .deleted || entry.staged == .deleted {
            chrome.faintForeground
        } else {
            isSelected ? chrome.strongForeground : chrome.foreground
        }
        let folder = searching ? entry.path.rawValue.lastIndex(of: "/").map { String(entry.path.rawValue[..<$0]) } : nil
        return (Text(verbatim: entry.name).foregroundColor(nameColor.swiftUIColor)
            + Text(verbatim: folder.map { "  \($0)" } ?? "").foregroundColor(chrome.mutedForeground.swiftUIColor))
            .font(.system(size: 12.5))
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var rowFill: ThemeColor? {
        if isSelected { return chrome.selection }
        return isHovered ? chrome.hover : nil
    }

    private var icon: String {
        switch entry.kind {
        case .directory: return "folder.fill"
        case .file, .symbolicLink:
            let ext = entry.name.split(separator: ".").last.map { $0.lowercased() } ?? ""
            return ["md", "markdown", "txt", "rst"].contains(ext) ? "doc.text.fill" : SymbolAllowlist.file
        }
    }

    private var statusDescription: String {
        [("Staged", entry.staged), ("Unstaged", entry.unstaged)]
            .compactMap { side, kind in kind.map { "\(side): \(FileStatusBadge($0).label)" } }
            .joined(separator: ", ")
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
        case .untracked: ("?", "Untracked", \.untracked)
        case .renamed: ("R", "Renamed", \.accent)
        case .copied: ("C", "Copied", \.accent)
        case .unmerged: ("U", "Unmerged", \.danger)
        }
    }
}
