import MarkdownUI
import SwiftUI

public struct MarkdownView: View {
    private let markdown: String

    public init(markdown: String) {
        self.markdown = markdown
    }

    public var body: some View {
        Markdown(markdown)
            .markdownBlockStyle(\.codeBlock) { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: false)
                        .markdownTextStyle { FontFamilyVariant(.monospaced) }
                        .padding(10)
                }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .markdownMargin(bottom: .em(1))
            }
            .markdownTableBorderStyle(.init(color: Color.primary.opacity(0.16)))
            .markdownImageProvider(ImagePlaceholder())
            .markdownInlineImageProvider(ImagePlaceholder())
    }
}

private struct ImagePlaceholder: ImageProvider, InlineImageProvider {
    func makeImage(url _: URL?) -> some View {
        Label("Image not loaded", systemImage: "photo.fill")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    func image(with _: URL, label _: String) async throws -> Image {
        Image(systemName: "photo.fill")
    }
}
