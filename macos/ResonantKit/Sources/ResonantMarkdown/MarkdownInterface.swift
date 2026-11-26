import SwiftUI

public struct MarkdownView: View {
    private let markdown: String

    public init(markdown: String) {
        self.markdown = markdown
    }

    public var body: some View {
        Text(verbatim: markdown)
    }
}
