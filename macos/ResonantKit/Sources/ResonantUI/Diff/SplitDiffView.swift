import ResonantCore
import SwiftUI

public struct SplitDiffView: View {
    private enum Content {
        case binary
        case text([SplitDiffRow])
    }

    private let content: Content
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff) {
        switch diff.content {
        case .binary: content = .binary
        case .text(let hunks): content = .text(hunks.flatMap(SplitDiffRow.rows(in:)))
        }
    }

    public var body: some View {
        switch content {
        case .binary:
            Text("Binary file").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .text(let rows):
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(rows.indices, id: \.self) { index in
                            row(rows[index])
                        }
                    } header: {
                        columns(label("Before"), label("After"))
                            .font(.caption)
                            .background(chrome.surface.swiftUIColor)
                    }
                }
            }
            .font(.system(.caption, design: .monospaced))
            .background(chrome.background.swiftUIColor)
        }
    }

    @ViewBuilder
    private func row(_ row: SplitDiffRow) -> some View {
        switch row {
        case .hunk(let heading):
            columns(label(heading), label(heading))
                .background(chrome.raised.swiftUIColor)
        case .lines(let before, let after):
            columns(cell(before), cell(after))
        }
    }

    private func columns<Left: View, Right: View>(_ left: Left, _ right: Right) -> some View {
        HStack(spacing: 0) {
            left.frame(minWidth: 0, maxWidth: .infinity)
            Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1)
                .accessibilityHidden(true)
            right.frame(minWidth: 0, maxWidth: .infinity)
        }
        .frame(height: 20)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func cell(_ line: SplitDiffRow.Line?) -> some View {
        let marker: String
        let tint: Color
        switch line?.kind {
        case .addition: (marker, tint) = ("+", chrome.success.swiftUIColor)
        case .deletion: (marker, tint) = ("−", chrome.danger.swiftUIColor)
        default: (marker, tint) = (" ", chrome.mutedForeground.swiftUIColor)
        }
        return HStack(spacing: 5) {
            if let line {
                Text("\(line.number)").frame(minWidth: 37, alignment: .trailing)
                Text(marker)
                Text(verbatim: line.text)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(line.map { $0.kind == .context ? Color.clear : tint.opacity(0.13) }
                    ?? chrome.raised.swiftUIColor)
    }
}

enum SplitDiffRow: Equatable {
    struct Line: Equatable {
        let number: Int
        let kind: GitDiffLine.Kind
        let text: String
    }

    case hunk(String)
    case lines(before: Line?, after: Line?)

    static func rows(in hunk: GitDiffHunk) -> [Self] {
        let old = hunk.oldLines
        let new = hunk.newLines
        let suffix = hunk.heading.map { " \($0)" } ?? ""
        var rows: [Self] = [.hunk("@@ -\(old.lowerBound),\(old.count) +\(new.lowerBound),\(new.count) @@\(suffix)")]
        var oldNumber = old.lowerBound
        var newNumber = new.lowerBound
        var deletions: [Line] = []
        var additions: [Line] = []

        func appendChanges() {
            for index in 0..<max(deletions.count, additions.count) {
                rows.append(.lines(
                    before: index < deletions.count ? deletions[index] : nil,
                    after: index < additions.count ? additions[index] : nil
                ))
            }
            deletions.removeAll(keepingCapacity: true)
            additions.removeAll(keepingCapacity: true)
        }

        for line in hunk.lines {
            switch line.kind {
            case .context:
                appendChanges()
                rows.append(.lines(
                    before: Line(number: oldNumber, kind: .context, text: line.text),
                    after: Line(number: newNumber, kind: .context, text: line.text)
                ))
                oldNumber += 1
                newNumber += 1
            case .deletion:
                deletions.append(Line(number: oldNumber, kind: .deletion, text: line.text))
                oldNumber += 1
            case .addition:
                additions.append(Line(number: newNumber, kind: .addition, text: line.text))
                newNumber += 1
            }
        }
        appendChanges()
        return rows
    }
}
