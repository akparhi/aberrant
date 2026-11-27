import AppKit
@testable import AberrantUI
import Testing

@MainActor
struct ActionsTests {
    @Test func galleryTooltips() {
        let help = GalleryScene.actionMenuItems.values.map { ShortcutTooltip(menuItem: $0).text }.sorted()
        for text in help { print("actions tooltip: \(text)") }
        let optionCommand = characters([0x2325, 0x2318])
        let shiftCommand = characters([0x21E7, 0x2318])
        #expect(help == [
            "Cycle theme (\(optionCommand)K)",
            "Launch Claude (\(shiftCommand)C)",
            "Launch Codex (\(shiftCommand)X)",
        ])
    }

    @Test func tooltipFollowsMenuBinding() {
        let item = NSMenuItem(title: "Launch custom", action: nil, keyEquivalent: "")
        let tooltip = ShortcutTooltip(menuItem: item)
        #expect(tooltip.text == "Launch custom")

        item.keyEquivalent = "\u{f702}"
        item.keyEquivalentModifierMask = [.control, .option]
        let controlOption = characters([0x2303, 0x2325])
        #expect(tooltip.text == "Launch custom (\(controlOption)←)")
    }

    private func characters(_ codePoints: [UInt32]) -> String {
        String(String.UnicodeScalarView(codePoints.compactMap(UnicodeScalar.init)))
    }
}
