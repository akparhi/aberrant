import AberrantCore
import SwiftUI

public enum DiffLayout: Sendable {
    case unified, split
}

public struct DiffTabView: View {
    private let diff: GitDiff
    private let staged: Bool?
    private let headCommit: String?
    @State private var layout: DiffLayout
    @Environment(\.chromeTheme) private var chrome

    /// `staged` names the side of the index the diff shows; nil leaves it out of the header.
    /// `headCommit` is HEAD's abbreviated SHA, shown beside "HEAD" in the split layout.
    public init(diff: GitDiff, staged: Bool? = nil, headCommit: String? = nil, layout: DiffLayout = .unified) {
        self.diff = diff
        self.staged = staged
        self.headCommit = headCommit
        _layout = State(initialValue: layout)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .overlay(alignment: .bottom) { Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1) }

            Group {
                switch layout {
                case .unified: DiffTextView(diff: diff)
                case .split: SplitDiffView(diff: diff, old: sides.old, new: sides.new)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ChromeIcon(.diff)
                .frame(width: 14, height: 14)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .accessibilityHidden(true)
            if let path = (diff.newPath ?? diff.oldPath)?.rawValue {
                let split = path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex
                HStack(spacing: 8) {
                    if split > path.startIndex {
                        Text(path[..<split])
                            .textStyle(.tab)
                            .foregroundStyle(chrome.faintForeground.swiftUIColor)
                            .truncationMode(.head)
                    }
                    Text(path[split...])
                        .textStyle(.tabActive)
                        .foregroundStyle(chrome.strongForeground.swiftUIColor)
                        .layoutPriority(1)
                }
                .lineLimit(1)
            }
            if case .text(let hunks) = diff.content {
                let lines = hunks.flatMap(\.lines)
                Text(verbatim: "+\(lines.count { $0.kind == .addition })")
                    .foregroundStyle(chrome.success.swiftUIColor)
                    .textStyle(.monoSecondary)
                Text(verbatim: "−\(lines.count { $0.kind == .deletion })")
                    .foregroundStyle(chrome.danger.swiftUIColor)
                    .textStyle(.monoSecondary)
            }
            Text(summary)
                .textStyle(.secondary)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                layoutButton("Unified", .unified)
                layoutButton("Split", .split)
            }
            .fixedSize()
            .padding(2)
            .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Diff layout")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 40)
    }

    private var sides: (old: SplitDiffSide, new: SplitDiffSide) {
        let head = SplitDiffSide("HEAD", detail: headCommit.map { .commit($0) })
        return switch staged {
        case nil: (SplitDiffSide("Before"), SplitDiffSide("After"))
        case false: (head, SplitDiffSide("Working tree", detail: .note("unsaved changes")))
        case true: (head, SplitDiffSide("Staged"))
        }
    }

    private var summary: String {
        let side = staged.map { $0 ? "staged" : "unstaged" }
        let content = switch diff.content {
        case .binary: "binary"
        case .text(let hunks): hunks.count == 1 ? "1 hunk" : "\(hunks.count) hunks"
        }
        return [side, content].compactMap(\.self).joined(separator: " · ")
    }

    private func layoutButton(_ title: LocalizedStringKey, _ option: DiffLayout) -> some View {
        let selected = layout == option
        return Button {
            layout = option
        } label: {
            Text(title)
                .textStyle(selected ? .groupLabel : .secondary)
                .foregroundStyle((selected ? chrome.strongForeground : chrome.mutedForeground).swiftUIColor)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 4).fill(chrome.selection.swiftUIColor)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
