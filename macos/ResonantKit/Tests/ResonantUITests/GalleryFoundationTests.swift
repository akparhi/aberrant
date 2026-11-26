import AppKit
import ResonantUI
import Testing

@MainActor
struct GalleryFoundationTests {
    @Test(arguments: GalleryTheme.allCases)
    func rendersThemedTextAndBothIcons(theme: GalleryTheme) throws {
        let scene = try #require(GalleryRegistry.standard["foundation"])
        let data = try GalleryRenderer.png(for: scene, theme: theme)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide * 206 == bitmap.pixelsHigh * 420)

        let (surface, accent, foreground): (UInt32, UInt32, UInt32) = switch theme {
        case .oldestHouse: (0x171411, 0xE8823F, 0xEAD6BC)
        case .noctis: (0x031B1E, 0x40D4E7, 0xD8EBED)
        }
        #expect(contains(surface, in: CGRect(x: 0, y: 0, width: 0.03, height: 0.03), bitmap: bitmap))
        #expect(contains(accent, in: CGRect(x: 0.03, y: 0.12, width: 0.07, height: 0.14), bitmap: bitmap), "SF Symbol")
        #expect(contains(accent, in: CGRect(x: 0.06, y: 0.37, width: 0.08, height: 0.16), bitmap: bitmap), "packaged SVG")
        #expect(contains(foreground, in: CGRect(x: 0.11, y: 0.12, width: 0.23, height: 0.14), bitmap: bitmap), "theme name")
    }

    private func contains(_ rgb: UInt32, in region: CGRect, bitmap: NSBitmapImageRep) -> Bool {
        let width = Double(bitmap.pixelsWide)
        let height = Double(bitmap.pixelsHigh)
        let red = Double(rgb >> 16) / 255
        let green = Double((rgb >> 8) & 0xFF) / 255
        let blue = Double(rgb & 0xFF) / 255
        for y in Int(region.minY * height)..<Int(region.maxY * height) {
            for x in Int(region.minX * width)..<Int(region.maxX * width) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(color.redComponent - red) < 0.03, abs(color.greenComponent - green) < 0.03,
                   abs(color.blueComponent - blue) < 0.03, color.alphaComponent > 0.95 {
                    return true
                }
            }
        }
        return false
    }
}
