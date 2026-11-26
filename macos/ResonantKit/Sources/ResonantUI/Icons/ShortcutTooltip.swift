import AppKit
import SwiftUI

public struct ShortcutTooltip: ViewModifier {
    private let menuItem: NSMenuItem

    public init(menuItem: NSMenuItem) {
        self.menuItem = menuItem
    }

    public func body(content: Content) -> some View {
        content.help(menuItem.title)
    }
}
