import ResonantCore
import SwiftUI

public enum DiffLayout: Sendable {
    case unified, split
}

public struct DiffTabView: View {
    private let diff: GitDiff
    @State private var layout: DiffLayout
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff, layout: DiffLayout = .unified) {
        self.diff = diff
        _layout = State(initialValue: layout)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let path = diff.newPath ?? diff.oldPath {
                    Label(path.rawValue, systemImage: "doc.fill")
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    layoutButton("Unified", .unified)
                    layoutButton("Split", .split)
                }
                .fixedSize()
                .padding(2)
                .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Diff layout")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(chrome.surface.swiftUIColor)

            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)

            Group {
                switch layout {
                case .unified: DiffTextView(diff: diff)
                case .split: SplitDiffView(diff: diff)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }

    private func layoutButton(_ title: LocalizedStringKey, _ option: DiffLayout) -> some View {
        let selected = layout == option
        return Button {
            layout = option
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle((selected ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 3).fill(chrome.selection.swiftUIColor)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
