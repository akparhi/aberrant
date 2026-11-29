import AberrantCore
import SwiftUI

struct PermissionsPane: View {
    let snapshot: PermissionSnapshot
    /// The one request in flight; every Grant waits while it runs.
    let requesting: Permission?
    let failedRequest: Permission?
    let unfinishedRequest: Permission?
    let agentsNeedRestart: Bool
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
            card("Computer Use", symbol: "cursorarrow.click.2", rows: HelperPermission.allCases.map(Permission.helper),
                 note: agentsNeedRestart
                     ? "Agents already using computer use keep the old permissions until they all close."
                     : nil)
            card("Aberrant", symbol: "terminal", rows: HostPermission.allCases.map(Permission.host), note: nil)
            Text("macOS asks for other permissions, such as Camera or Automation, when a command in a tab first needs one.")
                .textStyle(.caption).foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ name: String, symbol: String, rows: [Permission], note: String?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(chrome.accent.swiftUIColor)
                Text(name).textStyle(.tooltipTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
            }
            ForEach(rows, id: \.self) { row($0) }
            if let note {
                Text(note).textStyle(.caption).foregroundStyle(chrome.attention.swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .settingsCard()
    }

    private func row(_ permission: Permission) -> some View {
        let state = snapshot[permission]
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
                    if snapshot.canRequest(permission) {
                        Button(requesting == permission ? "Requesting…" : "Grant") { onRequest(permission) }
                            .buttonStyle(SettingsButtonStyle())
                            .disabled(requesting != nil)
                    }
                    Button("Open System Settings") { onOpenSettings(permission) }.buttonStyle(SettingsButtonStyle())
                }
                .padding(.top, 2)
            }
            if failedRequest == permission {
                Text("The request did not run. Open System Settings to grant it there.")
                    .textStyle(.caption).foregroundStyle(chrome.attention.swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if unfinishedRequest == permission {
                Text("Finish in System Settings, then come back.")
                    .textStyle(.caption).foregroundStyle(chrome.attention.swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dot(_ state: PermissionState?) -> ThemeColor {
        switch state {
        case .granted: chrome.success
        case .missing, .denied: chrome.attention
        case .unknown, nil: chrome.mutedForeground
        }
    }

    private func caption(_ state: PermissionState?) -> String {
        switch state {
        case .granted: "Granted"
        case .missing, .denied: "Not granted"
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
        case .host(.fullDiskAccess): "Let commands in tabs read protected data, such as Mail and Messages."
        }
    }
}

/// The mock's Choose button, one step brighter, because the hover fill matches a raised card in Noctis.
private struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.chromeTheme) private var chrome
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.detailMedium)
            .foregroundStyle((isEnabled ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background((isEnabled && (hovered || configuration.isPressed) ? chrome.textSelection : chrome.selection).swiftUIColor,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
