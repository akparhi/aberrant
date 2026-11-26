import ResonantCore
import SwiftUI

public struct TabItemView: View {
    private let tab: ResonantCore.Tab
    private let isSelected: Bool
    private let onSelect: () -> Void
    private let onClose: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var isHovered: Bool
    @FocusState private var closeIsFocused: Bool

    public init(tab: ResonantCore.Tab, isSelected: Bool, onSelect: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.init(tab: tab, isSelected: isSelected, isHovered: false, onSelect: onSelect, onClose: onClose)
    }

    init(tab: ResonantCore.Tab, isSelected: Bool, isHovered: Bool, onSelect: @escaping () -> Void,
         onClose: @escaping () -> Void) {
        self.tab = tab
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.onClose = onClose
        self._isHovered = State(initialValue: isHovered)
    }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 7) {
                    icon.accessibilityHidden(true)
                    Text(tab.tabStripTitle)
                        .italic(tab.isPreview)
                        .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .foregroundStyle((isSelected ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .accessibilityValue(accessibilityState)
            .help(tab.tabStripTitle)

            closeButton
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .frame(height: TabStripView.rowHeight)
        .background((isSelected ? chrome.background : isHovered ? chrome.raised : chrome.surface).swiftUIColor)
        .overlay(alignment: .top) {
            if isSelected {
                Rectangle().fill(chrome.accent.swiftUIColor)
                    .frame(height: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { isHovered = $0 }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            ZStack {
                if tab.hasUnsavedEdits {
                    Circle().fill(chrome.mutedForeground.swiftUIColor)
                        .frame(width: 7, height: 7)
                        .opacity(isHovered || closeIsFocused ? 0 : 1)
                }
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .opacity(isHovered || closeIsFocused || (isSelected && !tab.hasUnsavedEdits) ? 1 : 0)
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .focused($closeIsFocused)
        .accessibilityLabel("Close \(tab.tabStripTitle)")
        .help("Close tab")
    }

    private var accessibilityState: String {
        if tab.hasUnsavedEdits { return "Unsaved changes" }
        return tab.isPreview ? "Preview" : ""
    }

    @ViewBuilder private var icon: some View {
        switch tab.content {
        case .terminal(let session): SessionIcon(launcher: session.launcher)
        case .file, .diff: ChromeIcon(.file)
        case .pullRequest: EmptyView()
        }
    }
}

extension ResonantCore.Tab {
    var tabStripTitle: String {
        switch content {
        case .terminal(let session):
            titleOverride ?? session.launcher?.rawValue ?? "zsh"
        case .file(let path), .diff(let path, _):
            titleOverride ?? String(path.rawValue.split(separator: "/").last ?? "")
        case .pullRequest(let ref):
            titleOverride.map { "#\(ref.number) · \($0)" } ?? "#\(ref.number)"
        }
    }
}
