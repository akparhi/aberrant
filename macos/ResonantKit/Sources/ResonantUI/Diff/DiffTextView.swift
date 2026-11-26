import ResonantCore
import SwiftUI

public struct DiffTextView: View {
    private let content: Content
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff) {
        switch diff.content {
        case .binary:
            content = .binary
        case .text(let hunks) where hunks.isEmpty:
            content = .empty
        case .text(let hunks):
            content = .text(UnifiedDiff(hunks: hunks))
        }
    }

    public var body: some View {
        switch content {
        case .binary:
            Text("Binary file").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .empty:
            Text("No text changes").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .text(let diff):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diff.rows.indices, id: \.self) { index in
                        switch diff.rows[index] {
                        case .header(let label):
                            band(Text(verbatim: label))
                                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                                .background(chrome.raised.swiftUIColor)
                                .accessibilityAddTraits(.isHeader)
                        case let .line(line, old, new):
                            lineRow(line, old: old, new: new, gutter: diff.gutter)
                        }
                    }
                }
                .font(.system(.caption, design: .monospaced))
            }
            .background(chrome.background.swiftUIColor)
        }
    }

    private enum Content {
        case binary, empty, text(UnifiedDiff)
    }

    private func lineRow(_ line: GitDiffLine, old: Int?, new: Int?, gutter: String) -> some View {
        let tint: Color? = switch line.kind {
        case .context: nil
        case .addition: chrome.success.swiftUIColor
        case .deletion: chrome.danger.swiftUIColor
        }
        let marker = switch line.kind {
        case .context: " "
        case .addition: "+"
        case .deletion: "−"
        }

        return VStack(alignment: .leading, spacing: 0) {
            band(HStack(alignment: .firstTextBaseline, spacing: 8) {
                lineNumber(old, gutter: gutter, label: "Old line")
                lineNumber(new, gutter: gutter, label: "New line")
                Text(verbatim: marker)
                    .foregroundStyle(tint ?? chrome.mutedForeground.swiftUIColor)
                    .accessibilityHidden(tint == nil)
                    .accessibilityLabel(line.kind == .addition ? "Addition" : "Deletion")
                Text(verbatim: line.text)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                    .textSelection(.enabled)
            })
            .background(tint?.opacity(0.12) ?? .clear)
            .accessibilityElement(children: .combine)

            if !line.hasNewline {
                band(Text("No newline at end of file"))
                    .italic()
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
        }
    }

    private func lineNumber(_ number: Int?, gutter: String, label: LocalizedStringKey) -> some View {
        Text(verbatim: gutter)
            .hidden()
            .overlay(alignment: .trailing) {
                if let number {
                    Text(verbatim: String(number))
                        .accessibilityLabel(Text("\(Text(label)) \(number)"))
                }
            }
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private func band<Content: View>(_ content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
    }
}

private struct UnifiedDiff {
    enum Row {
        case header(String)
        case line(GitDiffLine, old: Int?, new: Int?)
    }

    let rows: [Row]
    let gutter: String

    init(hunks: [GitDiffHunk]) {
        var rows: [Row] = []
        var lastNumber = 0
        for hunk in hunks {
            let ranges = "@@ -\(hunk.oldLines.lowerBound),\(hunk.oldLines.count) +\(hunk.newLines.lowerBound),"
                + "\(hunk.newLines.count) @@"
            rows.append(.header(hunk.heading.map { "\(ranges) \($0)" } ?? ranges))
            var old = hunk.oldLines.makeIterator()
            var new = hunk.newLines.makeIterator()
            for line in hunk.lines {
                let oldNumber = line.kind == .addition ? nil : old.next()
                let newNumber = line.kind == .deletion ? nil : new.next()
                lastNumber = max(lastNumber, oldNumber ?? 0, newNumber ?? 0)
                rows.append(.line(line, old: oldNumber, new: newNumber))
            }
        }
        self.rows = rows
        gutter = String(repeating: "0", count: String(lastNumber).count)
    }
}
