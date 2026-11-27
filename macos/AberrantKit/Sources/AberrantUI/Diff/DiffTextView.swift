import AberrantCore
import SwiftUI

public struct DiffTextView: View {
    private let content: Content
    private var numberDigits = 1
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff) {
        switch diff.content {
        case .binary:
            content = .binary
        case .text(let hunks) where hunks.isEmpty:
            content = .empty
        case .text(let hunks):
            content = .text(hunks.flatMap(UnifiedDiffRow.rows(in:)))
            numberDigits = DiffLineView.numberDigits(in: hunks)
        }
    }

    public var body: some View {
        switch content {
        case .binary:
            Text("Binary file").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .empty:
            Text("No text changes").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .text(let rows):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.indices, id: \.self) { index in
                        switch rows[index] {
                        case .hunk(let label):
                            DiffLineView(kind: .hunk, text: label)
                                .accessibilityAddTraits(.isHeader)
                        case let .line(kind, number, text):
                            DiffLineView(kind: kind, number: number, text: text, numberDigits: numberDigits)
                        case .noNewline:
                            DiffLineView(kind: .context, text: "No newline at end of file")
                                .italic()
                        }
                    }
                }
            }
            .background(chrome.background.swiftUIColor)
        }
    }

    private enum Content {
        case binary, empty, text([UnifiedDiffRow])
    }
}

private enum UnifiedDiffRow {
    case hunk(String)
    /// Deletions carry their old line number, everything else its new one.
    case line(DiffLineView.Kind, number: Int, text: String)
    case noNewline

    static func rows(in hunk: GitDiffHunk) -> [Self] {
        let heading = hunk.heading.map { " \($0)" } ?? ""
        var rows: [Self] = [.hunk("@@ +\(hunk.newLines.lowerBound),\(hunk.newLines.count) @@\(heading)")]
        var old = hunk.oldLines.lowerBound
        var new = hunk.newLines.lowerBound
        for line in hunk.lines {
            switch line.kind {
            case .context:
                rows.append(.line(.context, number: new, text: line.text))
                old += 1
                new += 1
            case .deletion:
                rows.append(.line(.deletion, number: old, text: line.text))
                old += 1
            case .addition:
                rows.append(.line(.addition, number: new, text: line.text))
                new += 1
            }
            if !line.hasNewline { rows.append(.noNewline) }
        }
        return rows
    }
}
