import AppKit
import ResonantCore
import ResonantMarkdown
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

    private func render(_ markdown: String) throws -> Data {
        let renderer = ImageRenderer(content: MarkdownView(markdown: markdown, chrome: .oldestHouse).frame(width: 480, height: 120))
        let image = try #require(renderer.cgImage)
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }
}
