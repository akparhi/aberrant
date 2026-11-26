import ResonantCore
import SwiftUI

/// One 19 pt diff row: a 30 pt line number, a 16 pt sign and the code. The unified and split layouts share it.
struct DiffLineView: View {
    enum Kind {
        case context, addition, deletion, hunk, filler
    }

    static let height: CGFloat = 19

    let kind: Kind
    var number: Int?
    var text = ""
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 0) {
            Text(verbatim: number.map(String.init) ?? "")
                .foregroundStyle(tint ?? chrome.faintForeground.swiftUIColor)
                .opacity(0.8)
                .frame(width: 30, alignment: .trailing)
            Text(verbatim: sign)
                .foregroundStyle(tint ?? .clear)
                .frame(width: 16)
            Text(verbatim: text)
                .foregroundStyle((kind == .hunk ? chrome.faintForeground : chrome.foreground).swiftUIColor)
                .textSelection(.enabled)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .background(fill)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var tint: Color? {
        switch kind {
        case .addition: chrome.success.swiftUIColor
        case .deletion: chrome.danger.swiftUIColor
        case .context, .hunk, .filler: nil
        }
    }

    private var sign: String {
        switch kind {
        case .addition: "+"
        case .deletion: "−"
        case .context, .hunk, .filler: ""
        }
    }

    private var fill: Color {
        switch kind {
        case .addition: chrome.diffAddedBackground.swiftUIColor
        case .deletion: chrome.diffRemovedBackground.swiftUIColor
        case .hunk, .filler: chrome.wash.swiftUIColor
        case .context: .clear
        }
    }

    private var accessibilityLabel: String {
        let line = number.map { "line \($0), " } ?? ""
        return switch kind {
        case .addition: "Addition, \(line)\(text)"
        case .deletion: "Deletion, \(line)\(text)"
        case .context: "\(line)\(text)"
        case .hunk: text
        case .filler: "No line"
        }
    }
}
