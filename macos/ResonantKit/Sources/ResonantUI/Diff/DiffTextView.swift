import ResonantCore
import SwiftUI

public struct DiffTextView: View {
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
            VStack(alignment: .leading, spacing: 2) {
                let lines = hunks.flatMap(\.lines)
                ForEach(lines.indices, id: \.self) { index in
                    let line = lines[index]
                    switch line.kind {
                    case .context: Text("  \(line.text)").foregroundStyle(chrome.foreground.swiftUIColor)
                    case .addition: Text("+ \(line.text)").foregroundStyle(chrome.success.swiftUIColor)
                    case .deletion: Text("− \(line.text)").foregroundStyle(chrome.danger.swiftUIColor)
                    }
                }
            }
            .font(.system(.caption, design: .monospaced))
        }
    }
}
