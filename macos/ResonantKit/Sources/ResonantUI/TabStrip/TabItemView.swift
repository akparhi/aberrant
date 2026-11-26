import ResonantCore
import SwiftUI

public struct TabItemView: View {
    private let tab: ResonantCore.Tab
    private let isSelected: Bool
    private let onSelect: () -> Void
    private let onClose: () -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(tab: ResonantCore.Tab, isSelected: Bool, onSelect: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.tab = tab
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.onClose = onClose
    }

    public var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 4) {
                    if case .terminal(let session) = tab.content {
                        SessionIcon(launcher: session.launcher).accessibilityHidden(true)
                    }
                    Text(tab.titleOverride ?? title)
                        .italic(tab.isPreview)
                        .lineLimit(1)
                }
            }
            Button("×", action: onClose).accessibilityLabel("Close tab")
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(isSelected ? chrome.selection.swiftUIColor : chrome.surface.swiftUIColor)
    }

    private var title: String {
        switch tab.content {
        case .terminal(let session): session.launcher?.rawValue ?? "zsh"
        case .file(let path), .diff(let path, _): String(path.rawValue.split(separator: "/").last ?? "")
        case .pullRequest(let ref): "#\(ref.number)"
        }
    }
}
