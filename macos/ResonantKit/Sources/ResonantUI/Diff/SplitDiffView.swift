import ResonantCore
import SwiftUI

public struct SplitDiffView: View {
    private let diff: GitDiff
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff) {
        self.diff = diff
    }

    public var body: some View {
        switch diff.content {
        case .binary:
            Text("Binary file").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .text(let hunks):
            let lines = hunks.flatMap(\.lines)
            HStack(alignment: .top, spacing: 12) {
                column("Before", lines: lines.filter { $0.kind != .addition })
                column("After", lines: lines.filter { $0.kind != .deletion })
            }
        }
    }

    private func column(_ title: String, lines: [GitDiffLine]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(chrome.mutedForeground.swiftUIColor)
            Text(lines.map(\.text).joined(separator: "\n"))
        }
        .font(.system(.caption, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
