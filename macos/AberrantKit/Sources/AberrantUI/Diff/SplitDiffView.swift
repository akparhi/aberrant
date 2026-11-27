import AberrantCore
import SwiftUI

/// The caption above one side of a split diff: "HEAD a1f3c09", "Working tree unsaved changes".
public struct SplitDiffSide: Sendable {
    public enum Detail: Sendable {
        /// An abbreviated commit SHA, set in monospace.
        case commit(String)
        case note(String)
    }

    public let title: String
    public let detail: Detail?

    public init(_ title: String, detail: Detail? = nil) {
        self.title = title
        self.detail = detail
    }
}

public struct SplitDiffView: View {
    private enum Content {
        case binary
        case text([SplitDiffRow])
    }

    private let content: Content
    private let old: SplitDiffSide
    private let new: SplitDiffSide
    private var numberDigits = 1
    @Environment(\.chromeTheme) private var chrome

    public init(diff: GitDiff, old: SplitDiffSide, new: SplitDiffSide) {
        switch diff.content {
        case .binary: content = .binary
        case .text(let hunks):
            content = .text(hunks.flatMap(SplitDiffRow.rows(in:)))
            numberDigits = DiffLineView.numberDigits(in: hunks)
        }
        self.old = old
        self.new = new
    }

    public var body: some View {
        switch content {
        case .binary:
            Text("Binary file").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .text(let rows):
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        Color.clear.frame(height: 4)
                        ForEach(rows.indices, id: \.self) { index in
                            row(rows[index])
                        }
                    } header: {
                        columns(header(old), header(new))
                            .frame(height: 26)
                            .overlay(alignment: .bottom) { divider.frame(height: 1) }
                            .background(chrome.background.swiftUIColor)
                    }
                }
            }
            .background(chrome.background.swiftUIColor)
            .overlay {
                HStack(spacing: 0) {
                    Color.clear.overlay(alignment: .trailing) { divider.frame(width: 1) }
                    Color.clear
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(chrome.border.swiftUIColor)
    }

    @ViewBuilder
    private func row(_ row: SplitDiffRow) -> some View {
        switch row {
        case let .hunk(before, after):
            columns(DiffLineView(kind: .hunk, text: before), DiffLineView(kind: .hunk, text: after))
        case let .lines(before, after):
            columns(cell(before), cell(after))
        }
    }

    private func columns<Left: View, Right: View>(_ left: Left, _ right: Right) -> some View {
        HStack(spacing: 0) {
            left.frame(minWidth: 0, maxWidth: .infinity)
            right.frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    private func header(_ side: SplitDiffSide) -> some View {
        HStack(spacing: 6) {
            Text(side.title)
                .textStyle(.detailStrong)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .accessibilityAddTraits(.isHeader)
            switch side.detail {
            case .commit(let sha): Text(verbatim: sha).textStyle(.monoDetail)
            case .note(let note): Text(note).textStyle(.detail)
            case nil: EmptyView()
            }
        }
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .lineLimit(1)
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func cell(_ line: SplitDiffRow.Line?) -> DiffLineView {
        guard let line else { return DiffLineView(kind: .filler) }
        let kind: DiffLineView.Kind = switch line.kind {
        case .context: .context
        case .addition: .addition
        case .deletion: .deletion
        }
        return DiffLineView(kind: kind, number: line.number, text: line.text, numberDigits: numberDigits)
    }
}

enum SplitDiffRow: Equatable {
    struct Line: Equatable {
        let number: Int
        let kind: GitDiffLine.Kind
        let text: String
    }

    case hunk(before: String, after: String)
    case lines(before: Line?, after: Line?)

    static func rows(in hunk: GitDiffHunk) -> [Self] {
        let old = hunk.oldLines
        let new = hunk.newLines
        let suffix = hunk.heading.map { " \($0)" } ?? ""
        var rows: [Self] = [.hunk(
            before: "@@ -\(old.lowerBound),\(old.count) @@\(suffix)", after: "@@ +\(new.lowerBound),\(new.count) @@\(suffix)"
        )]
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
