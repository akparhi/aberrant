import AppKit
import AberrantCore
import AberrantMarkdown
import SwiftUI
import Testing

@MainActor
struct MarkdownTests {
    @Test func standaloneImageShowsPlaceholderRegardlessOfSource() throws {
        let remote = try render("![Screenshot](https://example.invalid/screenshot.png)")
        let relative = try render("![Screenshot](./screenshot.png)")
        let empty = try render("")

        #expect(remote == relative, "The image URL should not appear in the rendered document")
        #expect(remote != empty, "A standalone image should leave a visible placeholder")
    }

    /// MarkdownUI rounds font sizes to whole points; the mocks set body text at 14.5 and code at 13.5.
    @Test(arguments: [
        ("A paragraph long enough that half a point shows in its width", "Inter-Regular", 14.5),
        ("**Strong text long enough that half a point shows in its width**", "Inter-SemiBold", 14.5),
        ("`inline code long enough that half a point shows`", "JetBrainsMono-Regular", 13.5),
    ])
    func textKeepsFractionalSize(markdown: String, font: String, size: CGFloat) {
        let text = markdown.trimmingCharacters(in: CharacterSet(charactersIn: "-*` "))
        let rendered = width(of: MarkdownView(markdown: markdown, chrome: .oldestHouse))
        let exact = width(of: Text(text).font(.custom(font, fixedSize: size)))
        let rounded = width(of: Text(text).font(.custom(font, fixedSize: size.rounded())))

        #expect(abs(rendered - exact) < abs(rendered - rounded), "rendered \(rendered), \(size) pt \(exact), rounded \(rounded)")
    }

    private func width(of view: some View) -> CGFloat {
        NSHostingView(rootView: view.fixedSize()).fittingSize.width
    }

    private func render(_ markdown: String) throws -> Data {
        let renderer = ImageRenderer(content: MarkdownView(markdown: markdown, chrome: .oldestHouse).frame(width: 480, height: 120))
        let image = try #require(renderer.cgImage)
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }
}
