import AppKit
import ResonantCore
import ResonantUI
import SwiftUI
import Testing

@MainActor
struct PanelLayoutTests {
    @Test(arguments: [0.35, 0.60, 0.75])
    func expandedAreasHonorTheSplit(split: Double) throws {
        let rows = try render(PanelState(isOpen: true, split: split, width: 180))
        let upper = Double(rows.filter { $0 == .upper }.count)
        let lower = Double(rows.filter { $0 == .lower }.count)
        #expect(upper + lower > 0)
        #expect(abs(upper / (upper + lower) - split) < 0.02)
    }

    @Test(arguments: [PanelArea.upper, .lower])
    func collapsedAreaLeavesTheOtherAreaTheRemainingHeight(area: PanelArea) throws {
        let rows = try render(PanelState(isOpen: true, collapsed: [area], width: 180))
        let other: PanelArea = area == .upper ? .lower : .upper
        let rowFraction = Double(rows.filter { $0 == area }.count) / Double(rows.count)
        let otherFraction = Double(rows.filter { $0 == other }.count) / Double(rows.count)
        let dividerFraction = 7.0 / 240
        #expect(abs(rowFraction - 0.10) < 0.02)
        #expect(abs(otherFraction - (1 - 0.10 - dividerFraction)) < 0.02)
    }

    private func render(_ state: PanelState) throws -> [PanelArea?] {
        let scene = GalleryScene("layout-probe", size: CGSize(width: 180, height: 240)) { _ in
            RightPanelView(
                state: state,
                onSplitChange: { _ in },
                onCollapseChange: { _, _ in },
                upper: { Color.red.frame(height: $0 ? 24 : nil) },
                lower: { Color.blue.frame(height: $0 ? 24 : nil) }
            )
        }
        let png = try GalleryRenderer.png(for: scene, theme: .oldestHouse)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        return (0..<bitmap.pixelsHigh).map { row in
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: row)?.usingColorSpace(.sRGB) else {
                return nil
            }
            if color.redComponent > 0.8 && color.blueComponent < 0.4 { return .upper }
            if color.blueComponent > 0.8 && color.redComponent < 0.4 { return .lower }
            return nil
        }
    }
}
