import ResonantCore
import SwiftUI

public struct ActionButtonsView: View {
    private let launchers: [Launcher]
    private let theme: ThemePair
    private let iconsOnly: Bool
    private let onCommand: (ResonantCommand) -> Void
    @Environment(\.resonantMenuItems) private var menuItems

    public init(
        launchers: [Launcher], theme: ThemePair, iconsOnly: Bool,
        onCommand: @escaping (ResonantCommand) -> Void
    ) {
        self.launchers = launchers
        self.theme = theme
        self.iconsOnly = iconsOnly
        self.onCommand = onCommand
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(launchers, id: \.id) { launcher in
                button(launcher.name, command: .launch(launcher.id)) { SessionIcon(launcher: launcher.id) }
            }
            button(theme.ghostty, command: .cycleTheme, actionName: "Cycle theme") { ChromeIcon(.theme) }
                .accessibilityIdentifier(AccessibilityID.themeButton)
        }
        .buttonStyle(ActionButtonStyle(iconsOnly: iconsOnly))
    }

    @ViewBuilder private func button<Icon: View>(
        _ title: String, command: ResonantCommand, actionName: String? = nil, @ViewBuilder icon: () -> Icon
    ) -> some View {
        let name = actionName ?? title
        let button = Button {
            onCommand(command)
        } label: {
            HStack(spacing: 6) {
                icon().frame(width: 14)
                if !iconsOnly { Text(title).lineLimit(1) }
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
    @Environment(\.chromeTheme) private var chrome
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .padding(.horizontal, iconsOnly ? 6 : 10)
            .frame(height: 28)
            .background((hovered || configuration.isPressed ? chrome.selection : chrome.raised).swiftUIColor)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .onHover { hovered = $0 }
    }
}
