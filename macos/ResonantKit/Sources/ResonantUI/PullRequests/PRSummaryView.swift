import ResonantCore
import ResonantMarkdown
import SwiftUI

public struct PRSummaryView: View {
    @Environment(\.chromeTheme) private var chrome
    private let markdown: String

    public init(
        markdown: String
    ) {
        self.markdown = markdown
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Description")
                .font(.caption.weight(.medium))
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .accessibilityAddTraits(.isHeader)

            if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No description provided.")
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            } else {
                ResonantMarkdown.MarkdownView(markdown: markdown)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
