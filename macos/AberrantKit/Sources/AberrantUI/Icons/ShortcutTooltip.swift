import AppKit
import AberrantCore
import SwiftUI

private struct AberrantMenuItemsKey: EnvironmentKey {
    static var defaultValue: [AberrantCommand: NSMenuItem] { [:] }
}

public extension EnvironmentValues {
    var aberrantMenuItems: [AberrantCommand: NSMenuItem] {
        get { self[AberrantMenuItemsKey.self] }
        set { self[AberrantMenuItemsKey.self] = newValue }
    }
}

public struct ShortcutTooltip: ViewModifier {
    private let menuItem: NSMenuItem

    public init(menuItem: NSMenuItem) {
        self.menuItem = menuItem
    }

    public func body(content: Content) -> some View {
        content.help(text)
    }

    var text: String {
        let key = menuItem.keyEquivalent
        guard !key.isEmpty else { return menuItem.title }

        let flags = menuItem.keyEquivalentModifierMask
        let modifiers = (flags.contains(.control) ? "⌃" : "")
            + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "")
            + (flags.contains(.command) ? "⌘" : "")
        return "\(menuItem.title) (\(modifiers)\(Self.displayKey(key)))"
    }

    private static func displayKey(_ key: String) -> String {
        if let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1,
           (NSF1FunctionKey...NSF35FunctionKey).contains(Int(scalar.value)) {
            return "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
        }
        switch key {
        case "\r", "\n": return "↩"
        case "\u{3}": return "⌤"
        case "\u{1b}": return "⎋"
        case "\u{8}", "\u{7f}": return "⌫"
        case "\u{f728}": return "⌦"
        case " ": return "Space"
        case "\t": return "⇥"
        case "\u{f700}": return "↑"
        case "\u{f701}": return "↓"
        case "\u{f702}": return "←"
        case "\u{f703}": return "→"
        case "\u{f729}": return "↖"
        case "\u{f72b}": return "↘"
        case "\u{f72c}": return "⇞"
        case "\u{f72d}": return "⇟"
        default: return key.uppercased()
        }
    }
}
