import ResonantCore
import SwiftUI

public enum DiffLayout: Sendable {
    case unified, split
}

public struct DiffTabView: View {
    private let diff: GitDiff
    private let layout: DiffLayout
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff, layout: DiffLayout = .unified) {
        self.diff = diff
        self.layout = layout
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let path = diff.newPath ?? diff.oldPath {
                    Text(path.rawValue).font(.callout.weight(.semibold))
                }
                Spacer()
                Text(layout == .unified ? "Unified" : "Split").font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            switch layout {
            case .unified: DiffTextView(diff: diff)
            case .split: SplitDiffView(diff: diff)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }
}
