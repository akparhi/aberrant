import AppKit
import ResonantCore
import ResonantUI
import Testing

@MainActor
struct DiffUnifiedTests {
    @Test(arguments: GalleryTheme.allCases)
    func drawsDistinctAdditionAndDeletionBands(theme: GalleryTheme) throws {
        let diff = try UnifiedDiffParser.parseFragment("""
            @@ -40,2 +90,2 @@
             context
            -before
            +after
            """, oldPath: nil, newPath: nil)
        let scene = GalleryScene("change-bands", size: CGSize(width: 320, height: 120)) { _ in
            DiffTextView(diff: diff)
        }
        let bitmap = try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: theme)))
        let column = bitmap.pixelsWide * 3 / 4
        let background = try #require(bitmap.colorAt(x: column, y: bitmap.pixelsHigh - 1)?.usingColorSpace(.sRGB))
        let colors = (0..<bitmap.pixelsHigh).compactMap { bitmap.colorAt(x: column, y: $0)?.usingColorSpace(.sRGB) }
        #expect(colors.contains { color in
            let red = color.redComponent - background.redComponent
            let green = color.greenComponent - background.greenComponent
            return red > green + 0.03
        }, "Removal tint extends through the blank end of the line")
        #expect(colors.contains { color in
            let green = color.greenComponent - background.greenComponent
            let blue = color.blueComponent - background.blueComponent
            return green > blue + 0.03
        }, "Addition tint extends through the blank end of the line")
    }
}
