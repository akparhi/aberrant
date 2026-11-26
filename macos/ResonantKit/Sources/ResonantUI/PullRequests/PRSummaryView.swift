import ResonantMarkdown
import SwiftUI

public struct PRSummaryView: View {
    private let markdown: String

    public init(
        markdown: String
    ) {
        self.markdown = markdown
    }

    public var body: some View {
        ResonantMarkdown.MarkdownView(markdown: markdown)
    }
}
