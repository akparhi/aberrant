import AberrantCore
import SwiftUI

public struct ActionButtonsView: View {
    private let launchers: [Launcher]
    private let theme: ThemePair
    private let iconsOnly: Bool
    private let panelOpen: Bool
    private let themeCycling: Bool
    private let onCommand: (AberrantCommand) -> Void
    @Environment(\.chromeTheme) private var chrome
    @Environment(\.aberrantMenuItems) private var menuItems

    public init(
        launchers: [Launcher], theme: ThemePair, iconsOnly: Bool, panelOpen: Bool = false,
        themeCycling: Bool = false, onCommand: @escaping (AberrantCommand) -> Void
    ) {
        self.launchers = launchers
        self.theme = theme
        self.iconsOnly = iconsOnly
        self.panelOpen = panelOpen
        self.themeCycling = themeCycling
        self.onCommand = onCommand
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(launchers, id: \.id) { launcher in
                button(launcher.name, command: .launch(launcher.id)) {
                    SessionIcon(launcher: launcher.id).frame(width: Optional(launcher.id).glyphWidth)
                }
            }
            button(theme.ghostty, command: .cycleTheme, actionName: "Cycle theme") {
                ChromeIcon(.theme)
                    .font(.system(size: 12))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .frame(width: 14)
            }
            .buttonStyle(ActionButtonStyle(iconsOnly: iconsOnly, isOn: false, isActive: themeCycling))
            .accessibilityIdentifier(AccessibilityID.themeButton)
            button(nil, command: .togglePanel, actionName: "Toggle panel") {
                Image(systemName: SymbolAllowlist.panel)
                    .font(.system(size: 12))
                    .foregroundStyle((panelOpen ? chrome.accent : chrome.mutedForeground).swiftUIColor)
                    .frame(width: 16)
            }
            .buttonStyle(ActionButtonStyle(iconsOnly: true, isOn: panelOpen))
            .accessibilityAddTraits(panelOpen ? [.isSelected] : [])
        }
        .buttonStyle(ActionButtonStyle(iconsOnly: iconsOnly, isOn: false))
    }

    @ViewBuilder private func button<Icon: View>(
        _ title: String?, command: AberrantCommand, actionName: String? = nil, @ViewBuilder icon: () -> Icon
    ) -> some View {
        let name = actionName ?? title ?? ""
        let button = Button {
            onCommand(command)
        } label: {
            HStack(spacing: 6) {
                icon()
                if let title, !iconsOnly { Text(title).lineLimit(1) }
            }
        }
        .accessibilityLabel(name)

        if let menuItem = menuItems[command] {
            button.modifier(ShortcutTooltip(menuItem: menuItem))
        } else {
            button.help(name)
        }
    }
}

private struct ActionButtonStyle: ButtonStyle {
    let iconsOnly: Bool
    let isOn: Bool
    /// While the theme HUD shows, the theme button carries an accent ring (mock c4F9HF).
    var isActive = false
    @Environment(\.chromeTheme) private var chrome
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.control)
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .padding(.horizontal, iconsOnly ? 6 : 10)
            .frame(height: 28)
            .background((isOn || hovered || configuration.isPressed ? chrome.selection : chrome.raised).swiftUIColor)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                if isActive {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(chrome.accent.swiftUIColor, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
