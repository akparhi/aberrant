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
            PRSectionHeading(title: "Description")

            if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No description provided.")
                    .foregroundStyle(chrome.prViewerFaint.swiftUIColor)
            } else {
                ResonantMarkdown.MarkdownView(markdown: markdown)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
        }
        .font(.system(size: 12))
        .lineSpacing(2.5)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
