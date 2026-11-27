import AppKit
import AberrantCore
import AberrantUI
import Testing

@MainActor
struct PrFileDiffTests {
    @Test
    func githubPatchShowsAddedAndRemovedLineBands() throws {
        let scene = GalleryScene("pr-patch", size: CGSize(width: 360, height: 140)) { _ in
            PRFileDiffView(
                file: PullRequestFixtures.open.files[0],
                patch: .text("@@ -7 +7 @@\n-before\n+after")
            )
        }
        let png = try GalleryRenderer.png(for: scene, theme: .noctis)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        let column = bitmap.pixelsWide * 3 / 4
        let background = try #require(bitmap.colorAt(x: column, y: bitmap.pixelsHigh - 1)?.usingColorSpace(.sRGB))
        let colors = (0..<bitmap.pixelsHigh).compactMap {
            bitmap.colorAt(x: column, y: $0)?.usingColorSpace(.sRGB)
        }
        #expect(colors.contains { color in
            color.redComponent - background.redComponent > color.greenComponent - background.greenComponent + 0.03
        }, "Removal line has a red tint relative to the background")
        #expect(colors.contains { color in
            color.greenComponent - background.greenComponent > color.blueComponent - background.blueComponent + 0.03
        }, "Addition line has a green tint relative to the background")
    }
}
