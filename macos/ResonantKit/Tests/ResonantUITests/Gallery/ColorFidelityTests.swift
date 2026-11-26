import AppKit
import ResonantCore
@testable import ResonantUI
import Testing

/// Gallery PNGs feed pixel readers (parity.ts, pngjs) that ignore the ICC tag, so the raw bytes must be sRGB.
@MainActor
struct ColorFidelityTests {
    @Test(arguments: GalleryTheme.allCases)
    func everyTokenRendersAsItsHex(theme: GalleryTheme) throws {
        let scene = try #require(GalleryScene.colorSwatchScenes.first)
        let bitmap = try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: theme)))
        #expect(bitmap.colorSpace == .sRGB)

        let rendered = rawPixelCounts(bitmap)
        let swatchPixels = bitmap.pixelsWide * bitmap.pixelsHigh / 200
        for child in Mirror(reflecting: theme.chrome).children {
            guard let name = child.label, let token = child.value as? ThemeColor else { continue }
            let hex = UInt32(token.red) << 16 | UInt32(token.green) << 8 | UInt32(token.blue)
            #expect(rendered[hex, default: 0] > swatchPixels,
                    "\(name) #\(String(format: "%06X", hex)) is not in the PNG bytes")
        }
    }

    private func rawPixelCounts(_ bitmap: NSBitmapImageRep) -> [UInt32: Int] {
        var counts: [UInt32: Int] = [:]
        var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                bitmap.getPixel(&pixel, atX: x, y: y)
                counts[UInt32(pixel[0]) << 16 | UInt32(pixel[1]) << 8 | UInt32(pixel[2]), default: 0] += 1
            }
        }
        return counts
    }
}

extension NSBitmapImageRep {
    /// The pixel's bytes as sRGB. `colorAt` reads a decoded PNG as Generic RGB whatever its ICC tag says.
    func sRGBColor(x: Int, y: Int) -> NSColor {
        var pixel = [Int](repeating: 255, count: max(4, samplesPerPixel))
        getPixel(&pixel, atX: x, y: y)
        return NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255,
                       alpha: CGFloat(pixel[3]) / 255)
    }
}
