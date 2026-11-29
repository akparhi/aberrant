import AberrantCore
import SwiftUI

struct PermissionsPane: View {
    /// Nil until the first read finishes.
    let snapshot: PermissionSnapshot?
    let onRequest: (Permission) -> Void
    let onOpenSettings: (Permission) -> Void
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Permissions").textStyle(.hudTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
                Text("Aberrant Computer Use runs apart from Aberrant, so System Settings lists it under its own name.")
                    .textStyle(.secondary).foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            card("Computer Use", symbol: "cursorarrow.click.2", rows: HelperPermission.allCases.map(Permission.helper))
            card("Aberrant", symbol: "terminal", rows: HostPermission.allCases.map(Permission.host))
            Text("macOS asks for Documents, Desktop, Automation, Camera and the rest the first time a command in a tab needs them.")
                .textStyle(.caption).foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ name: String, symbol: String, rows: [Permission]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(chrome.accent.swiftUIColor)
                Text(name).textStyle(.tooltipTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
            }
            ForEach(rows, id: \.self) { row($0) }
        }
        .settingsCard()
    }

    private func row(_ permission: Permission) -> some View {
        let state = snapshot?[permission]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(permission.title).textStyle(.secondary).foregroundStyle(chrome.foreground.swiftUIColor)
                Spacer(minLength: 12)
                Circle().fill(dot(state).swiftUIColor).frame(width: 7, height: 7)
                Text(caption(state)).textStyle(.detail).foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            Text(permission.reason).textStyle(.caption).foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .fixedSize(horizontal: false, vertical: true)
            if let state, state != .granted {
                HStack(spacing: 6) {
                    if snapshot?.canRequest(permission) == true {
                        Button("Grant") { onRequest(permission) }.buttonStyle(SettingsButtonStyle())
                    }
                    Button("Open System Settings") { onOpenSettings(permission) }.buttonStyle(SettingsButtonStyle())
                }
                .padding(.top, 2)
            }
        }
    }

    private func dot(_ state: PermissionState?) -> ThemeColor {
        switch state {
        case .granted: chrome.success
        case .missing: chrome.attention
        case .unknown, nil: chrome.mutedForeground
        }
    }

    private func caption(_ state: PermissionState?) -> String {
        switch state {
        case .granted: "Granted"
        case .missing: "Not granted"
        case .unknown: "Unknown"
        case nil: "Checking"
        }
    }
}

private extension Permission {
    var title: String {
        switch self {
        case .helper(.accessibility): "Accessibility"
        case .helper(.screenRecording): "Screen Recording"
        case .host(.notifications): "Notifications"
        case .host(.fullDiskAccess): "Full Disk Access"
        }
    }

    var reason: String {
        switch self {
        case .helper(.accessibility): "Click and type in other apps for an agent."
        case .helper(.screenRecording): "See the windows an agent works in."
        case .host(.notifications): "Tell you when an agent needs you."
        case .host(.fullDiskAccess): "Let commands in tabs read protected folders without asking each time."
        }
    }
}

/// The mock's Choose button, one step brighter, because the hover fill matches a raised card in Noctis.
private struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.chromeTheme) private var chrome
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.detailMedium)
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background((hovered || configuration.isPressed ? chrome.textSelection : chrome.selection).swiftUIColor,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
