import ResonantCore
import SwiftUI

public struct ActionButtonsView: View {
    private let launchers: [Launcher]
    private let theme: ThemePair
    private let iconsOnly: Bool
    private let onCommand: (ResonantCommand) -> Void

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
        if iconsOnly {
            buttons.labelStyle(.iconOnly)
        } else {
            buttons.labelStyle(.titleAndIcon)
        }
    }

    private var buttons: some View {
        HStack {
            ForEach(launchers, id: \.id) { launcher in
                Button {
                    onCommand(.launch(launcher.id))
                } label: {
                    Label { Text(launcher.name) } icon: { SessionIcon(launcher: launcher.id) }
                }
                .help(launcher.name)
            }
            Button {
                onCommand(.cycleTheme)
            } label: {
                Label { Text(theme.ghostty) } icon: { ChromeIcon(.theme) }
            }
            .help("Cycle theme")
            .accessibilityIdentifier(AccessibilityID.themeButton)
        }
    }
}
