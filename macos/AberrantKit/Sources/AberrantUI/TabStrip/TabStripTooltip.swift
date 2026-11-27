import AppKit
import AberrantCore

enum TabStripTooltip {
    /// `title`, followed by the shortcut the menu currently binds to `command`, if any.
    static func text(_ title: String, command: AberrantCommand?, menuItems: [AberrantCommand: NSMenuItem]) -> String {
        guard let command, let bound = menuItems[command] else { return title }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: bound.keyEquivalent)
        item.keyEquivalentModifierMask = bound.keyEquivalentModifierMask
        return ShortcutTooltip(menuItem: item).text
    }
}
